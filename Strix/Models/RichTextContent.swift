//
//  RichTextContent.swift
//  Strix
//

import Foundation

/// コメント本文・動画説明文のように、リンクと画像（カスタム絵文字など）を含むテキスト。
/// 範囲はすべて UTF-16 単位（Innertube の startIndex / length と同じ）。
struct RichTextContent: Equatable, Hashable {
    enum Destination: Equatable, Hashable {
        case video(id: String, startSeconds: Double?)
        case channel(id: String)
        case url(URL)

        /// 長押しメニューやコピーで使う本当の URL
        var url: URL {
            switch self {
            case .video(let id, let startSeconds):
                var components = URLComponents(string: "https://www.youtube.com/watch")!
                components.queryItems = [URLQueryItem(name: "v", value: id)]
                if let startSeconds = RichTextContent.validatedStartSeconds(startSeconds) {
                    let seconds = startSeconds.truncatingRemainder(dividingBy: 1) == 0
                        ? String(Int(startSeconds)) : String(startSeconds)
                    components.queryItems?.append(URLQueryItem(name: "t", value: seconds))
                }
                return components.url!
            case .channel(let id):
                return URL(string: "https://www.youtube.com/channel/\(id)")!
            case .url(let url):
                return url
            }
        }
    }

    struct Link: Equatable, Hashable {
        let range: NSRange
        let destination: Destination
    }

    struct Attachment: Equatable, Hashable {
        let range: NSRange
        let imageURL: URL
        /// VoiceOver で読む名前（例: thinkKansya）
        let label: String?
        /// Innertube の layoutProperties の大きさ（pt）。無い場合は nil
        let layoutWidth: Double?
        let layoutHeight: Double?
    }

    /// コメント欄の customEmojis にある、短縮名と絵文字画像の対応
    struct CustomEmoji: Equatable, Hashable {
        let shortcut: String
        let imageURL: URL
        let label: String?
    }

    let text: String
    let links: [Link]
    let attachments: [Attachment]

    var isEmpty: Bool { text.isEmpty }

    init(text: String, links: [Link] = [], attachments: [Attachment] = []) {
        self.text = text
        self.links = links
        self.attachments = attachments
    }

    /// Innertube の attributed text（content + commandRuns + attachmentRuns）から作る。
    /// 範囲が壊れている run は捨て、本文は必ず残す。
    /// attachmentRuns が無い応答では、customEmojis の短縮名を本文から探して絵文字にする。
    init?(attributed dict: [String: Any], customEmojis: [CustomEmoji] = []) {
        guard let text = dict["content"] as? String else { return nil }
        self.text = text
        let nsText = text as NSString

        var links: [Link] = []
        for run in dict["commandRuns"] as? [[String: Any]] ?? [] {
            guard let range = Self.validRange(run, in: nsText, allowZeroLength: false),
                  let destination = Self.destination(fromCommandRun: run),
                  !links.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) else { continue }
            links.append(Link(range: range, destination: destination))
        }
        self.links = links.sorted { $0.range.location < $1.range.location }

        var attachments: [Attachment] = []
        for run in dict["attachmentRuns"] as? [[String: Any]] ?? [] {
            guard let range = Self.validRange(run, in: nsText, allowZeroLength: true),
                  let attachment = Self.attachment(fromRun: run, range: range),
                  !attachments.contains(where: {
                      $0.range.length > 0 && range.length > 0
                          && NSIntersectionRange($0.range, range).length > 0
                  }) else { continue }
            attachments.append(attachment)
        }
        if attachments.isEmpty {
            attachments = Self.attachments(fromShortcutsIn: nsText, customEmojis: customEmojis)
        }
        self.attachments = attachments.sorted { $0.range.location < $1.range.location }
    }

    /// 本文中の短縮名（例: :_thinkKansya:）を customEmojis の画像へ置き換えるための添付を作る。
    /// 長い短縮名を先に採り、重なる候補は捨てる。
    private static func attachments(fromShortcutsIn nsText: NSString,
                                    customEmojis: [CustomEmoji]) -> [Attachment] {
        var candidates: [Attachment] = []
        for emoji in customEmojis where emoji.shortcut.count >= 3 {
            var searchRange = NSRange(location: 0, length: nsText.length)
            while searchRange.length > 0 {
                let found = nsText.range(of: emoji.shortcut, options: [], range: searchRange)
                guard found.location != NSNotFound else { break }
                candidates.append(Attachment(
                    range: found,
                    imageURL: emoji.imageURL,
                    label: emoji.label ?? emoji.shortcut
                        .trimmingCharacters(in: CharacterSet(charactersIn: ":"))
                        .trimmingCharacters(in: CharacterSet(charactersIn: "_")),
                    layoutWidth: 16,
                    layoutHeight: 16
                ))
                let next = found.location + found.length
                searchRange = NSRange(location: next, length: nsText.length - next)
            }
        }
        var accepted: [Attachment] = []
        for candidate in candidates.sorted(by: {
            $0.range.location != $1.range.location
                ? $0.range.location < $1.range.location
                : $0.range.length > $1.range.length
        }) where !accepted.contains(where: {
            NSIntersectionRange($0.range, candidate.range).length > 0
        }) {
            accepted.append(candidate)
        }
        return accepted
    }

    /// 画像 URL の文字列を検証する。// 始まりは https として読む。
    static func imageURL(from string: String) -> URL? {
        let normalized = string.hasPrefix("//") ? "https:" + string : string
        guard let url = URL(string: normalized),
              url.scheme == "https" || url.scheme == "http",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// 絵文字の代わりの文字を名前へ置き換えた、読み上げ用の本文
    var accessibilityText: String {
        var result = ""
        var cursor = 0
        let nsText = text as NSString
        for attachment in attachments {
            guard attachment.range.location >= cursor else { continue }
            result += nsText.substring(with: NSRange(location: cursor,
                                                     length: attachment.range.location - cursor))
            if attachment.range.length > 0 {
                result += attachment.label ?? nsText.substring(with: attachment.range)
            } else if let label = attachment.label, !label.isEmpty {
                result += label
            }
            cursor = attachment.range.location + attachment.range.length
        }
        result += nsText.substring(from: cursor)
        return result
    }

    // MARK: - 範囲

    private static func validRange(_ run: [String: Any], in nsText: NSString,
                                   allowZeroLength: Bool) -> NSRange? {
        guard let start = (run["startIndex"] as? NSNumber)?.intValue,
              let length = (run["length"] as? NSNumber)?.intValue,
              start >= 0, length >= 0, start <= nsText.length else { return nil }
        let end = start + min(length, nsText.length - start)
        guard allowZeroLength || end > start else { return nil }
        guard end > start else { return NSRange(location: start, length: 0) }
        // サロゲートペアや結合文字の途中で切れないよう、文字の境界まで広げる
        return nsText.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
    }

    // MARK: - リンク先

    private static func destination(fromCommandRun run: [String: Any]) -> Destination? {
        let onTap = run["onTap"] as? [String: Any] ?? run
        guard let command = onTap["innertubeCommand"] as? [String: Any] else { return nil }

        if let watch = command["watchEndpoint"] as? [String: Any],
           let videoId = watch["videoId"] as? String, !videoId.isEmpty {
            let start = Self.validatedStartSeconds(
                (watch["startTimeSeconds"] as? NSNumber)?.doubleValue)
            return .video(id: videoId, startSeconds: start)
        }
        if let reel = command["reelWatchEndpoint"] as? [String: Any],
           let videoId = reel["videoId"] as? String, !videoId.isEmpty {
            return .video(id: videoId, startSeconds: nil)
        }
        if let browse = command["browseEndpoint"] as? [String: Any] {
            if let browseId = browse["browseId"] as? String, browseId.hasPrefix("UC"), browseId.count > 2 {
                return .channel(id: browseId)
            }
            // プレイリスト・ハッシュタグ・@ハンドルなど、アプリ内に画面が無いものは標準の方法で開く
            if let base = browse["canonicalBaseUrl"] as? String,
               let url = youtubeURL(path: base) {
                return destination(fromYouTubeURL: url) ?? .url(url)
            }
            return nil
        }
        if let urlEndpoint = command["urlEndpoint"] as? [String: Any],
           let urlString = urlEndpoint["url"] as? String {
            return destination(fromURLString: urlString)
        }
        if let search = command["searchEndpoint"] as? [String: Any],
           let query = search["query"] as? String, !query.isEmpty,
           var components = URLComponents(string: "https://www.youtube.com/results") {
            components.queryItems = [URLQueryItem(name: "search_query", value: query)]
            if let url = components.url { return .url(url) }
        }
        return nil
    }

    /// redirect の包みを外し、http/https 以外は開かない
    static func destination(fromURLString urlString: String) -> Destination? {
        guard let url = URL(string: urlString) else { return nil }
        var resolved = url
        if isYouTubeHost(url.host), url.path == "/redirect",
           let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?
               .queryItems?.first(where: { $0.name == "q" })?.value,
           let target = URL(string: query) {
            resolved = target
        }
        guard let scheme = resolved.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = resolved.host, !host.isEmpty else { return nil }
        return destination(fromYouTubeURL: resolved) ?? .url(resolved)
    }

    /// YouTube の動画・チャンネル URL はアプリ内で開く。それ以外は nil（標準の方法で開く）
    private static func destination(fromYouTubeURL url: URL) -> Destination? {
        guard isYouTubeHost(url.host) || url.host == "youtu.be" else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let start = components?.queryItems?.first(where: { $0.name == "t" })?.value
            .flatMap(parseTimeParameter)
        if url.host == "youtu.be" {
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return id.isEmpty ? nil : .video(id: id, startSeconds: start)
        }
        switch url.path {
        case "/watch":
            guard let id = components?.queryItems?.first(where: { $0.name == "v" })?.value,
                  !id.isEmpty else { return nil }
            return .video(id: id, startSeconds: start)
        default:
            let parts = url.path.split(separator: "/").map(String.init)
            if parts.count == 2, parts[0] == "shorts" || parts[0] == "live" {
                return .video(id: parts[1], startSeconds: start)
            }
            if parts.count == 2, parts[0] == "channel", parts[1].hasPrefix("UC") {
                return .channel(id: parts[1])
            }
            return nil
        }
    }

    private static func isYouTubeHost(_ host: String?) -> Bool {
        guard let host else { return false }
        return host == "youtube.com" || host.hasSuffix(".youtube.com")
    }

    private static func youtubeURL(path: String) -> URL? {
        guard path.hasPrefix("/"), !path.contains(" "),
              let url = URL(string: "https://www.youtube.com" + path) else { return nil }
        return url
    }

    /// 開始時刻として受け付ける上限（秒）
    static let maximumStartSeconds: Double = 1_000_000

    /// 有限で 0 以上・上限以内の開始時刻だけを通す
    static func validatedStartSeconds(_ seconds: Double?) -> Double? {
        guard let seconds, seconds.isFinite,
              seconds >= 0, seconds <= maximumStartSeconds else { return nil }
        return seconds
    }

    /// "90" / "90s" / "1m30s" / "1h2m3s" を秒へ。ASCII の数字と h/m/s だけを受け付ける
    private static func parseTimeParameter(_ value: String) -> Double? {
        guard !value.isEmpty else { return nil }
        var total = 0
        var amount: Int?
        var matched = false
        for character in value {
            if let digit = character.asciiValue, (48...57).contains(digit) {
                let next = (amount ?? 0) * 10 + Int(digit - 48)
                // 上限を超えた時点で無効（長い数字でも溢れない）
                guard next <= Int(maximumStartSeconds) else { return nil }
                amount = next
            } else if character == "h" || character == "m" || character == "s" {
                guard let value = amount else { return nil }
                let multiplier = character == "h" ? 3600 : character == "m" ? 60 : 1
                guard value <= Int(maximumStartSeconds) / multiplier else { return nil }
                total += value * multiplier
                guard total <= Int(maximumStartSeconds) else { return nil }
                matched = true
                amount = nil
                // 単位の後に数字が続く形（"1m30s"）だけを許し、単位の連続は弾く
            } else {
                return nil
            }
        }
        if let amount {
            // 単位なしは全体が数字だけのとき（"90"）だけ有効
            guard !matched else { return nil }
            total = amount
        }
        return validatedStartSeconds(Double(total))
    }

    // MARK: - 画像（カスタム絵文字など）

    private static func attachment(fromRun run: [String: Any], range: NSRange) -> Attachment? {
        guard let element = run["element"] as? [String: Any],
              let type = element["type"] as? [String: Any],
              let imageType = type["imageType"] as? [String: Any],
              let image = imageType["image"] as? [String: Any],
              let sources = image["sources"] as? [[String: Any]] else { return nil }
        let candidates = sources.compactMap { source -> (url: URL, width: Double)? in
            guard let urlString = source["url"] as? String,
                  let url = Self.imageURL(from: urlString) else { return nil }
            return (url, (source["width"] as? NSNumber)?.doubleValue ?? 0)
        }
        guard let best = candidates.max(by: { $0.width < $1.width }) else { return nil }

        let properties = element["properties"] as? [String: Any]
        let layout = properties?["layoutProperties"] as? [String: Any]
        let label = (properties?["accessibilityProperties"] as? [String: Any])?["label"] as? String
        // 極端な寸法は表示サイズを無限大にするため、妥当な範囲のときだけ使う
        func validated(_ value: Double?) -> Double? {
            guard let value, value.isFinite, value >= 1, value <= 512 else { return nil }
            return value
        }
        let layoutWidth = validated(((layout?["width"] as? [String: Any])?["value"] as? NSNumber)?.doubleValue)
        let layoutHeight = validated(((layout?["height"] as? [String: Any])?["value"] as? NSNumber)?.doubleValue)
        let hasLayoutSize = layoutWidth != nil && layoutHeight != nil
        return Attachment(
            range: range,
            imageURL: best.url,
            label: label,
            layoutWidth: hasLayoutSize ? layoutWidth : nil,
            layoutHeight: hasLayoutSize ? layoutHeight : nil
        )
    }
}
