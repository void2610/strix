//
//  ContentClient+Channel.swift
//  Strix
//
//  Created by Shuya Izumi on 2026/04/24.
//

import Foundation

// MARK: - チャンネル情報取得

extension ContentClient {

    /// Innertube /browse でチャンネルヘッダー情報を取得する。
    static func fetchChannelViaInnertube(channelId: String, cookies: String) async throws -> ChannelInfo {
        let json = try await callBrowseAPI(browseId: channelId, params: nil, cookies: cookies)
        return parseChannelInfo(from: json, channelId: channelId)
    }

    /// ヘッダーとホーム棚は同じ /browse 応答に入っているので、1回の往復で両方作る。
    static func fetchChannelInitialViaInnertube(channelId: String) async throws -> (ChannelInfo, ChannelTabContent) {
        let json = try await callBrowseAPI(browseId: channelId, params: nil, cookies: "")
        return (parseChannelInfo(from: json, channelId: channelId),
                parseChannelTabContent(from: json, tab: .home))
    }

    /// 前後の空白と見えない文字を外し、@ で始まるものだけをハンドルとして扱う。
    static func normalizedHandle(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let invisible: Set<Unicode.Scalar> = ["\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}", "\u{200F}",
                                              "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
                                              "\u{2060}", "\u{FEFF}", "\u{00AD}"]
        let cleaned = String(String.UnicodeScalarView(raw.unicodeScalars.filter { !invisible.contains($0) }))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.hasPrefix("@"), cleaned.count > 1 else { return nil }
        return cleaned
    }

    static func parseChannelInfo(from json: [String: Any], channelId: String) -> ChannelInfo {
        let header = json["header"] as? [String: Any]
        let c4 = header?["c4TabbedHeaderRenderer"] as? [String: Any]
        let pageHeader = header?["pageHeaderRenderer"] as? [String: Any]
        let pageHeaderContent = (pageHeader?["content"] as? [String: Any])?["pageHeaderViewModel"] as? [String: Any]
        // ヘッダー情報をパース（c4TabbedHeaderRenderer または pageHeaderRenderer）
        let name = c4?["title"] as? String ?? extractTextFromPageHeader(pageHeaderContent, key: "title")

        var handleText = normalizedHandle(((c4?["channelHandleText"] as? [String: Any])?["runs"] as? [[String: Any]])?.joinedText)
        var subscriberCount = (c4?["subscriberCountText"] as? [String: Any])?["simpleText"] as? String
        var videoCountText = ((c4?["videosCountText"] as? [String: Any])?["runs"] as? [[String: Any]])?.joinedText
        if handleText == nil || subscriberCount == nil || videoCountText == nil {
            let rows = metadataRows(pageHeaderContent)
            for row in rows {
                for part in row {
                    if handleText == nil, let handle = normalizedHandle(part) {
                        handleText = handle
                    } else if subscriberCount == nil, part.contains("登録者") || part.lowercased().contains("subscriber") {
                        subscriberCount = part
                    } else if videoCountText == nil, part.contains("本の動画") || part.lowercased().contains("videos") {
                        videoCountText = part
                    }
                }
            }
        }

        let avatarThumbs = (c4?["avatar"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let pageAvatarImage = (pageHeaderContent?["image"] as? [String: Any])?["decoratedAvatarViewModel"] as? [String: Any]
        let pageAvatarSources = ((pageAvatarImage?["avatar"] as? [String: Any])?["avatarViewModel"] as? [String: Any])?["image"] as? [String: Any]
        let avatarURL = imageURL(from: (avatarThumbs ?? (pageAvatarSources?["sources"] as? [[String: Any]]))?.last?["url"] as? String)

        let bannerThumbs = (c4?["banner"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let pageBanner = (pageHeaderContent?["banner"] as? [String: Any])?["imageBannerViewModel"] as? [String: Any]
        let pageBannerSources = (pageBanner?["image"] as? [String: Any])?["sources"] as? [[String: Any]]
        let bannerURL = imageURL(from: (bannerThumbs ?? pageBannerSources)?.last?["url"] as? String)

        let titleText = ((pageHeaderContent?["title"] as? [String: Any])?["dynamicTextViewModel"] as? [String: Any])?["text"] as? [String: Any]
        let attachments = titleText?["attachmentRuns"] as? [[String: Any]] ?? []
        let isVerified = attachments.contains { containsString("CHECK_CIRCLE_FILLED", in: $0) }
            || ((c4?["badges"] as? [[String: Any]])?.contains { containsString("BADGE_STYLE_TYPE_VERIFIED", in: $0) } ?? false)

        let descriptionVM = (pageHeaderContent?["description"] as? [String: Any])?["descriptionPreviewViewModel"] as? [String: Any]
        var descriptionPreview = (descriptionVM?["description"] as? [String: Any])?["content"] as? String
        if let preview = descriptionPreview {
            let trimmed = preview.trimmingCharacters(in: .whitespacesAndNewlines)
            descriptionPreview = trimmed.isEmpty ? nil : trimmed
        }

        return ChannelInfo(
            channelId: channelId, name: name, handle: handleText,
            subscriberCount: subscriberCount, videoCount: videoCountText,
            avatarURL: avatarURL, bannerURL: bannerURL,
            subscribed: extractSubscribedState(from: json) ?? false,
            isVerified: isVerified,
            descriptionPreview: descriptionPreview,
            aboutContinuation: descriptionVM.flatMap { extractContinuationItemToken(in: $0) },
            availableTabs: parseAvailableTabs(from: json)
        )
    }

    static func metadataRows(_ pageHeader: [String: Any]?) -> [[String]] {
        guard let metadata = (pageHeader?["metadata"] as? [String: Any])?["contentMetadataViewModel"] as? [String: Any],
              let rows = metadata["metadataRows"] as? [[String: Any]] else { return [] }
        return rows.map { row in
            (row["metadataParts"] as? [[String: Any]] ?? []).compactMap {
                ($0["text"] as? [String: Any])?["content"] as? String
            }
        }.filter { !$0.isEmpty }
    }

    static func parseAvailableTabs(from json: [String: Any]) -> [ChannelTabInfo] {
        let tabs = ((json["contents"] as? [String: Any])?["twoColumnBrowseResultsRenderer"] as? [String: Any])?["tabs"] as? [[String: Any]] ?? []
        var result: [ChannelTabInfo] = []
        for entry in tabs {
            guard let renderer = entry["tabRenderer"] as? [String: Any] else { continue }
            let params = ((renderer["endpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any])?["params"] as? String
            let title = renderer["title"] as? String
            guard let tab = ChannelTab(params: params) ?? title.flatMap(ChannelTab.init(title:)),
                  !result.contains(where: { $0.tab == tab }) else { continue }
            result.append(ChannelTabInfo(tab: tab, params: params))
        }
        return result
    }

    static func containsString(_ target: String, in any: Any) -> Bool {
        if let string = any as? String { return string == target }
        if let dict = any as? [String: Any] { return dict.values.contains { containsString(target, in: $0) } }
        if let array = any as? [Any] { return array.contains { containsString(target, in: $0) } }
        return false
    }

    /// /browse の応答からチャンネルの登録状態を取り出す。
    /// pageHeaderRenderer の subscribeButtonViewModel は、押したときの切り替え先（登録側 false・解除側 true）を
    /// 両方持つだけで、実際の状態は frameworkUpdates の subscriptionStateEntity にある。
    /// ボタンの stateEntityStoreKey と同じキーのものを引く。旧 c4TabbedHeaderRenderer は subscribeButtonRenderer に直接持つ。
    static func extractSubscribedState(from response: [String: Any]) -> Bool? {
        let header = response["header"]
        if let key = findValue(forKey: "subscribeButtonViewModel", in: header)
            .flatMap({ ($0 as? [String: Any])?["stateEntityStoreKey"] as? String }) {
            let mutations = ((response["frameworkUpdates"] as? [String: Any])?["entityBatchUpdate"] as? [String: Any])?["mutations"] as? [[String: Any]]
            // entityKey は URL エンコードされて届くことがあるため、戻してから比べる
            let normalized = key.removingPercentEncoding ?? key
            for mutation in mutations ?? [] {
                guard let entityKey = mutation["entityKey"] as? String,
                      (entityKey.removingPercentEncoding ?? entityKey) == normalized,
                      let entity = (mutation["payload"] as? [String: Any])?["subscriptionStateEntity"] as? [String: Any],
                      let subscribed = entity["subscribed"] as? Bool else { continue }
                return subscribed
            }
            return nil
        }
        return (findValue(forKey: "subscribeButtonRenderer", in: header) as? [String: Any])?["subscribed"] as? Bool
    }

    /// 入れ子の辞書・配列から、指定したキーの値を最初に見つけたものを返す
    static func findValue(forKey target: String, in any: Any?) -> Any? {
        if let dict = any as? [String: Any] {
            if let value = dict[target] { return value }
            for value in dict.values {
                if let found = findValue(forKey: target, in: value) { return found }
            }
        } else if let array = any as? [Any] {
            for value in array {
                if let found = findValue(forKey: target, in: value) { return found }
            }
        }
        return nil
    }

    /// チャンネルの特定タブを取得する（params でタブを切り替え）。
    static func fetchChannelTabContentViaInnertube(channelId: String, tab: ChannelTab, params: String?) async throws -> ChannelTabContent {
        let json = try await callBrowseAPI(browseId: channelId, params: params, cookies: "")
        return parseChannelTabContent(from: json, tab: tab)
    }

    /// pageHeaderViewModel からテキストを抽出するヘルパー
    static func extractTextFromPageHeader(_ pageHeader: [String: Any]?, key: String) -> String? {
        guard let ph = pageHeader else { return nil }
        if let titleVM = (ph[key] as? [String: Any])?["dynamicTextViewModel"] as? [String: Any] {
            return (titleVM["text"] as? [String: Any])?["content"] as? String
        }
        return (ph[key] as? [String: Any])?["content"] as? String
    }
}

// MARK: - 概要

extension ContentClient {
    static func parseChannelAbout(from json: Any) -> ChannelAbout {
        guard let vm = findValue(forKey: "aboutChannelViewModel", in: json) as? [String: Any] else { return ChannelAbout() }
        var about = ChannelAbout()
        about.description = (vm["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if about.description?.isEmpty == true { about.description = nil }
        about.subscriberCountText = vm["subscriberCountText"] as? String
        about.videoCountText = vm["videoCountText"] as? String
        about.viewCountText = vm["viewCountText"] as? String
        about.joinedDateText = (vm["joinedDateText"] as? [String: Any])?["content"] as? String ?? vm["joinedDateText"] as? String
        about.countryText = (vm["country"] as? [String: Any])?["content"] as? String ?? vm["country"] as? String
            ?? (vm["countryText"] as? [String: Any])?["content"] as? String ?? vm["countryText"] as? String
        about.canonicalChannelUrl = vm["canonicalChannelUrl"] as? String
        about.links = (vm["links"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let linkVM = entry["channelExternalLinkViewModel"] as? [String: Any],
                  let title = (linkVM["title"] as? [String: Any])?["content"] as? String else { return nil }
            let link = linkVM["link"] as? [String: Any]
            let displayText = link?["content"] as? String ?? title
            var urlString: String?
            for run in link?["commandRuns"] as? [[String: Any]] ?? [] {
                let command = (run["onTap"] as? [String: Any])?["innertubeCommand"] as? [String: Any]
                if let raw = (command?["urlEndpoint"] as? [String: Any])?["url"] as? String {
                    urlString = unwrapRedirectURL(raw)
                    break
                }
            }
            if urlString == nil { urlString = displayText.hasPrefix("http") ? displayText : "https://\(displayText)" }
            guard let urlString, let url = URL(string: urlString) else { return nil }
            let faviconSources = (linkVM["favicon"] as? [String: Any])?["sources"] as? [[String: Any]]
            return ChannelExternalLink(title: title, displayText: displayText, url: url,
                                       faviconURL: imageURL(from: faviconSources?.last?["url"] as? String))
        }
        return about
    }

    static func unwrapRedirectURL(_ raw: String) -> String {
        guard let components = URLComponents(string: raw),
              components.host?.contains("youtube.com") == true,
              components.path == "/redirect",
              let target = components.queryItems?.first(where: { $0.name == "q" })?.value,
              !target.isEmpty else { return raw }
        return target
    }
}

// MARK: - タブの中身

extension ContentClient {
    static func parseChannelTabContent(from json: [String: Any], tab: ChannelTab? = nil) -> ChannelTabContent {
        let root: Any = json["contents"] ?? json["onResponseReceivedActions"] ?? json
        var content = ChannelTabContent()
        content.continuation = extractContinuationItemToken(in: root)
        content.sortOptions = parseSortOptions(from: root)
        if tab == .home {
            content.shelves = parseShelves(from: root)
            content.videos = content.shelves.flatMap(\.videos)
            // 続きの棚があるチャンネルでは continuation が返るので捨てない
            return content
        }
        // ホームの続き（continuation 応答）でも棚が返る
        content.shelves = parseShelves(from: root)
        content.videos = parseChannelVideos(from: root)
        content.shorts = parseShorts(from: root)
        content.playlists = parsePlaylistLockups(from: root) + parseGridShows(from: root)
        content.posts = parsePosts(from: root)
        return content
    }

    static func parseChannelVideos(from root: Any) -> [VideoItem] {
        let shortIds = Set(parseShorts(from: root).map(\.videoId))
        var seen = Set<String>()
        return findVideoRenderers(in: root)
            .filter { renderer in
                guard let type = renderer["contentType"] as? String else { return true }
                return type == "LOCKUP_CONTENT_TYPE_VIDEO"
            }
            .compactMap { channelVideo(from: $0) }
            .filter { !shortIds.contains($0.videoId) && seen.insert($0.videoId).inserted }
    }

    /// チャンネルページの動画だけ、lockup の metadataRows 最終行 [視聴回数, 日時] を付ける。
    /// 共通の parseLockupViewModel は変えない（ホームや関連動画の表示に影響するため）。
    static func channelVideo(from renderer: [String: Any]) -> VideoItem? {
        guard let video = parseVideoRenderer(renderer) else { return nil }
        guard video.viewCountText == nil,
              let lmvm = (renderer["metadata"] as? [String: Any])?["lockupMetadataViewModel"] as? [String: Any],
              let cmvm = (lmvm["metadata"] as? [String: Any])?["contentMetadataViewModel"] as? [String: Any],
              let rows = cmvm["metadataRows"] as? [[String: Any]],
              let parts = rows.last?["metadataParts"] as? [[String: Any]], parts.count >= 2 else { return video }
        let texts = parts.compactMap { ($0["text"] as? [String: Any])?["content"] as? String }
        guard texts.count >= 2 else { return video }
        // 最終行が視聴回数・日時で、チャンネル名として拾われている場合は名前を外す
        let channelName = (texts[0] == video.channelName && video.channelId == nil) ? nil : video.channelName
        guard texts[0] != channelName else { return video }
        return VideoItem(videoId: video.videoId, title: video.title, channelId: video.channelId,
                         channelName: channelName, thumbnailURL: video.thumbnailURL,
                         channelAvatarURL: video.channelAvatarURL,
                         viewCountText: texts[0], timePostedText: texts[1],
                         playlistId: video.playlistId, feedbackTokens: video.feedbackTokens,
                         setVideoId: video.setVideoId)
    }

    static func parseSortOptions(from root: Any) -> [ChannelSortOption] {
        var options: [ChannelSortOption] = []
        collectValues(forKey: "chipViewModel", in: root) { value in
            guard let chip = value as? [String: Any],
                  let title = chip["text"] as? String,
                  let command = (chip["tapCommand"] as? [String: Any])?["innertubeCommand"] as? [String: Any],
                  let token = (command["continuationCommand"] as? [String: Any])?["token"] as? String,
                  !options.contains(where: { $0.continuation == token }) else { return }
            options.append(ChannelSortOption(title: title, continuation: token, selected: chip["selected"] as? Bool ?? false))
        }
        return options
    }

    static func parseShorts(from root: Any) -> [VideoItem] {
        var items: [VideoItem] = []
        var seen = Set<String>()
        collectValues(forKey: "shortsLockupViewModel", in: root) { value in
            guard let vm = value as? [String: Any] else { return }
            let command = (vm["onTap"] as? [String: Any])?["innertubeCommand"] as? [String: Any]
            guard let videoId = (command?["reelWatchEndpoint"] as? [String: Any])?["videoId"] as? String,
                  seen.insert(videoId).inserted else { return }
            let overlay = vm["overlayMetadata"] as? [String: Any]
            let title = (overlay?["primaryText"] as? [String: Any])?["content"] as? String ?? ""
            let parts = (overlay?["secondRow"] as? [String: Any])?["metadataParts"] as? [[String: Any]]
            let thumbVM = (vm["thumbnailViewModel"] as? [String: Any])?["thumbnailViewModel"] as? [String: Any]
            let sources = (thumbVM?["image"] as? [String: Any])?["sources"] as? [[String: Any]]
            items.append(VideoItem(videoId: videoId, title: title,
                                   thumbnailURL: imageURL(from: sources?.last?["url"] as? String),
                                   viewCountText: (parts?.first?["text"] as? [String: Any])?["content"] as? String))
        }
        return items
    }

    static func parsePosts(from root: Any) -> [ChannelPostItem] {
        var items: [ChannelPostItem] = []
        var seen = Set<String>()
        for key in ["backstagePostRenderer", "postRenderer"] {
            collectValues(forKey: key, in: root) { value in
                guard let post = value as? [String: Any],
                      let postId = post["postId"] as? String, seen.insert(postId).inserted else { return }
                let authorRuns = (post["authorText"] as? [String: Any])?["runs"] as? [[String: Any]]
                let thumbs = (post["authorThumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
                let contentRuns = (post["contentText"] as? [String: Any])?["runs"] as? [[String: Any]]
                let attachment = post["backstageAttachment"] as? [String: Any]
                var images: [URL] = []
                if let multi = attachment?["postMultiImageRenderer"] as? [String: Any] {
                    // 複数画像: images の各 backstageImageRenderer を全部取る
                    for entry in multi["images"] as? [[String: Any]] ?? [] {
                        let renderer = entry["backstageImageRenderer"] as? [String: Any] ?? entry
                        let thumbs = (renderer["image"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
                        if let url = imageURL(from: thumbs?.last?["url"] as? String) { images.append(url) }
                    }
                } else if let img = (attachment?["backstageImageRenderer"] as? [String: Any])?["image"] as? [String: Any],
                          let imgThumbs = img["thumbnails"] as? [[String: Any]] {
                    if let url = imageURL(from: imgThumbs.last?["url"] as? String) { images = [url] }
                } else if let video = attachment?["videoRenderer"] as? [String: Any],
                          let videoThumbs = (video["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]] {
                    if let url = imageURL(from: videoThumbs.last?["url"] as? String) { images = [url] }
                }
                let publishedRuns = (post["publishedTimeText"] as? [String: Any])?["runs"] as? [[String: Any]]
                items.append(ChannelPostItem(
                    id: postId,
                    authorName: authorRuns?.first?["text"] as? String,
                    authorAvatarURL: imageURL(from: thumbs?.last?["url"] as? String),
                    text: contentRuns?.joinedText.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                    imageURLs: images,
                    publishedText: publishedRuns?.joinedText,
                    likeCountText: (post["voteCount"] as? [String: Any])?["simpleText"] as? String
                ))
            }
        }
        return items
    }

    static func parseGridShows(from root: Any) -> [ChannelPlaylistItem] {
        var items: [ChannelPlaylistItem] = []
        collectValues(forKey: "gridShowRenderer", in: root) { value in
            guard let show = value as? [String: Any],
                  let title = (show["title"] as? [String: Any])?["simpleText"] as? String,
                  let browseId = ((show["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any])?["browseId"] as? String else { return }
            let playlistId = browseId.hasPrefix("VL") ? String(browseId.dropFirst(2)) : browseId
            let thumbRenderer = (show["thumbnailRenderer"] as? [String: Any])?["showCustomThumbnailRenderer"] as? [String: Any]
            let thumbs = (thumbRenderer?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
            var episodeText: String?
            for overlay in show["thumbnailOverlays"] as? [[String: Any]] ?? [] {
                let runs = ((overlay["thumbnailOverlayBottomPanelRenderer"] as? [String: Any])?["text"] as? [String: Any])?["runs"] as? [[String: Any]]
                if let runs { episodeText = runs.joinedText; break }
            }
            items.append(ChannelPlaylistItem(playlistId: playlistId, title: title,
                                             thumbnailURL: imageURL(from: thumbs?.last?["url"] as? String),
                                             videoCount: episodeText))
        }
        return items
    }

    /// JSON ツリーから lockupViewModel (PLAYLIST/ALBUM/PODCAST) をパースしてプレイリスト一覧を返す。
    static func parsePlaylistLockups(from json: Any) -> [ChannelPlaylistItem] {
        var items: [ChannelPlaylistItem] = []
        findLockups(in: json, items: &items)
        return items
    }

    private static func findLockups(in json: Any, items: inout [ChannelPlaylistItem]) {
        if let dict = json as? [String: Any] {
            if let lvm = dict["lockupViewModel"] as? [String: Any],
               let contentType = lvm["contentType"] as? String,
               contentType.contains("PLAYLIST") || contentType.contains("ALBUM") || contentType.contains("PODCAST"),
               let contentId = lvm["contentId"] as? String {
                let meta = (lvm["metadata"] as? [String: Any])?["lockupMetadataViewModel"] as? [String: Any]
                let title = (meta?["title"] as? [String: Any])?["content"] as? String ?? contentId
                let ci = lvm["contentImage"] as? [String: Any]
                let ctvm = ci?["collectionThumbnailViewModel"] as? [String: Any] ?? ci?["thumbnailViewModel"] as? [String: Any]
                let primaryThumb = (ctvm?["primaryThumbnail"] as? [String: Any])?["thumbnailViewModel"] as? [String: Any] ?? ctvm
                // サムネイル: collectionThumbnailViewModel.primaryThumbnail.thumbnailViewModel.image.sources
                let thumbSrcs = (primaryThumb?["image"] as? [String: Any])?["sources"] as? [[String: Any]]
                // 動画数: overlays 内の thumbnailBadgeViewModel.text
                var videoCount: String?
                for overlay in primaryThumb?["overlays"] as? [[String: Any]] ?? [] {
                    if let badge = overlay["thumbnailOverlayBadgeViewModel"] as? [String: Any],
                       let badges = badge["thumbnailBadges"] as? [[String: Any]],
                       let text = (badges.first?["thumbnailBadgeViewModel"] as? [String: Any])?["text"] as? String {
                        videoCount = text
                        break
                    }
                }
                if !items.contains(where: { $0.playlistId == contentId }) {
                    items.append(ChannelPlaylistItem(playlistId: contentId, title: title,
                                                     thumbnailURL: imageURL(from: thumbSrcs?.first?["url"] as? String),
                                                     videoCount: videoCount))
                }
            } else {
                for value in dict.values { findLockups(in: value, items: &items) }
            }
        } else if let array = json as? [Any] {
            for item in array { findLockups(in: item, items: &items) }
        }
    }

    static func collectValues(forKey target: String, in any: Any, _ handler: (Any) -> Void) {
        if let dict = any as? [String: Any] {
            if let value = dict[target] { handler(value); return }
            for value in dict.values { collectValues(forKey: target, in: value, handler) }
        } else if let array = any as? [Any] {
            for item in array { collectValues(forKey: target, in: item, handler) }
        }
    }
}

// MARK: - ホーム棚

extension ContentClient {
    static func parseShelves(from root: Any) -> [ChannelShelf] {
        var shelves: [ChannelShelf] = []
        collectShelfItems(in: root, into: &shelves)
        return shelves.filter { !$0.isEmpty }
    }

    private static func collectShelfItems(in any: Any, into shelves: inout [ChannelShelf]) {
        if let array = any as? [Any] {
            for item in array { collectShelfItems(in: item, into: &shelves) }
            return
        }
        guard let dict = any as? [String: Any] else { return }
        if let featured = dict["channelVideoPlayerRenderer"] as? [String: Any],
           let videoId = featured["videoId"] as? String {
            let title = ((featured["title"] as? [String: Any])?["runs"] as? [[String: Any]])?.joinedText ?? ""
            if !title.isEmpty {
                shelves.append(ChannelShelf(id: "featured-\(videoId)", title: "紹介動画", videos: [VideoItem(
                    videoId: videoId, title: title,
                    thumbnailURL: URL(string: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"),
                    viewCountText: (featured["viewCountText"] as? [String: Any])?["simpleText"] as? String
                        ?? ((featured["viewCountText"] as? [String: Any])?["runs"] as? [[String: Any]])?.joinedText,
                    timePostedText: (featured["publishedTimeText"] as? [String: Any])?["simpleText"] as? String
                        ?? ((featured["publishedTimeText"] as? [String: Any])?["runs"] as? [[String: Any]])?.joinedText
                )]))
            }
            return
        }
        if let shelf = dict["shelfRenderer"] as? [String: Any] {
            if let parsed = parseShelf(shelf, index: shelves.count) { shelves.append(parsed) }
            return
        }
        if let reel = dict["reelShelfRenderer"] as? [String: Any] {
            let title = ((reel["title"] as? [String: Any])?["runs"] as? [[String: Any]])?.joinedText ?? "ショート"
            let shorts = parseShorts(from: reel["items"] ?? [])
            if !shorts.isEmpty {
                shelves.append(ChannelShelf(id: "reel-\(shelves.count)", title: title, shorts: shorts, destination: .tab(.shorts)))
            }
            return
        }
        for value in dict.values { collectShelfItems(in: value, into: &shelves) }
    }

    private static func parseShelf(_ shelf: [String: Any], index: Int) -> ChannelShelf? {
        let title = ((shelf["title"] as? [String: Any])?["runs"] as? [[String: Any]])?.joinedText ?? ""
        guard !title.isEmpty else { return nil }
        let items = ((shelf["content"] as? [String: Any])?["horizontalListRenderer"] as? [String: Any])?["items"] as? [Any] ?? []
        var result = ChannelShelf(id: "shelf-\(index)-\(title)", title: title)
        result.videos = parseChannelVideos(from: items)
        result.shorts = parseShorts(from: items)
        result.playlists = parsePlaylistLockups(from: items)
        result.posts = parsePosts(from: items)
        result.channels = parseGridChannels(from: items)
        let endpoint = (shelf["endpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any]
        if let browseId = endpoint?["browseId"] as? String {
            if browseId.hasPrefix("VL") {
                result.destination = .playlist(id: String(browseId.dropFirst(2)), title: title)
            } else if let tab = ChannelTab(params: endpoint?["params"] as? String), tab != .home {
                result.destination = .tab(tab)
            }
        }
        if result.destination == nil, !result.posts.isEmpty { result.destination = .tab(.posts) }
        return result.isEmpty ? nil : result
    }

    static func parseGridChannels(from root: Any) -> [ChannelShelfChannel] {
        var channels: [ChannelShelfChannel] = []
        collectValues(forKey: "gridChannelRenderer", in: root) { value in
            guard let channel = value as? [String: Any],
                  let channelId = channel["channelId"] as? String,
                  let name = (channel["title"] as? [String: Any])?["simpleText"] as? String else { return }
            let thumbs = (channel["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
            let videoRuns = (channel["videoCountText"] as? [String: Any])?["runs"] as? [[String: Any]]
            channels.append(ChannelShelfChannel(
                channelId: channelId, name: name,
                avatarURL: imageURL(from: thumbs?.last?["url"] as? String),
                subscriberCount: (channel["subscriberCountText"] as? [String: Any])?["simpleText"] as? String,
                videoCount: videoRuns?.joinedText
            ))
        }
        return channels
    }
}
