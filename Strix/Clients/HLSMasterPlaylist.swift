//
//  HLSMasterPlaylist.swift
//  Strix
//
//  HLS マスタープレイリスト（M3U8）の解析・音声専用プレイリスト抽出・画質別バリアント選択を担う共通型。
//

import AVFoundation
import Foundation
import ObjectiveC

/// 動画画質の設定値（`auto` は AVPlayer 標準の ABR）。
enum VideoQuality: Int, CaseIterable, Identifiable, Comparable, Sendable {
    case auto = 0
    case p144 = 144
    case p240 = 240
    case p360 = 360
    case p480 = 480
    case p720 = 720
    case p1080 = 1080

    var id: Int { rawValue }

    var displayName: String {
        self == .auto ? "自動" : "\(rawValue)p"
    }

    var accessibilitySuffix: String {
        self == .auto ? "auto" : "\(rawValue)"
    }

    /// 固定画質の候補一覧（高画質順）
    static let fixedQualities: [VideoQuality] = [.p1080, .p720, .p480, .p360, .p240, .p144]

    static func < (lhs: VideoQuality, rhs: VideoQuality) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// 解像度の短辺（px）を標準画質段階へ分類する。
    /// 縦動画（例: 720x1280）でも短辺 720 → 720p として扱う。
    static func from(shortSide: Int) -> VideoQuality? {
        guard shortSide > 0 else { return nil }
        switch shortSide {
        case ..<192: return .p144
        case 192..<300: return .p240
        case 300..<420: return .p360
        case 420..<600: return .p480
        case 600..<900: return .p720
        case 900..<1260: return .p1080
        default: return nil
        }
    }
}

/// HLS マスタープレイリスト（M3U8）の解析結果。
/// 音声のみモード（#46）と画質固定モード（#51）の両方から利用する。
struct HLSMasterPlaylist: Sendable {

    struct MediaTrack: Equatable, Sendable {
        let type: String
        let groupId: String
        let name: String?
        let language: String?
        let isDefault: Bool
        let autoselect: Bool
        let uri: URL?
        let rawLine: String
        /// YouTube 独自属性 `YT-EXT-XTAGS`（元の音声か吹き替えかの印を含む）
        var xtags: String? = nil
        /// YouTube 独自属性 `YT-EXT-AUDIO-CONTENT-ID`（例: "ja.4"）
        var audioContentId: String? = nil

        /// 元の音声としての優先順位（大きいほど優先）
        var originalRank: Int {
            OriginalAudioTrack.rank(xtags: xtags, name: name, audioContentId: audioContentId, isDefault: isDefault)
        }

        /// 元の音声か吹き替えかの印が付いているか
        var hasOriginalMark: Bool {
            OriginalAudioTrack.hasMark(xtags: xtags, name: name, audioContentId: audioContentId)
        }

        /// 元の音声の印が付いているか
        var isOriginalAudio: Bool {
            OriginalAudioTrack.isOriginal(xtags: xtags, name: name, audioContentId: audioContentId)
        }

        /// 吹き替えの印が付いているか
        var isDubbedAudio: Bool {
            OriginalAudioTrack.isDubbed(xtags: xtags, name: name, audioContentId: audioContentId)
        }

        /// `URI="..."` を解決済み絶対 URL に差し替えた `#EXT-X-MEDIA` 行を返す。
        func resolvedRawLine() -> String {
            guard let uri else { return rawLine }
            return HLSMasterPlaylist.replacingURIAttribute(in: rawLine, with: uri.absoluteString)
        }
    }

    struct VideoVariant: Equatable, Sendable {
        let bandwidth: Int
        let averageBandwidth: Int?
        let codecs: String
        let width: Int
        let height: Int
        let frameRate: Double
        let audioGroupId: String?
        let subtitlesGroupId: String?
        let uri: URL
        let rawStreamInfLine: String

        var shortSide: Int { min(width, height) }

        var quality: VideoQuality? { VideoQuality.from(shortSide: shortSide) }

        /// AVFoundation で安全に再生できる映像バリアントか（avc1 を含み vp09 を除外）
        var isPlayableVideoVariant: Bool {
            let lower = codecs.lowercased()
            guard !lower.contains("vp09"), lower.contains("avc1") else { return false }
            return quality != nil
        }
    }

    let headerLines: [String]
    let mediaTracks: [MediaTrack]
    let variants: [VideoVariant]

    /// 音声のみモードで再生する音声専用プレイリスト URL（元の音声を最優先し、その中で高音質 AAC-LC / 非 DRC 優先）。
    /// `TYPE=AUDIO` の URI 付きトラックが存在しない場合は `nil`。
    var preferredAudioOnlyURL: URL? {
        let audioTracks = mediaTracks.filter {
            $0.type.uppercased() == "AUDIO" && $0.uri != nil
        }
        guard !audioTracks.isEmpty else { return nil }

        let best = audioTracks.max { lhs, rhs in
            audioScore(for: lhs) < audioScore(for: rhs)
        }
        return best?.uri
    }

    /// 再生可能な画質ごとの代表バリアント（vp09 除外・高音質音声 / 高 fps / 高ビットレート優先）。
    var representativeVariantsByQuality: [VideoQuality: VideoVariant] {
        var result: [VideoQuality: VideoVariant] = [:]
        for variant in variants where variant.isPlayableVideoVariant {
            guard let quality = variant.quality else { continue }
            if let existing = result[quality] {
                if variantScore(for: variant) > variantScore(for: existing) {
                    result[quality] = variant
                }
            } else {
                result[quality] = variant
            }
        }
        return result
    }

    /// この動画で利用可能な固定画質一覧（高画質順）。
    var availableQualities: [VideoQuality] {
        representativeVariantsByQuality.keys.sorted(by: >)
    }

    /// 指定画質に対するフォールバック後の適用画質を解決する。
    /// 「指定画質以下で最高 → 無ければ最小」を返す。`.auto` または候補が空なら `nil`。
    static func resolveQuality(requested: VideoQuality, available: [VideoQuality]) -> VideoQuality? {
        guard requested != .auto else { return nil }
        let fixed = available.filter { $0 != .auto }
        guard !fixed.isEmpty else { return nil }
        if fixed.contains(requested) {
            return requested
        }
        if let lowerOrEqualBest = fixed.filter({ $0 <= requested }).max() {
            return lowerOrEqualBest
        }
        return fixed.min()
    }

    /// 吹き替えの印が付いた音声があるか（無い動画では従来のマスターをそのまま使う）。
    var hasMarkedAudioTracks: Bool {
        mediaTracks.contains { $0.type.uppercased() == "AUDIO" && $0.hasOriginalMark }
    }

    /// 選択した 1 本のバリアントと、それが参照する `#EXT-X-MEDIA` のみを残したフィルタ済みマスター M3U8 を生成する。
    /// 同じ音声グループに複数言語が並ぶため、音声は元の音声の 1 本だけに絞る。
    func filteredMasterPlaylist(for variant: VideoVariant) -> String {
        var lines: [String] = ["#EXTM3U"]
        for header in headerLines where header != "#EXTM3U" {
            lines.append(header)
        }
        let preferredAudio = variant.audioGroupId.flatMap { preferredAudioTrack(inGroup: $0) }
        for track in mediaTracks {
            let typeUpper = track.type.uppercased()
            let matchesAudio = typeUpper == "AUDIO" && track == preferredAudio
            let matchesSubtitles = typeUpper == "SUBTITLES" && variant.subtitlesGroupId == track.groupId
            if matchesAudio || matchesSubtitles {
                lines.append(track.resolvedRawLine())
            }
        }
        lines.append(variant.rawStreamInfLine)
        lines.append(variant.uri.absoluteString)
        return lines.joined(separator: "\n") + "\n"
    }

    /// 自動画質用に、音声をグループごとに元の音声 1 本へ絞ったマスター M3U8。
    /// 音声グループが言語ごとに分かれていて元の音声の印が付いたグループが 1 つでもあれば、
    /// 吹き替えの音声しか無いグループを参照するバリアントも除外する（音声を持たないバリアントや、全部外れて空になる場合は残す）。
    /// 吹き替えの印が無い動画では `nil` を返し、呼び出し側は元のマスターをそのまま使う。
    func originalAudioMasterPlaylist() -> String? {
        guard hasMarkedAudioTracks else { return nil }
        var lines: [String] = ["#EXTM3U"]
        for header in headerLines where header != "#EXTM3U" {
            lines.append(header)
        }
        var preferredByGroup: [String: MediaTrack] = [:]
        for track in mediaTracks where track.type.uppercased() == "AUDIO" {
            if preferredByGroup[track.groupId] == nil {
                preferredByGroup[track.groupId] = preferredAudioTrack(inGroup: track.groupId)
            }
        }
        let hasOriginalAudioGroup = preferredByGroup.values.contains { $0.isOriginalAudio }
        let dubbedOnlyGroupIds = Set(preferredByGroup.compactMap { groupId, preferred in
            preferred.isDubbedAudio ? groupId : nil
        })
        let keptVariants: [VideoVariant]
        let excludedAudioGroupIds: Set<String>
        if hasOriginalAudioGroup, !dubbedOnlyGroupIds.isEmpty {
            let filtered = variants.filter { variant in
                guard let audioGroupId = variant.audioGroupId else { return true }
                return !dubbedOnlyGroupIds.contains(audioGroupId)
            }
            if filtered.isEmpty {
                keptVariants = variants
                excludedAudioGroupIds = []
            } else {
                keptVariants = filtered
                excludedAudioGroupIds = dubbedOnlyGroupIds
            }
        } else {
            keptVariants = variants
            excludedAudioGroupIds = []
        }
        for track in mediaTracks {
            if track.type.uppercased() == "AUDIO" {
                if !excludedAudioGroupIds.contains(track.groupId),
                   track == preferredByGroup[track.groupId] {
                    lines.append(track.resolvedRawLine())
                }
            } else {
                lines.append(track.resolvedRawLine())
            }
        }
        for variant in keptVariants {
            lines.append(variant.rawStreamInfLine)
            lines.append(variant.uri.absoluteString)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// 音声グループの中で再生すべき 1 本（元の音声を最優先し、その中で従来の音質順）。
    private func preferredAudioTrack(inGroup groupId: String) -> MediaTrack? {
        mediaTracks
            .filter { $0.type.uppercased() == "AUDIO" && $0.groupId == groupId }
            .max { audioScore(for: $0) < audioScore(for: $1) }
    }

    // MARK: - ネットワーク取得

    /// 再生開始を長く待たせないための短いタイムアウト付き URLSession
    private static let shortFetchSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4.0
        config.timeoutIntervalForResource = 5.0
        return URLSession(configuration: config)
    }()

    /// 自動画質の裏プリフェッチ用 URLSession（再生開始を待たせないため 15 秒まで許容）
    private static let prefetchFetchSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15.0
        config.timeoutIntervalForResource = 15.0
        return URLSession(configuration: config)
    }()

    /// URL からマスター M3U8 を取得してパースする。タイムアウトや失敗時は `nil`。
    static func fetch(from url: URL, timeout: TimeInterval = 4.0) async -> HLSMasterPlaylist? {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        let session = timeout <= 5.0 ? shortFetchSession : prefetchFetchSession
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                strixLog("HLSMasterPlaylist 取得失敗: HTTP \(http.statusCode)")
                return nil
            }
            let text = String(decoding: data, as: UTF8.self)
            guard text.contains("#EXTM3U") else { return nil }
            return HLSMasterPlaylist(text: text, baseURL: url)
        } catch {
            if !(error is CancellationError) && (error as? URLError)?.code != .cancelled {
                strixLog("HLSMasterPlaylist 取得エラー: \(error.localizedDescription)")
            }
            return nil
        }
    }

    // MARK: - パーサー

    init(text: String, baseURL: URL? = nil) {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var headers: [String] = []
        var parsedMedia: [MediaTrack] = []
        var parsedVariants: [VideoVariant] = []

        var index = 0
        while index < rawLines.count {
            let line = rawLines[index]
            if line == "#EXTM3U"
                || line.hasPrefix("#EXT-X-VERSION:")
                || line == "#EXT-X-INDEPENDENT-SEGMENTS" {
                headers.append(line)
                index += 1
                continue
            }

            if line.hasPrefix("#EXT-X-MEDIA:") {
                let attrBody = String(line.dropFirst("#EXT-X-MEDIA:".count))
                let attrs = Self.parseAttributes(attrBody)
                if let type = attrs["TYPE"], let groupId = attrs["GROUP-ID"] {
                    let uri = attrs["URI"].flatMap { Self.resolveURI($0, baseURL: baseURL) }
                    parsedMedia.append(MediaTrack(
                        type: type,
                        groupId: groupId,
                        name: attrs["NAME"],
                        language: attrs["LANGUAGE"],
                        isDefault: attrs["DEFAULT"]?.uppercased() == "YES",
                        autoselect: attrs["AUTOSELECT"]?.uppercased() == "YES",
                        uri: uri,
                        rawLine: line,
                        xtags: attrs["YT-EXT-XTAGS"],
                        audioContentId: attrs["YT-EXT-AUDIO-CONTENT-ID"]
                    ))
                }
                index += 1
                continue
            }

            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                let attrBody = String(line.dropFirst("#EXT-X-STREAM-INF:".count))
                let attrs = Self.parseAttributes(attrBody)
                var uriIndex = index + 1
                while uriIndex < rawLines.count, rawLines[uriIndex].hasPrefix("#") {
                    uriIndex += 1
                }
                if uriIndex < rawLines.count,
                   let uri = Self.resolveURI(rawLines[uriIndex], baseURL: baseURL) {
                    let bandwidth = attrs["BANDWIDTH"].flatMap(Int.init) ?? 0
                    let avgBandwidth = attrs["AVERAGE-BANDWIDTH"].flatMap(Int.init)
                    let codecs = attrs["CODECS"] ?? ""
                    let (width, height) = Self.parseResolution(attrs["RESOLUTION"])
                    let frameRate = attrs["FRAME-RATE"].flatMap(Double.init) ?? 0
                    parsedVariants.append(VideoVariant(
                        bandwidth: bandwidth,
                        averageBandwidth: avgBandwidth,
                        codecs: codecs,
                        width: width,
                        height: height,
                        frameRate: frameRate,
                        audioGroupId: attrs["AUDIO"],
                        subtitlesGroupId: attrs["SUBTITLES"],
                        uri: uri,
                        rawStreamInfLine: line
                    ))
                    index = uriIndex + 1
                    continue
                }
            }

            index += 1
        }

        self.headerLines = headers
        self.mediaTracks = parsedMedia
        self.variants = parsedVariants
    }

    // MARK: - 属性パーサー & ヘルパー

    /// `KEY=VALUE,KEY2="A,B"` 形式の属性リストを解析する（引用符内のカンマを保持する）。
    static func parseAttributes(_ input: String) -> [String: String] {
        var result: [String: String] = [:]
        var token = ""
        var inQuotes = false
        var escaped = false

        func commitToken() {
            let trimmed = token.trimmingCharacters(in: .whitespaces)
            token = ""
            guard let eqIndex = trimmed.firstIndex(of: "=") else { return }
            let key = String(trimmed[..<eqIndex]).trimmingCharacters(in: .whitespaces).uppercased()
            var value = String(trimmed[trimmed.index(after: eqIndex)...]).trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.first == "\"", value.last == "\"" {
                value = String(value.dropFirst().dropLast())
            }
            if !key.isEmpty {
                result[key] = value
            }
        }

        for ch in input {
            if escaped {
                token.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && inQuotes {
                escaped = true
                continue
            }
            if ch == "\"" {
                inQuotes.toggle()
                token.append(ch)
            } else if ch == "," && !inQuotes {
                commitToken()
            } else {
                token.append(ch)
            }
        }
        commitToken()
        return result
    }

    private static func parseResolution(_ value: String?) -> (Int, Int) {
        guard let value else { return (0, 0) }
        let parts = value.lowercased().split(separator: "x")
        guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]) else { return (0, 0) }
        return (w, h)
    }

    private static func resolveURI(_ raw: String, baseURL: URL?) -> URL? {
        if let baseURL {
            return URL(string: raw, relativeTo: baseURL)?.absoluteURL
        }
        return URL(string: raw)
    }

    /// `#EXT-X-MEDIA:...URI="..."` の `URI` 値だけを解決済み URL 文字列に差し替える。
    private static func replacingURIAttribute(in line: String, with resolvedURI: String) -> String {
        guard let uriKeyRange = line.range(of: "URI=\"") else { return line }
        var cursor = uriKeyRange.upperBound
        while cursor < line.endIndex {
            if line[cursor] == "\"" {
                var replaced = line
                replaced.replaceSubrange(uriKeyRange.upperBound..<cursor, with: resolvedURI)
                return replaced
            }
            cursor = line.index(after: cursor)
        }
        return line
    }

    // MARK: - スコアリング

    private func audioScore(for track: MediaTrack) -> (Int, Int, Int, Int, Int, Int) {
        let isNonDRC = !(track.groupId.localizedCaseInsensitiveContains("drc")
            || (track.name?.localizedCaseInsensitiveContains("drc") ?? false))
        let associated = variants.filter { $0.audioGroupId == track.groupId }
        let hasAACLC = associated.contains { $0.codecs.localizedCaseInsensitiveContains("mp4a.40.2") }
        let numericGroup = Int(track.groupId) ?? -1
        let maxBandwidth = associated.map(\.bandwidth).max() ?? 0
        return (
            track.originalRank,
            isNonDRC ? 1 : 0,
            hasAACLC ? 1 : 0,
            track.isDefault ? 1 : 0,
            numericGroup,
            maxBandwidth
        )
    }

    private func variantScore(for variant: VideoVariant) -> (Int, Int, Int, Double, Int) {
        let hasHighQualityAudio = variant.codecs.localizedCaseInsensitiveContains("mp4a.40.2")
            || variant.audioGroupId == "234"
        let isNonDRC = !(variant.audioGroupId?.localizedCaseInsensitiveContains("drc") ?? false)
        // 音声グループが言語ごとに分かれている場合は、元の音声のグループを優先する
        let groupRank = variant.audioGroupId.flatMap { groupId in
            mediaTracks
                .filter { $0.type.uppercased() == "AUDIO" && $0.groupId == groupId }
                .map(\.originalRank)
                .max()
        } ?? 2
        return (
            groupRank,
            hasHighQualityAudio ? 1 : 0,
            isNonDRC ? 1 : 0,
            variant.frameRate,
            variant.bandwidth
        )
    }
}

// MARK: - フィルタ済みマスター M3U8 用 ResourceLoader (#51)

private var hlsFilteredLoaderAssociationKey = 0

/// 選択した 1 本のバリアントだけを残したマスター M3U8 を `strixhls://` で AVPlayer へ供給する軽量ローダー。
/// メディアプレイリストとセグメントは元の絶対 HTTPS URL として返すため、実データの通信は AVFoundation 標準経路を通る。
final class HLSFilteredMasterLoader: NSObject, AVAssetResourceLoaderDelegate {
    static let scheme = "strixhls"

    private let playlistData: Data

    private init(filteredMasterM3U8: String) {
        self.playlistData = Data(filteredMasterM3U8.utf8)
    }

    static func makeAsset(filteredMasterM3U8: String, quality: VideoQuality) -> AVURLAsset {
        let url = URL(string: "\(scheme)://master.m3u8?q=\(quality.rawValue)")!
        let asset = AVURLAsset(url: url)
        let loader = HLSFilteredMasterLoader(filteredMasterM3U8: filteredMasterM3U8)
        asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "strix.hls.filtered"))
        objc_setAssociatedObject(asset, &hlsFilteredLoaderAssociationKey, loader, .OBJC_ASSOCIATION_RETAIN)
        return asset
    }

    static func makePlayerItem(master: HLSMasterPlaylist, variant: HLSMasterPlaylist.VideoVariant) -> AVPlayerItem {
        let m3u8 = master.filteredMasterPlaylist(for: variant)
        let asset = makeAsset(filteredMasterM3U8: m3u8, quality: variant.quality ?? .auto)
        return AVPlayerItem(asset: asset)
    }

    /// 自動画質（ABR を保ったまま元の音声だけに絞ったマスター）のアイテム。
    /// 吹き替えの印が無い動画では `nil`。
    static func makeOriginalAudioPlayerItem(master: HLSMasterPlaylist) -> AVPlayerItem? {
        guard let m3u8 = master.originalAudioMasterPlaylist() else { return nil }
        return AVPlayerItem(asset: makeAsset(filteredMasterM3U8: m3u8, quality: .auto))
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard loadingRequest.request.url?.scheme == Self.scheme else {
            return false
        }
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = "application/vnd.apple.mpegurl"
            info.isByteRangeAccessSupported = true
            info.contentLength = Int64(playlistData.count)
        }
        if let dataRequest = loadingRequest.dataRequest {
            let start = max(0, Int(dataRequest.requestedOffset))
            if start < playlistData.count {
                let end = dataRequest.requestsAllDataToEndOfResource
                    ? playlistData.count
                    : min(playlistData.count, start + dataRequest.requestedLength)
                dataRequest.respond(with: playlistData[start..<end])
            }
        }
        loadingRequest.finishLoading()
        return true
    }
}
