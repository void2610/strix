//
//  OriginalAudioTrackTests.swift
//  StrixTests
//

import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import Strix

// MARK: - 元の音声（original）選択テスト
//
// 実データの形: 同じ GROUP-ID（233/234）の中に言語ごとの音声が並び、
// 元の音声は NAME の " - original" / YT-EXT-XTAGS（acont=original）/
// YT-EXT-AUDIO-CONTENT-ID の ".4" で示され、DEFAULT は全て NO になる。

struct OriginalAudioTrackTests {

    private static let xtagsJaOriginal = "ChEKBWFjb250EghvcmlnaW5hbAoKCgRsYW5nEgJqYQ"
    private static let xtagsEnDubbedAuto = "ChQKBWFjb250EgtkdWJiZWQtYXV0bwoNCgRsYW5nEgVlbi1VUw"
    private static let xtagsEnOriginal = "ChEKBWFjb250EghvcmlnaW5hbAoKCgRsYW5nEgJlbg"
    private static let xtagsJaDubbed = "Cg8KBWFjb250EgZkdWJiZWQKCgoEbGFuZxICamE"
    private static let xtagsArDubbed = "Cg8KBWFjb250EgZkdWJiZWQKCgoEbGFuZxICYXI"

    private func media(
        group: String = "234",
        language: String,
        name: String,
        xtags: String,
        contentId: String,
        uri: String,
        isDefault: Bool = false
    ) -> String {
        "#EXT-X-MEDIA:URI=\"\(uri)\",TYPE=AUDIO,GROUP-ID=\"\(group)\",LANGUAGE=\"\(language)\","
            + "NAME=\"\(name)\",YT-EXT-XTAGS=\"\(xtags)\",YT-EXT-AUDIO-CONTENT-ID=\"\(contentId)\","
            + "DEFAULT=\(isDefault ? "YES" : "NO"),AUTOSELECT=YES"
    }

    private var variant720: String {
        """
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.64001F,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=30,AUDIO="234"
        https://example.com/720.m3u8
        """
    }

    private func master(_ mediaLines: [String], variant: String? = nil) -> HLSMasterPlaylist {
        HLSMasterPlaylist(text: (["#EXTM3U"] + mediaLines + [variant ?? variant720]).joined(separator: "\n"))
    }

    private var enDubbedAuto: String {
        media(language: "en-US", name: "American English - dubbed-auto", xtags: Self.xtagsEnDubbedAuto,
              contentId: "en-US.10", uri: "https://example.com/audio-en-dubbed-auto.m3u8")
    }

    private var jaOriginal: String {
        media(language: "ja", name: "日本語 - original", xtags: Self.xtagsJaOriginal,
              contentId: "ja.4", uri: "https://example.com/audio-ja-original.m3u8")
    }

    // MARK: HLS 音声のみ

    @Test func audioOnlyPicksOriginalWhenOriginalIsLast() {
        let master = master([enDubbedAuto, jaOriginal])
        #expect(master.preferredAudioOnlyURL?.absoluteString == "https://example.com/audio-ja-original.m3u8")
    }

    @Test func audioOnlyPicksOriginalWhenOriginalIsFirst() {
        let master = master([jaOriginal, enDubbedAuto])
        #expect(master.preferredAudioOnlyURL?.absoluteString == "https://example.com/audio-ja-original.m3u8")
    }

    @Test func audioOnlyPicksOriginalWhenOriginalIsInMiddle() {
        let arDubbed = media(language: "ar", name: "العربية - dubbed", xtags: Self.xtagsArDubbed,
                             contentId: "ar.3", uri: "https://example.com/audio-ar-dubbed.m3u8")
        let enOriginal = media(language: "en", name: "English - original", xtags: Self.xtagsEnOriginal,
                               contentId: "en.4", uri: "https://example.com/audio-en-original.m3u8")
        let jaDubbed = media(language: "ja", name: "日本語 - dubbed", xtags: Self.xtagsJaDubbed,
                             contentId: "ja.3", uri: "https://example.com/audio-ja-dubbed.m3u8")
        let master = master([arDubbed, enOriginal, jaDubbed])
        #expect(master.preferredAudioOnlyURL?.absoluteString == "https://example.com/audio-en-original.m3u8")
    }

    @Test func audioOnlyPrefersNonDrcOriginalOverDubbedAndDrcOriginal() {
        let jaOriginalDrc = media(language: "ja", name: "日本語 - original DRC", xtags: Self.xtagsJaOriginal,
                                  contentId: "ja.4", uri: "https://example.com/audio-ja-original-drc.m3u8")
        let jaOriginalLow = media(group: "233", language: "ja", name: "日本語 - original", xtags: Self.xtagsJaOriginal,
                                  contentId: "ja.4", uri: "https://example.com/audio-ja-original-233.m3u8")
        let master = master([enDubbedAuto, jaOriginalDrc, jaOriginalLow])
        #expect(master.preferredAudioOnlyURL?.absoluteString == "https://example.com/audio-ja-original-233.m3u8")
    }

    @Test func audioOnlyFallsBackToDefaultWhenNoOriginalMark() {
        let en = "#EXT-X-MEDIA:URI=\"https://example.com/audio-en.m3u8\",TYPE=AUDIO,GROUP-ID=\"234\","
            + "LANGUAGE=\"en\",NAME=\"English\",DEFAULT=NO,AUTOSELECT=YES"
        let ja = "#EXT-X-MEDIA:URI=\"https://example.com/audio-ja.m3u8\",TYPE=AUDIO,GROUP-ID=\"234\","
            + "LANGUAGE=\"ja\",NAME=\"Japanese\",DEFAULT=YES,AUTOSELECT=YES"
        let master = master([en, ja])
        #expect(master.preferredAudioOnlyURL?.absoluteString == "https://example.com/audio-ja.m3u8")
    }

    @Test func audioOnlyKeepsExistingChoiceWhenNoDubbing() {
        let low = "#EXT-X-MEDIA:URI=\"https://example.com/audio233.m3u8\",TYPE=AUDIO,GROUP-ID=\"233\","
            + "NAME=\"Default\",DEFAULT=YES,AUTOSELECT=YES"
        let high = "#EXT-X-MEDIA:URI=\"https://example.com/audio234.m3u8\",TYPE=AUDIO,GROUP-ID=\"234\","
            + "NAME=\"Default\",DEFAULT=YES,AUTOSELECT=YES"
        let master = master([low, high])
        #expect(master.preferredAudioOnlyURL?.absoluteString == "https://example.com/audio234.m3u8")
    }

    // MARK: HLS 画質固定・代表バリアント

    @Test func filteredMasterKeepsOnlyOriginalAudioInGroup() throws {
        let master = master([enDubbedAuto, jaOriginal])
        let variant = try #require(master.representativeVariantsByQuality[.p720])
        let filtered = master.filteredMasterPlaylist(for: variant)
        #expect(filtered.contains("audio-ja-original.m3u8"))
        #expect(!filtered.contains("audio-en-dubbed-auto.m3u8"))
    }

    @Test func representativeVariantPrefersOriginalAudioGroup() throws {
        let enGroup = media(group: "en", language: "en-US", name: "American English - dubbed-auto",
                            xtags: Self.xtagsEnDubbedAuto, contentId: "en-US.10",
                            uri: "https://example.com/audio-en.m3u8")
        let jaGroup = media(group: "ja", language: "ja", name: "日本語 - original",
                            xtags: Self.xtagsJaOriginal, contentId: "ja.4",
                            uri: "https://example.com/audio-ja.m3u8")
        let variants = """
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,CODECS="avc1.64001F,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=30,AUDIO="en"
        https://example.com/720-en.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.64001F,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=30,AUDIO="ja"
        https://example.com/720-ja.m3u8
        """
        let master = master([enGroup, jaGroup], variant: variants)
        let variant = try #require(master.representativeVariantsByQuality[.p720])
        #expect(variant.audioGroupId == "ja")
    }

    // MARK: HLS 自動画質（F2: 言語別音声グループのバリアント除外・F1: フォールバック）

    @Test func originalAudioMasterExcludesDubbedOnlyGroupVariantsAndKeepsAudioLessVariants() throws {
        let enGroup = media(group: "en", language: "en-US", name: "American English - dubbed-auto",
                            xtags: Self.xtagsEnDubbedAuto, contentId: "en-US.10",
                            uri: "https://example.com/audio-en.m3u8")
        let jaGroup = media(group: "ja", language: "ja", name: "日本語 - original",
                            xtags: Self.xtagsJaOriginal, contentId: "ja.4",
                            uri: "https://example.com/audio-ja.m3u8")
        let variants = """
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,CODECS="avc1.64001F,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=30,AUDIO="en"
        https://example.com/720-en.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.64001F,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=30,AUDIO="ja"
        https://example.com/720-ja.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=800000,CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=640x360,FRAME-RATE=30
        https://example.com/360-muxed.m3u8
        """
        let master = master([enGroup, jaGroup], variant: variants)
        let m3u8 = try #require(master.originalAudioMasterPlaylist())
        let reparsed = HLSMasterPlaylist(text: m3u8)

        #expect(reparsed.variants.map(\.uri.absoluteString) == [
            "https://example.com/720-ja.m3u8",
            "https://example.com/360-muxed.m3u8",
        ])
        #expect(reparsed.mediaTracks.map(\.groupId) == ["ja"])
    }

    @Test func originalAudioMasterKeepsVariantsWhenFilteringWouldLeavePlaylistEmpty() throws {
        let enGroup = media(group: "en", language: "en-US", name: "American English - dubbed-auto",
                            xtags: Self.xtagsEnDubbedAuto, contentId: "en-US.10",
                            uri: "https://example.com/audio-en.m3u8")
        let jaGroup = media(group: "ja", language: "ja", name: "日本語 - original",
                            xtags: Self.xtagsJaOriginal, contentId: "ja.4",
                            uri: "https://example.com/audio-ja.m3u8")
        let variants = """
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,CODECS="avc1.64001F,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=30,AUDIO="en"
        https://example.com/720-en.m3u8
        """
        let master = master([enGroup, jaGroup], variant: variants)
        let m3u8 = try #require(master.originalAudioMasterPlaylist())
        let reparsed = HLSMasterPlaylist(text: m3u8)

        #expect(reparsed.variants.map(\.uri.absoluteString) == ["https://example.com/720-en.m3u8"])
        #expect(reparsed.mediaTracks.map(\.groupId).contains("en"))
    }

    @MainActor
    @Test func autoQualityItemExposesOnlyOriginalAudioSelection() async throws {
        let master = master([enDubbedAuto, jaOriginal])
        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in fatalError("未使用") }),
            contentClient: .mock()
        )
        defer { vm.cleanup() }
        let info = VideoInfo(
            streamURL: URL(string: "https://example.com/master.m3u8")!,
            title: "テスト", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil
        )
        let item = vm.makePlayerItem(info: info, audioOnly: false, quality: .auto, hlsMaster: master)
        let group = try await item.asset.loadMediaSelectionGroup(for: .audible)
        let options = try #require(group?.options)
        #expect(options.count == 1)
        #expect(options.first?.extendedLanguageTag == "ja")
    }

    @MainActor
    @Test func originalAudioMasterFailureFallsBackOnceToStandardHLSPreservingPosition() async throws {
        let suiteName = "strix.test.f1.auto.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.defaultVideoQuality = .auto
        settings.isAudioOnly = false

        let container = try ModelContainer(
            for: WatchedVideo.self, DownloadedVideo.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let ctx = ModelContext(container)
        let masterURL = URL(string: "https://192.0.2.1/master.m3u8")!
        let master = master([enDubbedAuto, jaOriginal])

        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "F1テスト", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in master },
            prefetchRetryDelay: .zero
        )
        defer { vm.cleanup() }

        await vm.load(videoID: "vidF1Auto", modelContext: ctx)
        #expect(vm.currentItemKind == .originalAudioMaster)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url.scheme == HLSFilteredMasterLoader.scheme)

        // 再生位置を進めた後に originalAudioMaster が失敗 → 同じ位置から通常 HLS へ 1 回だけ戻る
        vm.seek(to: 42.0)
        let gen1 = vm.itemGeneration
        vm.handleItemFailure(URLError(.cannotDecodeContentData), generation: gen1, itemKind: .originalAudioMaster, itemStatus: .failed)

        #expect(vm.streamError == nil)
        #expect(vm.currentItemKind == .standard)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url == masterURL)
        #expect(vm.lastRequestedSeekSeconds == 42.0)
        #expect(vm.pendingSeekTime?.seconds == 42.0)

        // 通常 HLS まで失敗したら streamError を設定して止める
        let gen2 = vm.itemGeneration
        vm.handleItemFailure(URLError(.badServerResponse), generation: gen2, itemKind: .standard, itemStatus: .failed)
        #expect(vm.streamError != nil)
        #expect(vm.player?.rate == 0)
    }

    @MainActor
    @Test func originalAudioMasterFailureDoesNotLoopViaBackgroundPrefetch() async throws {
        let suiteName = "strix.test.f1.noloop.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.defaultVideoQuality = .auto
        settings.isAudioOnly = false

        let container = try ModelContainer(
            for: WatchedVideo.self, DownloadedVideo.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let ctx = ModelContext(container)
        let masterURL = URL(string: "https://192.0.2.1/master.m3u8")!
        let master = master([enDubbedAuto, jaOriginal])
        var attempts = 0
        var retryContinuation: CheckedContinuation<HLSMasterPlaylist?, Never>?

        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "F1ループ防止", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in
                attempts += 1
                if attempts == 1 { return nil }
                return await withCheckedContinuation { cont in
                    retryContinuation = cont
                }
            },
            prefetchRetryDelay: .zero
        )
        defer { vm.cleanup() }

        await vm.load(videoID: "vidF1Prefetch", modelContext: ctx)
        #expect(vm.currentItemKind == .standard)
        while retryContinuation == nil {
            await Task.yield()
        }
        // 裏の再取得が完了して originalAudioMaster へ差し替わる
        retryContinuation?.resume(returning: master)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(vm.currentItemKind == .originalAudioMaster)

        // originalAudioMaster が失敗 → 通常 HLS に戻り、再度差し替わらない
        let gen = vm.itemGeneration
        vm.handleItemFailure(URLError(.cannotDecodeContentData), generation: gen, itemKind: .originalAudioMaster, itemStatus: .failed)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(vm.currentItemKind == .standard)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url == masterURL)
        #expect(attempts == 2)
    }

    @MainActor
    @Test func audioOnlyFallbackChainsFromOriginalAudioMasterToStandardHLS() async throws {
        let suiteName = "strix.test.f1.audioonly.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.isAudioOnly = true

        let container = try ModelContainer(
            for: WatchedVideo.self, DownloadedVideo.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let ctx = ModelContext(container)
        let masterURL = URL(string: "https://192.0.2.1/master.m3u8")!
        let master = master([enDubbedAuto, jaOriginal])

        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "F1音声のみ", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in master }
        )
        defer { vm.cleanup() }

        await vm.load(videoID: "vidF1Audio", modelContext: ctx)
        #expect(vm.currentItemKind == .audioOnlyPlaylist)

        // 1段目失敗: 元の音声に絞ったマスター（低ビットレート上限）へフォールバック
        let gen1 = vm.itemGeneration
        vm.handleItemFailure(URLError(.cannotLoadFromNetwork), generation: gen1, itemKind: .audioOnlyPlaylist, itemStatus: .failed)
        #expect(vm.streamError == nil)
        #expect(vm.currentItemKind == .originalAudioMaster)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url.scheme == HLSFilteredMasterLoader.scheme)
        #expect(vm.player?.currentItem?.preferredPeakBitRate == 300_000)

        // 2段目失敗: 通常 HLS（低ビットレート上限）まで落ちる
        let gen2 = vm.itemGeneration
        vm.handleItemFailure(URLError(.cannotDecodeContentData), generation: gen2, itemKind: .originalAudioMaster, itemStatus: .failed)
        #expect(vm.streamError == nil)
        #expect(vm.currentItemKind == .standard)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url == masterURL)
        #expect(vm.player?.currentItem?.preferredPeakBitRate == 300_000)

        // 3段目（通常 HLS）も失敗したらエラー画面へ
        let gen3 = vm.itemGeneration
        vm.handleItemFailure(URLError(.badServerResponse), generation: gen3, itemKind: .standard, itemStatus: .failed)
        #expect(vm.streamError != nil)
        #expect(vm.player?.rate == 0)
    }

    // MARK: adaptiveFormats（音声のみフォールバック・ダウンロード）

    private func adaptive(
        url: String,
        bitrate: Int,
        trackId: String?,
        displayName: String?,
        isDefault: Bool?,
        xtags: String?,
        isDrc: Bool? = nil
    ) -> [String: Any] {
        var format: [String: Any] = [
            "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
            "bitrate": bitrate,
            "url": url,
        ]
        if let trackId, let displayName, let isDefault {
            format["audioTrack"] = ["id": trackId, "displayName": displayName, "audioIsDefault": isDefault]
        }
        if let xtags { format["xtags"] = xtags }
        if let isDrc { format["isDrc"] = isDrc }
        return format
    }

    @Test func adaptivePicksOriginalOverHigherBitrateDubbedAndDrcOriginal() {
        let formats = [
            adaptive(url: "https://example.com/en-dubbed", bitrate: 140_000, trackId: "en-US.10",
                     displayName: "英語 (US)", isDefault: false, xtags: Self.xtagsEnDubbedAuto),
            adaptive(url: "https://example.com/ja-original-drc", bitrate: 141_000, trackId: "ja.4",
                     displayName: "日本語（オリジナル）", isDefault: true, xtags: Self.xtagsJaOriginal, isDrc: true),
            adaptive(url: "https://example.com/ja-original", bitrate: 130_000, trackId: "ja.4",
                     displayName: "日本語（オリジナル）", isDefault: true, xtags: Self.xtagsJaOriginal),
        ]
        #expect(YouTubeClient.selectAudioOnlyURL(from: formats)?.absoluteString == "https://example.com/ja-original")
    }

    @Test func adaptivePicksEnglishOriginalOverJapaneseDubbed() {
        let formats = [
            adaptive(url: "https://example.com/ja-dubbed", bitrate: 140_000, trackId: "ja.3",
                     displayName: "日本語", isDefault: true, xtags: Self.xtagsJaDubbed),
            adaptive(url: "https://example.com/en-original", bitrate: 130_000, trackId: "en.4",
                     displayName: "英語（オリジナル）", isDefault: false, xtags: Self.xtagsEnOriginal),
        ]
        #expect(YouTubeClient.selectAudioOnlyURL(from: formats)?.absoluteString == "https://example.com/en-original")
    }

    @Test func adaptiveFallsBackToAudioIsDefaultWithoutOriginalMark() {
        let formats = [
            adaptive(url: "https://example.com/en", bitrate: 140_000, trackId: "en.1",
                     displayName: "English", isDefault: false, xtags: nil),
            adaptive(url: "https://example.com/ja", bitrate: 130_000, trackId: "ja.1",
                     displayName: "Japanese", isDefault: true, xtags: nil),
        ]
        #expect(YouTubeClient.selectAudioOnlyURL(from: formats)?.absoluteString == "https://example.com/ja")
    }

    @Test func adaptiveKeepsExistingChoiceWhenNoDubbing() {
        let formats = [
            adaptive(url: "https://example.com/low", bitrate: 48_000, trackId: nil,
                     displayName: nil, isDefault: nil, xtags: nil),
            adaptive(url: "https://example.com/high", bitrate: 130_000, trackId: nil,
                     displayName: nil, isDefault: nil, xtags: nil),
        ]
        #expect(YouTubeClient.selectAudioOnlyURL(from: formats)?.absoluteString == "https://example.com/high")
    }

    @Test func downloadPicksOriginalAudio() throws {
        let video: [String: Any] = [
            "mimeType": "video/mp4; codecs=\"avc1.64001F\"",
            "bitrate": 2_400_000,
            "width": 1280,
            "height": 720,
            "url": "https://example.com/video720",
        ]
        let formats = [
            video,
            adaptive(url: "https://example.com/en-dubbed", bitrate: 140_000, trackId: "en-US.10",
                     displayName: "英語 (US)", isDefault: false, xtags: Self.xtagsEnDubbedAuto),
            adaptive(url: "https://example.com/ja-original", bitrate: 130_000, trackId: "ja.4",
                     displayName: "日本語（オリジナル）", isDefault: true, xtags: Self.xtagsJaOriginal),
        ]
        let selected = try #require(YouTubeClient.selectDownloadFormats(from: formats))
        #expect(selected.audio.absoluteString == "https://example.com/ja-original")
    }
}
