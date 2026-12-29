//
//  ContentClient.swift
//  Strix
//
//  Created by Shuya Izumi on 2026/04/08.
//

import Foundation
import CryptoKit

/// チャンネルタブの種類
enum ChannelTab: String, CaseIterable {
    case home = "ホーム"
    case videos = "動画"
    case shorts = "ショート"
    case live = "ライブ"
    case podcasts = "ポッドキャスト"
    case playlists = "再生リスト"
    case shows = "番組"
    case releases = "リリース"
    case posts = "投稿"

    /// タブ未取得時に使う既定の params。実際の応答にタブがあればそちらの params を優先する。
    var defaultParams: String? {
        switch self {
        case .home: return nil
        case .videos: return "EgZ2aWRlb3PyBgQKAjoA"
        case .shorts: return "EgZzaG9ydHPyBgUKA5oBAA%3D%3D"
        case .live: return "EgdzdHJlYW1z8gYECgJ6AA%3D%3D"
        case .podcasts: return "Eghwb2RjYXN0c_IGBQoDugEA"
        case .playlists: return "EglwbGF5bGlzdHPyBgoKCEIGCgIQaCIA"
        case .shows: return "EgVzaG93c_IGBAoCYgA%3D"
        case .releases: return nil
        case .posts: return "EgVwb3N0c_IGBAoCSgA%3D"
        }
    }

    /// browse params の先頭フィールド（タブ名）からタブを決める。表示文の言語に依存しない。
    init?(params: String?) {
        guard let params,
              let decoded = params.removingPercentEncoding,
              let data = Data(base64Encoded: {
                  var b64 = decoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                  while b64.count % 4 != 0 { b64 += "=" }
                  return b64
              }()),
              data.count > 2, data[0] == 0x12 else { return nil }
        let length = Int(data[1])
        guard length > 0, data.count >= 2 + length,
              let name = String(data: data[2..<(2 + length)], encoding: .utf8) else { return nil }
        switch name {
        case "featured": self = .home
        case "videos": self = .videos
        case "shorts": self = .shorts
        case "streams": self = .live
        case "podcasts": self = .podcasts
        case "playlists": self = .playlists
        case "shows": self = .shows
        case "releases": self = .releases
        case "posts", "community": self = .posts
        default: return nil
        }
    }

    init?(title: String) {
        switch title {
        case "ホーム", "Home": self = .home
        case "動画", "Videos": self = .videos
        case "ショート", "Shorts": self = .shorts
        case "ライブ", "Live": self = .live
        case "ポッドキャスト", "Podcasts": self = .podcasts
        case "再生リスト", "Playlists": self = .playlists
        case "番組", "Shows": self = .shows
        case "リリース", "Releases": self = .releases
        case "投稿", "コミュニティ", "Posts", "Community": self = .posts
        default: return nil
        }
    }

    /// 一覧の並び替えチップを出すタブか
    var supportsSort: Bool { self == .videos || self == .shorts || self == .live }
}

/// 応答に実際にあったチャンネルタブと、その取得 params
struct ChannelTabInfo: Equatable {
    let tab: ChannelTab
    let params: String?
}

/// チャンネル情報モデル
struct ChannelInfo {
    let channelId: String
    let name: String?
    let handle: String?
    let subscriberCount: String?
    let videoCount: String?
    let avatarURL: URL?
    let bannerURL: URL?
    /// ログインアカウントで登録済みか
    var subscribed: Bool = false
    var isVerified: Bool = false
    var descriptionPreview: String? = nil
    /// 概要（aboutChannelViewModel）を取得する continuation
    var aboutContinuation: String? = nil
    /// 応答にあったタブだけ。空なら既定の並びを使う
    var availableTabs: [ChannelTabInfo] = []

    var tabs: [ChannelTab] {
        availableTabs.isEmpty ? [.home, .videos, .live, .playlists] : availableTabs.map(\.tab)
    }

    func params(for tab: ChannelTab) -> String? {
        availableTabs.first(where: { $0.tab == tab })?.params ?? tab.defaultParams
    }

    /// 共有用 URL。ハンドルがあれば @ハンドル、無ければ channel ID 形式。
    var shareURL: URL {
        if let handle, !handle.isEmpty {
            let bare = handle.hasPrefix("@") ? String(handle.dropFirst()) : handle
            if !bare.isEmpty,
               let encoded = bare.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
               let url = URL(string: "https://www.youtube.com/@\(encoded)") {
                return url
            }
        }
        return URL(string: "https://www.youtube.com/channel/\(channelId)")!
    }
}

/// チャンネルプレイリスト項目
struct ChannelPlaylistItem: Identifiable {
    var id: String { playlistId }
    let playlistId: String
    let title: String
    let thumbnailURL: URL?
    let videoCount: String?
}

/// チャンネル概要の外部リンク
struct ChannelExternalLink: Identifiable {
    var id: String { url.absoluteString }
    let title: String
    let displayText: String
    let url: URL
    let faviconURL: URL?
}

/// チャンネル概要シートの中身
struct ChannelAbout {
    var description: String? = nil
    var links: [ChannelExternalLink] = []
    var subscriberCountText: String? = nil
    var videoCountText: String? = nil
    var viewCountText: String? = nil
    var joinedDateText: String? = nil
    var countryText: String? = nil
    var canonicalChannelUrl: String? = nil
}

/// 並び替えチップ（応答にあるものだけ出す）
struct ChannelSortOption: Identifiable, Equatable {
    var id: String { continuation }
    let title: String
    let continuation: String
    let selected: Bool
}

/// チャンネル投稿（コミュニティ）
struct ChannelPostItem: Identifiable {
    let id: String
    let authorName: String?
    let authorAvatarURL: URL?
    let text: String
    let imageURL: URL?
    let publishedText: String?
    let likeCountText: String?
}

/// ホーム棚に並ぶ他チャンネル
struct ChannelShelfChannel: Identifiable {
    var id: String { channelId }
    let channelId: String
    let name: String
    let avatarURL: URL?
    let subscriberCount: String?
    let videoCount: String?
}

enum ChannelShelfDestination {
    case playlist(id: String, title: String)
    case tab(ChannelTab)
}

/// ホームタブの棚
struct ChannelShelf: Identifiable {
    let id: String
    let title: String
    var videos: [VideoItem] = []
    var shorts: [VideoItem] = []
    var playlists: [ChannelPlaylistItem] = []
    var posts: [ChannelPostItem] = []
    var channels: [ChannelShelfChannel] = []
    var destination: ChannelShelfDestination? = nil

    var isEmpty: Bool {
        videos.isEmpty && shorts.isEmpty && playlists.isEmpty && posts.isEmpty && channels.isEmpty
    }
}

/// チャンネルタブ 1 ページ分
struct ChannelTabContent {
    var videos: [VideoItem] = []
    var shorts: [VideoItem] = []
    var playlists: [ChannelPlaylistItem] = []
    var posts: [ChannelPostItem] = []
    var shelves: [ChannelShelf] = []
    var sortOptions: [ChannelSortOption] = []
    var continuation: String? = nil

    var isEmpty: Bool {
        videos.isEmpty && shorts.isEmpty && playlists.isEmpty && posts.isEmpty && shelves.isEmpty
    }
}

/// ホームフィード・検索・関連動画を取得するクライアント。
/// 戻り値は VideoItem に統一している。
struct ContentClient {
    var fetchHome: () async throws -> ([VideoItem], String?)
    var fetchHomePage: (String) async throws -> ([VideoItem], String?)
    var fetchHistoryVideos: () async throws -> ([VideoItem], String?)
    /// 視聴履歴の次ページを取得
    var fetchHistoryPage: (String) async throws -> ([VideoItem], String?)
    var fetchPlaylistVideos: (String) async throws -> [VideoItem]
    var search: (String) async throws -> ([VideoItem], String?)
    /// 検索結果の次ページを取得
    var searchPage: (String) async throws -> ([VideoItem], String?)
    /// 検索オートコンプリート候補を取得する
    var searchSuggestions: (String) async throws -> [String]
    /// 関連動画・動画オーナーアバター・説明欄・チャプター・高評価の状態を返す
    var fetchRelated: (String) async throws -> WatchNextInfo
    /// 動画を高評価・低評価する（.none で取り消す）
    var setRating: (_ videoId: String, _ rating: VideoRating) async throws -> Void
    var fetchChannel: (String) async throws -> ChannelInfo
    /// チャンネルを登録する
    var subscribe: (_ channelId: String) async throws -> Void
    /// チャンネル登録を解除する
    var unsubscribe: (_ channelId: String) async throws -> Void
    /// チャンネルタブの動画を取得（初回）
    var fetchChannelTab: (_ channelId: String, _ tab: ChannelTab) async throws -> ([VideoItem], String?)
    /// チャンネルタブのページネーション
    var fetchChannelTabPage: (_ continuation: String) async throws -> ([VideoItem], String?)
    /// チャンネルの再生リスト一覧を取得
    var fetchChannelPlaylists: (_ channelId: String) async throws -> [ChannelPlaylistItem]
    /// チャンネルタブの中身（動画・ショート・再生リスト・投稿・棚・並び替え）をまとめて取得
    var fetchChannelTabContent: (_ channelId: String, _ tab: ChannelTab, _ params: String?) async throws -> ChannelTabContent
    /// チャンネルタブの続き・並び替え結果を continuation で取得
    var fetchChannelContinuation: (_ continuation: String) async throws -> ChannelTabContent
    /// チャンネル内検索
    var fetchChannelSearch: (_ channelId: String, _ query: String) async throws -> ChannelTabContent
    /// チャンネル概要を continuation で取得
    var fetchChannelAbout: (_ continuation: String) async throws -> ChannelAbout
    /// コメントを取得（初回は videoID、ページネーションは continuation token）
    var fetchComments: (_ videoID: String) async throws -> (comments: [CommentItem], continuation: String?)
    /// コメントの次ページを取得
    var fetchCommentsPage: (_ continuation: String) async throws -> (comments: [CommentItem], continuation: String?)
}

// MARK: - モック（テスト用）

extension ContentClient {
    static func mock(
        fetchHome: @escaping () async throws -> ([VideoItem], String?) = { ([], nil) },
        fetchHomePage: @escaping (String) async throws -> ([VideoItem], String?) = { _ in ([], nil) },
        fetchHistoryVideos: @escaping () async throws -> ([VideoItem], String?) = { ([], nil) },
        fetchHistoryPage: @escaping (String) async throws -> ([VideoItem], String?) = { _ in ([], nil) },
        fetchPlaylistVideos: @escaping (String) async throws -> [VideoItem] = { _ in [] },
        search: @escaping (String) async throws -> ([VideoItem], String?) = { _ in ([], nil) },
        searchPage: @escaping (String) async throws -> ([VideoItem], String?) = { _ in ([], nil) },
        searchSuggestions: @escaping (String) async throws -> [String] = { _ in [] },
        fetchRelated: @escaping (String) async throws -> WatchNextInfo = { _ in WatchNextInfo() },
        setRating: @escaping (String, VideoRating) async throws -> Void = { _, _ in },
        fetchChannel: @escaping (String) async throws -> ChannelInfo = { id in ChannelInfo(channelId: id, name: nil, handle: nil, subscriberCount: nil, videoCount: nil, avatarURL: nil, bannerURL: nil) },
        subscribe: @escaping (String) async throws -> Void = { _ in },
        unsubscribe: @escaping (String) async throws -> Void = { _ in },
        fetchChannelTab: @escaping (String, ChannelTab) async throws -> ([VideoItem], String?) = { _, _ in ([], nil) },
        fetchChannelTabPage: @escaping (String) async throws -> ([VideoItem], String?) = { _ in ([], nil) },
        fetchChannelPlaylists: @escaping (String) async throws -> [ChannelPlaylistItem] = { _ in [] },
        fetchChannelTabContent: @escaping (String, ChannelTab, String?) async throws -> ChannelTabContent = { _, _, _ in ChannelTabContent() },
        fetchChannelContinuation: @escaping (String) async throws -> ChannelTabContent = { _ in ChannelTabContent() },
        fetchChannelSearch: @escaping (String, String) async throws -> ChannelTabContent = { _, _ in ChannelTabContent() },
        fetchChannelAbout: @escaping (String) async throws -> ChannelAbout = { _ in ChannelAbout() },
        fetchComments: @escaping (String) async throws -> (comments: [CommentItem], continuation: String?) = { _ in ([], nil) },
        fetchCommentsPage: @escaping (String) async throws -> (comments: [CommentItem], continuation: String?) = { _ in ([], nil) }
    ) -> ContentClient {
        ContentClient(fetchHome: fetchHome, fetchHomePage: fetchHomePage, fetchHistoryVideos: fetchHistoryVideos, fetchHistoryPage: fetchHistoryPage, fetchPlaylistVideos: fetchPlaylistVideos, search: search, searchPage: searchPage, searchSuggestions: searchSuggestions, fetchRelated: fetchRelated, setRating: setRating, fetchChannel: fetchChannel, subscribe: subscribe, unsubscribe: unsubscribe, fetchChannelTab: fetchChannelTab, fetchChannelTabPage: fetchChannelTabPage, fetchChannelPlaylists: fetchChannelPlaylists, fetchChannelTabContent: fetchChannelTabContent, fetchChannelContinuation: fetchChannelContinuation, fetchChannelSearch: fetchChannelSearch, fetchChannelAbout: fetchChannelAbout, fetchComments: fetchComments, fetchCommentsPage: fetchCommentsPage)
    }
}

// MARK: - 本番クライアント

extension ContentClient {
    static let live: ContentClient = {
        ContentClient(
            fetchHome: {
                guard AuthState.shared.isSignedIn else { return ([], nil) }
                return try await ContentClient.fetchBrowseViaInnertubeAPI(browseId: "FEwhat_to_watch", cookies: "")
            },
            fetchHomePage: { continuation in
                return try await ContentClient.fetchHomeNextPageViaInnertubeAPI(cookies: "", continuation: continuation)
            },
            fetchHistoryVideos: {
                guard AuthState.shared.isSignedIn else { return ([], nil) }
                return try await ContentClient.fetchBrowseViaInnertubeAPI(browseId: "FEhistory", cookies: "")
            },
            fetchHistoryPage: { continuation in
                return try await ContentClient.fetchBrowseContinuationViaInnertubeAPI(cookies: "", continuation: continuation)
            },
            fetchPlaylistVideos: { playlistId in

                // ミックスリスト（RD始まり）は /next エンドポイントで取得
                if playlistId.hasPrefix("RD") {
                    return try await ContentClient.fetchMixViaNextAPI(playlistId: playlistId, cookies: "")
                }

                // 通常プレイリスト: VLプレフィックス付き・なし両方を試す
                let candidateBrowseIds: [String] = {
                    if playlistId.hasPrefix("VL"), playlistId.count > 2 {
                        return [playlistId, String(playlistId.dropFirst(2))]
                    } else {
                        return ["VL\(playlistId)", playlistId]
                    }
                }()

                for browseId in candidateBrowseIds {
                    let initial = try await ContentClient.fetchBrowseViaInnertubeAPI(browseId: browseId, cookies: "")
                    // 1ページ目だけ返さず、continuation が尽きるまで全ページを集める
                    let videos = try await ContentClient.collectAllPages(initial: initial) { token in
                        try await ContentClient.fetchBrowseContinuationViaInnertubeAPI(cookies: "", continuation: token)
                    }
                    if !videos.isEmpty {
                        strixLog("プレイリスト[\(browseId)] 全\(videos.count)件")
                        return videos
                    }
                }

                // /browse で取れなかった場合も /next にフォールバック
                return try await ContentClient.fetchMixViaNextAPI(playlistId: playlistId, cookies: "")
            },
            search: { query in
                let json = try await InnertubeRequest.fetchWeb(url: YouTubeConstants.searchURL, body: ["query": query])
                return parseSearchResults(from: json)
            },
            searchPage: { continuation in
                let json = try await InnertubeRequest.fetchWeb(url: YouTubeConstants.searchURL, body: ["continuation": continuation])
                return parseSearchResults(from: json)
            },
            searchSuggestions: { query in
                try await ContentClient.fetchSearchSuggestions(query: query)
            },
            fetchRelated: { videoID in
                let json = try await ContentClient.callNextAPI(params: ["videoId": videoID], cookies: "")
                let (desc, viewCount, publishDate) = extractVideoDescription(from: json)
                return WatchNextInfo(
                    videos: findVideoRenderers(in: json).compactMap { parseVideoRenderer($0) }.filter { $0.videoId != videoID },
                    ownerAvatarURL: extractOwnerAvatarURL(from: json),
                    description: desc,
                    viewCount: viewCount,
                    publishDate: publishDate,
                    chapters: extractChapters(from: json),
                    commentCountText: extractCommentCount(from: json),
                    like: extractLikeState(from: json)
                )
            },
            setRating: { videoId, rating in
                let url = switch rating {
                case .like: YouTubeConstants.likeURL
                case .dislike: YouTubeConstants.dislikeURL
                case .none: YouTubeConstants.removeLikeURL
                }
                try await InnertubeRequest.performWeb(url: url, body: ["target": ["videoId": videoId]])
            },
            fetchChannel: { channelId in
                let cookies = ""
                return try await ContentClient.fetchChannelViaInnertube(channelId: channelId, cookies: cookies)
            },
            subscribe: { channelId in
                try await InnertubeRequest.performWeb(url: YouTubeConstants.subscribeURL, body: ["channelIds": [channelId]])
            },
            unsubscribe: { channelId in
                try await InnertubeRequest.performWeb(url: YouTubeConstants.unsubscribeURL, body: ["channelIds": [channelId]])
            },
            fetchChannelTab: { channelId, tab in
                let content = try await ContentClient.fetchChannelTabContentViaInnertube(
                    channelId: channelId, tab: tab, params: tab.defaultParams
                )
                return (content.videos, content.continuation)
            },
            fetchChannelTabPage: { continuation in
                let cookies = ""
                return try await ContentClient.fetchBrowseContinuationViaInnertubeAPI(
                    cookies: cookies, continuation: continuation
                )
            },
            fetchChannelPlaylists: { channelId in
                let content = try await ContentClient.fetchChannelTabContentViaInnertube(
                    channelId: channelId, tab: .playlists, params: ChannelTab.playlists.defaultParams
                )
                return content.playlists
            },
            fetchChannelTabContent: { channelId, tab, params in
                try await ContentClient.fetchChannelTabContentViaInnertube(
                    channelId: channelId, tab: tab, params: params ?? tab.defaultParams
                )
            },
            fetchChannelContinuation: { continuation in
                let json = try await InnertubeRequest.fetchWeb(
                    url: YouTubeConstants.browseURL, body: ["continuation": continuation]
                )
                return ContentClient.parseChannelTabContent(from: json)
            },
            fetchChannelSearch: { channelId, query in
                let json = try await InnertubeRequest.fetchWeb(
                    url: YouTubeConstants.browseURL,
                    body: ["browseId": channelId, "params": "EgZzZWFyY2jyBgQKAloA", "query": query]
                )
                return ContentClient.parseChannelTabContent(from: json)
            },
            fetchChannelAbout: { continuation in
                let json = try await InnertubeRequest.fetchWeb(
                    url: YouTubeConstants.browseURL, body: ["continuation": continuation]
                )
                return ContentClient.parseChannelAbout(from: json)
            },
            fetchComments: { videoID in
                let cookies = ""
                let json = try await ContentClient.callNextAPI(params: ["videoId": videoID], cookies: cookies)
                // /next レスポンスからコメントの continuation token を取得
                guard let token = extractCommentContinuation(from: json) else { return ([], nil) }
                // continuation token でコメント本体を取得
                let commentsJSON = try await ContentClient.callNextAPI(params: ["continuation": token], cookies: cookies)
                return parseComments(from: commentsJSON)
            },
            fetchCommentsPage: { continuation in
                let cookies = ""
                let json = try await ContentClient.callNextAPI(params: ["continuation": continuation], cookies: cookies)
                return parseComments(from: json)
            }
        )
    }()
}

// MARK: - コメント返信取得

extension ContentClient {
    /// コメント返信を continuation token で取得する
    static func fetchReplies(continuation: String) async throws -> (comments: [CommentItem], continuation: String?) {
        let json = try await callNextAPI(params: ["continuation": continuation], cookies: "")
        return parseReplies(from: json)
    }
}

// MARK: - Innertube API 共通メソッド

extension ContentClient {

    /// Innertube /browse API を認証付きで呼び出す共通メソッド（params 対応）。
    static func callBrowseAPI(browseId: String, params: String?, cookies: String) async throws -> [String: Any] {
        var body: [String: Any] = ["browseId": browseId]
        if let params { body["params"] = params }
        return try await InnertubeRequest.fetchWeb(url: YouTubeConstants.browseURL, body: body)
    }

    /// /next API を共通ヘルパーで呼び出す。
    static func callNextAPI(params: [String: Any], cookies: String) async throws -> [String: Any] {
        return try await InnertubeRequest.fetchWeb(url: YouTubeConstants.nextURL, body: params)
    }

    /// Innertube /browse (WEB client) で指定 browseId のコンテンツを取得する。
    static func fetchBrowseViaInnertubeAPI(browseId: String, cookies: String) async throws -> ([VideoItem], String?) {
        let json = try await InnertubeRequest.fetchWeb(
            url: YouTubeConstants.browseURL,
            body: ["browseId": browseId]
        )
        let videos = findVideoRenderers(in: json).compactMap { parseVideoRenderer($0) }
        let nextToken = extractContinuationToken(in: json)
        strixLog("Innertube browse[\(browseId)] \(videos.count)件 continuation=\(nextToken != nil)")
        return (videos, nextToken)
    }

    /// Innertube /browse に continuation token を使って次ページを取得する。
    static func fetchBrowseContinuationViaInnertubeAPI(cookies: String, continuation: String) async throws -> ([VideoItem], String?) {
        let json = try await InnertubeRequest.fetchWeb(
            url: YouTubeConstants.browseURL,
            body: ["continuation": continuation]
        )
        let videos = findVideoRenderers(in: json).compactMap { parseVideoRenderer($0) }
        let nextToken = extractContinuationToken(in: json)
        strixLog("Innertube browse continuation \(videos.count)件 continuation=\(nextToken != nil)")
        return (videos, nextToken)
    }

    private static func fetchHomeNextPageViaInnertubeAPI(cookies: String, continuation: String) async throws -> ([VideoItem], String?) {
        try await fetchBrowseContinuationViaInnertubeAPI(cookies: cookies, continuation: continuation)
    }

    /// continuation token が尽きるまで全ページの動画を集める。
    /// 空ページでも token が続く場合は次へ進み、同じ token が繰り返されたら打ち切る。
    static func collectAllPages(
        initial: ([VideoItem], String?),
        fetchNext: (String) async throws -> ([VideoItem], String?)
    ) async throws -> [VideoItem] {
        var videos = initial.0
        var seenTokens = Set<String>()
        var continuation = initial.1
        while let token = continuation, seenTokens.insert(token).inserted {
            let (pageVideos, nextToken) = try await fetchNext(token)
            videos.append(contentsOf: pageVideos)
            continuation = nextToken
        }
        return videos
    }
}

// MARK: - 検索サジェスト

extension ContentClient {

    /// Google の補完エンドポイントから YouTube 検索候補を取得する。
    /// client=firefox は JSONP ではなく素の JSON 配列 `["query", ["候補1", ...]]` を返す。
    static func fetchSearchSuggestions(query: String) async throws -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }

        var comps = URLComponents(string: "https://suggestqueries.google.com/complete/search")
        comps?.queryItems = [
            URLQueryItem(name: "client", value: "firefox"),
            URLQueryItem(name: "ds", value: "yt"),
            URLQueryItem(name: "hl", value: "ja"),
            URLQueryItem(name: "q", value: trimmed)
        ]
        guard let url = comps?.url else { return [] }

        var request = URLRequest(url: url)
        request.setValue(YouTubeConstants.webUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await InnertubeRequest.session.data(for: request)

        // 稀に ISO-8859-1 として返るため、UTF-8 で読めなければ latin1 経由で復元する
        let jsonData: Data = (String(data: data, encoding: .utf8) != nil)
            ? data
            : (String(data: data, encoding: .isoLatin1)?.data(using: .utf8) ?? data)

        guard let root = try? JSONSerialization.jsonObject(with: jsonData) as? [Any],
              root.count >= 2,
              let list = root[1] as? [Any] else { return [] }

        return list.compactMap { item -> String? in
            if let s = item as? String { return s }
            // youtube クライアント形式（候補が配列）への保険
            if let arr = item as? [Any], let s = arr.first as? String { return s }
            return nil
        }
    }
}

// MARK: - 認証ヘルパー

extension ContentClient {

    /// Cookie 文字列の重複を除去する（後勝ち: 同名が複数あれば最後の値を採用）
    static func deduplicateCookies(_ cookieString: String) -> String {
        var seen: [String: String] = [:]
        var order: [String] = []
        for pair in cookieString.components(separatedBy: "; ") {
            guard let eqIdx = pair.firstIndex(of: "=") else { continue }
            let name = String(pair[pair.startIndex..<eqIdx])
            guard !name.isEmpty else { continue }
            if seen[name] == nil { order.append(name) }
            seen[name] = pair
        }
        return order.compactMap { seen[$0] }.joined(separator: "; ")
    }

    /// リクエストに Cookie + SAPISIDHASH 認証ヘッダーを適用する
    static func applyAuth(to request: inout URLRequest) {
        guard let cookies = AuthState.shared.cookieString, !cookies.isEmpty else { return }
        let deduped = deduplicateCookies(cookies)
        request.setValue(deduped, forHTTPHeaderField: "Cookie")
        if let auth = buildSapisidHash(from: deduped) {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        request.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
        request.setValue(YouTubeConstants.origin, forHTTPHeaderField: "X-Origin")
    }

    /// SAPISID ハッシュを生成して Authorization ヘッダー用の文字列を返す。
    static func buildSapisidHash(from cookieString: String) -> String? {
        let pairs = cookieString.components(separatedBy: "; ")
        func cookieValue(for name: String) -> String? {
            pairs.first(where: { $0.hasPrefix("\(name)=") })
                .map { String($0.dropFirst("\(name)=".count)) }
                .flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let sapisid = cookieValue(for: "__Secure-3PAPISID")
            ?? cookieValue(for: "SAPISID") else { return nil }

        let origin = YouTubeConstants.origin
        let timestamp = Int(Date().timeIntervalSince1970)
        guard let data = "\(timestamp) \(sapisid) \(origin)".data(using: .utf8) else { return nil }
        let hash = Insecure.SHA1.hash(data: data)
            .map { String(format: "%02x", $0) }.joined()
        return "SAPISIDHASH \(timestamp)_\(hash)"
    }
}
