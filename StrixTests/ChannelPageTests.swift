//
//  ChannelPageTests.swift
//  StrixTests
//

import Testing
import Foundation
@testable import Strix

// MARK: - 共有 URL

struct ChannelShareURLTests {
    private func info(handle: String?) -> ChannelInfo {
        ChannelInfo(channelId: "UC123", name: "テスト", handle: handle,
                    subscriberCount: nil, videoCount: nil, avatarURL: nil, bannerURL: nil)
    }

    @Test func handleURL() {
        #expect(info(handle: "@HikakinTV").shareURL.absoluteString == "https://www.youtube.com/@HikakinTV")
        #expect(info(handle: "HikakinTV").shareURL.absoluteString == "https://www.youtube.com/channel/UC123")
    }

    @Test func channelIdURLWhenNoHandle() {
        #expect(info(handle: nil).shareURL.absoluteString == "https://www.youtube.com/channel/UC123")
        #expect(info(handle: "").shareURL.absoluteString == "https://www.youtube.com/channel/UC123")
        #expect(info(handle: "@").shareURL.absoluteString == "https://www.youtube.com/channel/UC123")
    }

    @Test func japaneseHandleIsPercentEncoded() {
        let url = info(handle: "@ヒカキン").shareURL
        #expect(url.absoluteString == "https://www.youtube.com/@%E3%83%92%E3%82%AB%E3%82%AD%E3%83%B3")
        #expect(url.absoluteString.removingPercentEncoding == "https://www.youtube.com/@ヒカキン")
    }
}

// MARK: - ヘッダー・タブ解析（実際の応答を小さくしたもの）

struct ChannelInfoParsingTests {
    private func response() -> [String: Any] {
        [
            "header": ["pageHeaderRenderer": ["content": ["pageHeaderViewModel": [
                "title": ["dynamicTextViewModel": ["text": [
                    "content": "HikakinTV",
                    "attachmentRuns": [["element": ["type": ["imageType": ["image": ["sources": [["clientResource": ["imageName": "CHECK_CIRCLE_FILLED"]]]]]]]]]
                ]]],
                "metadata": ["contentMetadataViewModel": ["metadataRows": [
                    ["metadataParts": [["text": ["content": "@HikakinTV"]]]],
                    ["metadataParts": [
                        ["text": ["content": "チャンネル登録者数 2000万人"]],
                        ["text": ["content": "3852 本の動画"]]
                    ]]
                ]]],
                "description": ["descriptionPreviewViewModel": [
                    "description": ["content": "チャンネル登録ありがとうございます。 "],
                    "rendererContext": ["commandContext": ["onTap": ["innertubeCommand": [
                        "showEngagementPanelEndpoint": ["engagementPanel": ["engagementPanelSectionListRenderer": [
                            "content": ["sectionListRenderer": ["contents": [[
                                "itemSectionRenderer": ["contents": [[
                                    "continuationItemRenderer": ["continuationEndpoint": ["continuationCommand": ["token": "about-token"]]]
                                ]]]
                            ]]]]
                        ]]]
                    ]]]]
                ]]
            ]]]],
            "contents": ["twoColumnBrowseResultsRenderer": ["tabs": [
                ["tabRenderer": ["title": "ホーム", "endpoint": ["browseEndpoint": ["params": "EghmZWF0dXJlZPIGBAoCMgA%3D"]]]],
                ["tabRenderer": ["title": "動画", "endpoint": ["browseEndpoint": ["params": "EgZ2aWRlb3PyBgQKAjoA"]]]],
                ["tabRenderer": ["title": "ショート", "endpoint": ["browseEndpoint": ["params": "EgZzaG9ydHPyBgUKA5oBAA%3D%3D"]]]],
                ["tabRenderer": ["title": "メンバーシップ", "endpoint": ["browseEndpoint": ["params": "EgttZW1iZXJzaGlw"]]]],
                ["expandableTabRenderer": ["title": "検索", "endpoint": ["browseEndpoint": ["params": "EgZzZWFyY2jyBgQKAloA"]]]]
            ]]]
        ]
    }

    @Test func parsesHeaderMetadataInRightSlots() {
        let info = ContentClient.parseChannelInfo(from: response(), channelId: "UC123")
        #expect(info.name == "HikakinTV")
        #expect(info.handle == "@HikakinTV")
        #expect(info.subscriberCount == "チャンネル登録者数 2000万人")
        #expect(info.videoCount == "3852 本の動画")
        #expect(info.isVerified)
        #expect(info.descriptionPreview == "チャンネル登録ありがとうございます。")
        #expect(info.aboutContinuation == "about-token")
    }

    @Test func onlyExistingSupportedTabsAreShown() {
        let info = ContentClient.parseChannelInfo(from: response(), channelId: "UC123")
        // 応答にショートのタブがあってもタブ列には出さない
        #expect(info.tabs == [.home, .videos])
        #expect(ChannelTab(params: "EgZzaG9ydHPyBgUKA5oBAA%3D%3D") == nil)
        #expect(ChannelTab(title: "ショート") == nil)
        #expect(ChannelTab(title: "Shorts") == nil)
    }

    @Test func tabFromParams() {
        #expect(ChannelTab(params: "EgdzdHJlYW1z8gYECgJ6AA%3D%3D") == .live)
        #expect(ChannelTab(params: "Eghwb2RjYXN0c_IGBQoDugEA") == .podcasts)
        #expect(ChannelTab(params: "EgVwb3N0c_IGBAoCSgA%3D") == .posts)
        #expect(ChannelTab(params: "EgVzaG93c_IGBAoCYgA%3D") == .shows)
        #expect(ChannelTab(params: nil) == nil)
        #expect(ChannelTab(params: "invalid!!") == nil)
    }
}

// MARK: - 概要解析

struct ChannelAboutParsingTests {
    @Test func parsesAboutAndUnwrapsLinks() {
        let json: [String: Any] = ["onResponseReceivedActions": [[
            "appendContinuationItemsAction": ["continuationItems": [[
                "aboutChannelRenderer": ["metadata": ["aboutChannelViewModel": [
                    "description": "説明文です。\nhttps://example.com",
                    "subscriberCountText": "チャンネル登録者数 2000万人",
                    "videoCountText": "3,852 本の動画",
                    "viewCountText": "17,149,004,847回視聴",
                    "joinedDateText": ["content": "2011/07/19 に登録"],
                    "canonicalChannelUrl": "http://www.youtube.com/@HikakinTV",
                    "links": [[
                        "channelExternalLinkViewModel": [
                            "title": ["content": "X"],
                            "link": [
                                "content": "twitter.com/hikakin",
                                "commandRuns": [["onTap": ["innertubeCommand": ["urlEndpoint": [
                                    "url": "https://www.youtube.com/redirect?event=channel_description&q=https%3A%2F%2Ftwitter.com%2Fhikakin"
                                ]]]]]
                            ],
                            "favicon": ["sources": [["url": "https://example.com/favicon.png"]]]
                        ]
                    ]]
                ]]]
            ]]]
        ]]]
        let about = ContentClient.parseChannelAbout(from: json)
        #expect(about.description?.hasPrefix("説明文です。") == true)
        #expect(about.subscriberCountText == "チャンネル登録者数 2000万人")
        #expect(about.videoCountText == "3,852 本の動画")
        #expect(about.viewCountText == "17,149,004,847回視聴")
        #expect(about.joinedDateText == "2011/07/19 に登録")
        #expect(about.links.count == 1)
        #expect(about.links.first?.url.absoluteString == "https://twitter.com/hikakin")
        #expect(about.links.first?.displayText == "twitter.com/hikakin")
    }

    @Test func emptyAboutWhenMissing() {
        let about = ContentClient.parseChannelAbout(from: [String: Any]())
        #expect(about.description == nil)
        #expect(about.links.isEmpty)
    }

    @Test func aboutValueDropsDuplicatedTitle() {
        // 見出しと値で同じ言葉が二重にならない
        #expect(ChannelAboutSheet.displayValue(title: "チャンネル登録者数", value: "チャンネル登録者数 2000万人") == "2000万人")
        #expect(ChannelAboutSheet.displayValue(title: "動画", value: "3,852 本の動画") == "3,852 本")
        #expect(ChannelAboutSheet.displayValue(title: "動画", value: "3852 本の動画") == "3852 本")
        // 二重でない値はそのまま
        #expect(ChannelAboutSheet.displayValue(title: "総再生回数", value: "17,149,004,847回視聴") == "17,149,004,847回視聴")
        #expect(ChannelAboutSheet.displayValue(title: "登録日", value: "2011/07/19 に登録") == "2011/07/19 に登録")
        #expect(ChannelAboutSheet.displayValue(title: "国", value: "日本") == "日本")
        #expect(ChannelAboutSheet.displayValue(title: "動画", value: nil) == nil)
        #expect(ChannelAboutSheet.displayValue(title: "動画", value: "  ") == nil)
    }
}

// MARK: - タブ中身解析

struct ChannelTabContentParsingTests {
    private func lockup(id: String, title: String, type: String = "LOCKUP_CONTENT_TYPE_VIDEO") -> [String: Any] {
        ["lockupViewModel": [
            "contentId": id,
            "contentType": type,
            "contentImage": ["thumbnailViewModel": ["image": ["sources": [["url": "https://i.ytimg.com/vi/\(id)/hq.jpg"]]]]],
            "metadata": ["lockupMetadataViewModel": [
                "title": ["content": title],
                "metadata": ["contentMetadataViewModel": ["metadataRows": [
                    ["metadataParts": [["text": ["content": "26万回視聴"]], ["text": ["content": "4 時間前"]]]]
                ]]]
            ]]
        ]]
    }

    @Test func videosChipsAndContinuationIgnoreHeader() {
        let json: [String: Any] = [
            "header": ["pageHeaderRenderer": ["description": [
                "continuationItemRenderer": ["continuationEndpoint": ["continuationCommand": ["token": "about-token"]]]
            ]]],
            "contents": ["twoColumnBrowseResultsRenderer": ["tabs": [[
                "tabRenderer": ["content": ["richGridRenderer": [
                    "header": ["chipBarViewModel": ["chips": [
                        ["chipViewModel": ["text": "新しい順", "selected": true,
                                           "tapCommand": ["innertubeCommand": ["continuationCommand": ["token": "sort-new"]]]]],
                        ["chipViewModel": ["text": "人気の動画", "selected": false,
                                           "tapCommand": ["innertubeCommand": ["continuationCommand": ["token": "sort-popular"]]]]],
                        ["chipViewModel": ["text": "古い順", "selected": false,
                                           "tapCommand": ["innertubeCommand": ["continuationCommand": ["token": "sort-old"]]]]]
                    ]]],
                    "contents": [
                        ["richItemRenderer": ["content": lockup(id: "v1", title: "動画1")]],
                        ["continuationItemRenderer": ["continuationEndpoint": ["continuationCommand": ["token": "page2"]]]]
                    ]
                ]]]
            ]]]]
        ]
        let content = ContentClient.parseChannelTabContent(from: json, tab: .videos)
        #expect(content.videos.map(\.videoId) == ["v1"])
        #expect(content.videos.first?.viewCountText == "26万回視聴")
        #expect(content.videos.first?.timePostedText == "4 時間前")
        #expect(content.continuation == "page2")
        #expect(content.sortOptions.map(\.title) == ["新しい順", "人気の動画", "古い順"])
        #expect(content.sortOptions.first?.selected == true)
    }

    @Test func shortsAreDroppedFromSearchResults() {
        // 検索結果にショートが混ざっても出さず、普通の動画として紛れ込む分も除く
        func shortLockup(id: String) -> [String: Any] {
            ["shortsLockupViewModel": [
                "onTap": ["innertubeCommand": ["reelWatchEndpoint": ["videoId": id]]],
                "overlayMetadata": ["primaryText": ["content": "ショート\(id)"]]
            ]]
        }
        // 実際の検索応答では videoRenderer のまま reelWatchEndpoint / SHORTS の印で届く
        func videoRenderer(id: String, title: String, endpoint: String, style: String) -> [String: Any] {
            ["videoRenderer": [
                "videoId": id,
                "title": ["runs": [["text": title]]],
                "navigationEndpoint": [endpoint: ["videoId": id]],
                "thumbnailOverlays": [["thumbnailOverlayTimeStatusRenderer": ["style": style]]]
            ]]
        }
        let search: [String: Any] = ["contents": [
            lockup(id: "v1", title: "動画1"),
            shortLockup(id: "s1"),
            lockup(id: "s1", title: "ショートs1"),
            videoRenderer(id: "s3", title: "ショートs3", endpoint: "reelWatchEndpoint", style: "SHORTS"),
            videoRenderer(id: "s4", title: "ショートs4", endpoint: "watchEndpoint", style: "SHORTS"),
            videoRenderer(id: "v3", title: "動画3", endpoint: "watchEndpoint", style: "DEFAULT"),
            ["reelShelfRenderer": [
                "title": ["runs": [["text": "ショート"]]],
                "items": [shortLockup(id: "s2")]
            ]],
            lockup(id: "v2", title: "動画2")
        ]]
        let parsed = ContentClient.parseChannelTabContent(from: search)
        #expect(parsed.videos.map(\.videoId) == ["v1", "v3", "v2"])
        #expect(parsed.shelves.isEmpty)
    }

    @Test func podcastAndShowAndPost() {
        let podcast: [String: Any] = ["contents": [lockup(id: "PLpod", title: "ポッドキャスト", type: "LOCKUP_CONTENT_TYPE_PODCAST")]]
        #expect(ContentClient.parseChannelTabContent(from: podcast, tab: .podcasts).playlists.first?.playlistId == "PLpod")

        let show: [String: Any] = ["contents": [[
            "gridShowRenderer": [
                "title": ["simpleText": "番組1"],
                "navigationEndpoint": ["browseEndpoint": ["browseId": "VLPLshow"]],
                "thumbnailOverlays": [["thumbnailOverlayBottomPanelRenderer": ["text": ["runs": [["text": "エピソード数: "], ["text": "11"]]]]]]
            ]
        ]]]
        let parsedShow = ContentClient.parseChannelTabContent(from: show, tab: .shows)
        #expect(parsedShow.playlists.first?.playlistId == "PLshow")
        #expect(parsedShow.playlists.first?.videoCount == "エピソード数: 11")

        let post: [String: Any] = ["contents": [[
            "backstagePostRenderer": [
                "postId": "p1",
                "authorText": ["runs": [["text": "HikakinTV"]]],
                "contentText": ["runs": [["text": "投稿本文"]]],
                "publishedTimeText": ["runs": [["text": "10 日前"]]],
                "voteCount": ["simpleText": "2286"],
                "backstageAttachment": ["backstageImageRenderer": ["image": ["thumbnails": [["url": "//yt3.ggpht.com/post.jpg"]]]]]
            ]
        ]]]
        let parsedPost = ContentClient.parseChannelTabContent(from: post, tab: .posts)
        #expect(parsedPost.posts.first?.text == "投稿本文")
        #expect(parsedPost.posts.first?.publishedText == "10 日前")
        #expect(parsedPost.posts.first?.likeCountText == "2286")
        #expect(parsedPost.posts.first?.imageURL?.absoluteString == "https://yt3.ggpht.com/post.jpg")
    }

    @Test func homeShelvesKeepOrderAndDestinations() {
        func shelf(title: String, endpoint: [String: Any], items: [Any]) -> [String: Any] {
            ["itemSectionRenderer": ["contents": [[
                "shelfRenderer": [
                    "title": ["runs": [["text": title]]],
                    "endpoint": ["browseEndpoint": endpoint],
                    "content": ["horizontalListRenderer": ["items": items]]
                ]
            ]]]]
        }
        let json: [String: Any] = ["contents": ["twoColumnBrowseResultsRenderer": ["tabs": [[
            "tabRenderer": ["content": ["sectionListRenderer": ["contents": [
                shelf(title: "動画", endpoint: ["browseId": "UC123", "params": "EgZ2aWRlb3MYAyAAcALyBg0KCzoEIgIIBKIBAggB"],
                      items: [lockup(id: "v1", title: "動画1")]),
                ["itemSectionRenderer": ["contents": [[
                    "reelShelfRenderer": [
                        "title": ["runs": [["text": "ショート"]]],
                        "items": [["shortsLockupViewModel": [
                            "onTap": ["innertubeCommand": ["reelWatchEndpoint": ["videoId": "s1"]]],
                            "overlayMetadata": ["primaryText": ["content": "ショート1"]]
                        ]]]
                    ]
                ]]]],
                shelf(title: "おすすめ", endpoint: [:],
                      items: [lockup(id: "v3", title: "動画3"),
                              ["shortsLockupViewModel": [
                                  "onTap": ["innertubeCommand": ["reelWatchEndpoint": ["videoId": "s2"]]],
                                  "overlayMetadata": ["primaryText": ["content": "ショート2"]]
                              ]],
                              lockup(id: "s2", title: "ショート2")]),
                shelf(title: "人気動画", endpoint: ["browseId": "VLPLpopular"],
                      items: [lockup(id: "v2", title: "動画2")]),
                shelf(title: "他のチャンネル", endpoint: [:],
                      items: [["gridChannelRenderer": [
                          "channelId": "UCother",
                          "title": ["simpleText": "他チャンネル"],
                          "subscriberCountText": ["simpleText": "チャンネル登録者数 675万人"]
                      ]]])
            ]]]]
        ]]]]]
        let content = ContentClient.parseChannelTabContent(from: json, tab: .home)
        // ショートの棚は見出しごと消え、前後の棚は残る。混ざった棚ではショートだけ除く
        #expect(content.shelves.map(\.title) == ["動画", "おすすめ", "人気動画", "他のチャンネル"])
        #expect(content.shelves[0].videos.first?.videoId == "v1")
        if case .tab(let tab) = content.shelves[0].destination { #expect(tab == .videos) } else { Issue.record("動画棚の行き先が動画タブでない") }
        #expect(content.shelves[1].videos.map(\.videoId) == ["v3"])
        if case .playlist(let id, _) = content.shelves[2].destination { #expect(id == "PLpopular") } else { Issue.record("棚の行き先が再生リストでない") }
        #expect(content.shelves[3].channels.first?.channelId == "UCother")
    }
}

// MARK: - ViewModel

@MainActor
struct ChannelPageViewModelTests {
    private func info(tabs: [ChannelTabInfo] = [
        ChannelTabInfo(tab: .home, params: nil),
        ChannelTabInfo(tab: .videos, params: "videos-params"),
        ChannelTabInfo(tab: .live, params: "live-params")
    ]) -> ChannelInfo {
        ChannelInfo(channelId: "UC123", name: "テスト", handle: "@test", subscriberCount: nil,
                    videoCount: nil, avatarURL: nil, bannerURL: nil,
                    aboutContinuation: "about-token", availableTabs: tabs)
    }

    @Test func availableTabsAndAdjacencyFollowResponse() async {
        let client = ContentClient.mock(
            fetchChannel: { _ in self.info() },
            fetchChannelTabContent: { _, _, _ in ChannelTabContent() }
        )
        let vm = ChannelViewModel(contentClient: client)
        await vm.load(channelId: "UC123")
        #expect(vm.availableTabs == [.home, .videos, .live])
        #expect(vm.adjacentTab(1) == .videos)
        vm.selectedTab = .live
        #expect(vm.adjacentTab(1) == nil)
        #expect(vm.adjacentTab(-1) == .videos)
    }

    @Test func homeFailureStillShowsHeader() async {
        let client = ContentClient.mock(
            fetchChannel: { _ in self.info() },
            fetchChannelTabContent: { _, _, _ in throw URLError(.notConnectedToInternet) }
        )
        let vm = ChannelViewModel(contentClient: client)
        await vm.load(channelId: "UC123")
        #expect(vm.channelInfo?.name == "テスト")
        #expect(vm.error == nil)
        #expect(vm.tabContents[.home]?.isEmpty == true)
    }

    @Test func sortReplacesAndPaginationStillWorks() async {
        let options = [
            ChannelSortOption(title: "新しい順", continuation: "sort-new", selected: true),
            ChannelSortOption(title: "人気の動画", continuation: "sort-popular", selected: false)
        ]
        let client = ContentClient.mock(
            fetchChannel: { _ in self.info() },
            fetchChannelTabContent: { _, tab, _ in
                tab == .videos
                    ? ChannelTabContent(videos: [VideoItem(videoId: "new1", title: "新しい")],
                                        sortOptions: options, continuation: "new-page2")
                    : ChannelTabContent()
            },
            fetchChannelContinuation: { token in
                if token == "sort-popular" {
                    return ChannelTabContent(
                        videos: [VideoItem(videoId: "pop1", title: "人気")],
                        sortOptions: options.map { ChannelSortOption(title: $0.title, continuation: $0.continuation, selected: $0.title == "人気の動画") },
                        continuation: "pop-page2"
                    )
                }
                return ChannelTabContent(videos: [VideoItem(videoId: "pop2", title: "人気2"),
                                                  VideoItem(videoId: "pop1", title: "重複")])
            }
        )
        let vm = ChannelViewModel(contentClient: client)
        await vm.load(channelId: "UC123")
        await vm.selectTab(.videos)
        await vm.sort(tab: .videos, option: options[1])
        #expect(vm.tabContents[.videos]?.videos.map(\.videoId) == ["pop1"])
        #expect(vm.tabContents[.videos]?.sortOptions.last?.selected == true)
        await vm.loadMore(tab: .videos)
        #expect(vm.tabContents[.videos]?.videos.map(\.videoId) == ["pop1", "pop2"])
        #expect(vm.hasMore(.videos) == false)
    }

    @Test func searchAndLoadMore() async {
        var tokens: [String] = []
        let client = ContentClient.mock(
            fetchChannel: { _ in self.info() },
            fetchChannelTabContent: { _, _, _ in ChannelTabContent() },
            fetchChannelContinuation: { token in
                tokens.append(token)
                switch token {
                case "search-page2":
                    return ChannelTabContent(videos: [VideoItem(videoId: "r1", title: "結果1")], continuation: "search-page3")
                case "search-page3":
                    // ショートだけのページ（何も増えない）
                    return ChannelTabContent(continuation: "search-page4")
                default:
                    return ChannelTabContent(videos: [VideoItem(videoId: "r2", title: "結果2")])
                }
            },
            fetchChannelSearch: { _, query in
                #expect(query == "ゲーム")
                // 先頭もショートだけのページ
                return ChannelTabContent(continuation: "search-page2")
            }
        )
        let vm = ChannelViewModel(contentClient: client)
        await vm.load(channelId: "UC123")
        await vm.search(query: " ゲーム ")
        #expect(vm.searchContent?.videos.map(\.videoId) == ["r1"])
        await vm.loadMoreSearch()
        #expect(vm.searchContent?.videos.map(\.videoId) == ["r1", "r2"])
        #expect(tokens == ["search-page2", "search-page3", "search-page4"])
    }

    @Test func loadMoreSkipsShortsOnlyPages() async {
        var tokens: [String] = []
        let client = ContentClient.mock(
            fetchChannel: { _ in self.info() },
            fetchChannelTabContent: { _, tab, _ in
                tab == .videos
                    ? ChannelTabContent(videos: [VideoItem(videoId: "v1", title: "動画1")], continuation: "page-short")
                    : ChannelTabContent()
            },
            fetchChannelContinuation: { token in
                tokens.append(token)
                return token == "page-short"
                    ? ChannelTabContent(continuation: "page-next")
                    : ChannelTabContent(videos: [VideoItem(videoId: "v2", title: "動画2")])
            }
        )
        let vm = ChannelViewModel(contentClient: client)
        await vm.load(channelId: "UC123")
        await vm.selectTab(.videos)
        await vm.loadMore(tab: .videos)
        #expect(vm.tabContents[.videos]?.videos.map(\.videoId) == ["v1", "v2"])
        #expect(tokens == ["page-short", "page-next"])
        #expect(!vm.hasMore(.videos))
    }

    @Test func aboutLoadsOnce() async {
        var calls = 0
        let client = ContentClient.mock(
            fetchChannel: { _ in self.info() },
            fetchChannelTabContent: { _, _, _ in ChannelTabContent() },
            fetchChannelAbout: { _ in
                calls += 1
                return ChannelAbout(description: "説明")
            }
        )
        let vm = ChannelViewModel(contentClient: client)
        await vm.load(channelId: "UC123")
        await vm.loadAbout()
        await vm.loadAbout()
        #expect(vm.about?.description == "説明")
        #expect(calls == 1)
    }
}

// MARK: - 差し戻し対応（F1・F2・F4・F6・F8・F11）

@MainActor
struct ChannelPageFixTests {
    private func info() -> ChannelInfo {
        ChannelInfo(channelId: "UC123", name: "テスト", handle: "@test", subscriberCount: nil,
                    videoCount: nil, avatarURL: nil, bannerURL: nil,
                    aboutContinuation: "about-token",
                    availableTabs: [ChannelTabInfo(tab: .home, params: nil),
                                    ChannelTabInfo(tab: .videos, params: nil)])
    }

    /// F1: 読み込み済みの同じチャンネルは読み直さず、選択タブも戻さない
    @Test func reloadSameChannelDoesNothing() async {
        var calls = 0
        let client = ContentClient.mock(
            fetchChannel: { _ in calls += 1; return self.info() },
            fetchChannelTabContent: { _, _, _ in ChannelTabContent() }
        )
        let vm = ChannelViewModel(contentClient: client)
        await vm.load(channelId: "UC123")
        await vm.selectTab(.videos)
        await vm.load(channelId: "UC123")
        #expect(calls == 1)
        #expect(vm.selectedTab == .videos)
        #expect(!vm.isLoading)
    }

    /// F2: @ で始まらない文字列や見えない文字付きをハンドルにしない
    @Test func handleNormalization() {
        #expect(ContentClient.normalizedHandle("@test") == "@test")
        #expect(ContentClient.normalizedHandle("  @test\u{200E} ") == "@test")
        #expect(ContentClient.normalizedHandle("\u{200E}@テスト") == "@テスト")
        #expect(ContentClient.normalizedHandle("テスト") == nil)
        #expect(ContentClient.normalizedHandle("@") == nil)
        #expect(ContentClient.normalizedHandle(nil) == nil)
        let noHandle = ChannelInfo(channelId: "UC123", name: nil, handle: "テスト",
                                   subscriberCount: nil, videoCount: nil, avatarURL: nil, bannerURL: nil)
        #expect(noHandle.shareURL.absoluteString == "https://www.youtube.com/channel/UC123")
        // metadata の先頭が @ でなければハンドルにせず、行位置でも登録者数・動画数を埋めない
        let json: [String: Any] = ["header": ["pageHeaderRenderer": ["content": ["pageHeaderViewModel": [
            "metadata": ["contentMetadataViewModel": ["metadataRows": [
                ["metadataParts": [["text": ["content": "チャンネル名"]]]],
                ["metadataParts": [["text": ["content": "何か"]], ["text": ["content": "別の何か"]]]]
            ]]]
        ]]]]]
        let parsed = ContentClient.parseChannelInfo(from: json, channelId: "UC123")
        #expect(parsed.handle == nil)
        #expect(parsed.subscriberCount == nil)
        #expect(parsed.videoCount == nil)
        #expect(parsed.shareURL.absoluteString == "https://www.youtube.com/channel/UC123")
    }

    /// F4: 続きの読み込み中に並び替えたら、古い続きは新しい一覧に混ざらない
    @Test func staleContinuationIsNotAppended() async {
        let gate = AsyncGate()
        let options = [
            ChannelSortOption(title: "新しい順", continuation: "sort-new", selected: true),
            ChannelSortOption(title: "人気の動画", continuation: "sort-popular", selected: false)
        ]
        let client = ContentClient.mock(
            fetchChannel: { _ in self.info() },
            fetchChannelTabContent: { _, tab, _ in
                tab == .videos
                    ? ChannelTabContent(videos: [VideoItem(videoId: "new1", title: "新しい")],
                                        sortOptions: options, continuation: "new-page2")
                    : ChannelTabContent()
            },
            fetchChannelContinuation: { token in
                if token == "new-page2" {
                    await gate.wait()
                    return ChannelTabContent(videos: [VideoItem(videoId: "stale", title: "古い続き")])
                }
                return ChannelTabContent(
                    videos: [VideoItem(videoId: "pop1", title: "人気")],
                    sortOptions: options.map { ChannelSortOption(title: $0.title, continuation: $0.continuation, selected: $0.title == "人気の動画") },
                    continuation: "pop-page2"
                )
            }
        )
        let vm = ChannelViewModel(contentClient: client)
        await vm.load(channelId: "UC123")
        await vm.selectTab(.videos)
        let loadMore = Task { await vm.loadMore(tab: .videos) }
        await gate.waitUntilEntered()
        await vm.sort(tab: .videos, option: options[1])
        await gate.open()
        await loadMore.value
        #expect(vm.tabContents[.videos]?.videos.map(\.videoId) == ["pop1"])
        #expect(vm.tabContents[.videos]?.continuation == "pop-page2")
    }

    /// F4: 続きの読み込み中に新しい検索をしたら、古い続きは混ざらない
    @Test func staleSearchContinuationIsNotAppended() async {
        let gate = AsyncGate()
        let client = ContentClient.mock(
            fetchChannel: { _ in self.info() },
            fetchChannelTabContent: { _, _, _ in ChannelTabContent() },
            fetchChannelContinuation: { _ in
                await gate.wait()
                return ChannelTabContent(videos: [VideoItem(videoId: "stale", title: "古い続き")])
            },
            fetchChannelSearch: { _, query in
                ChannelTabContent(videos: [VideoItem(videoId: query, title: query)], continuation: "page-\(query)")
            }
        )
        let vm = ChannelViewModel(contentClient: client)
        await vm.load(channelId: "UC123")
        await vm.search(query: "a")
        let loadMore = Task { await vm.loadMoreSearch() }
        await gate.waitUntilEntered()
        await vm.search(query: "b")
        await gate.open()
        await loadMore.value
        #expect(vm.searchContent?.videos.map(\.videoId) == ["b"])
    }

    /// F6: 行き先の無い棚・実在しないタブ行きの判定
    @Test func shelfExpandAndDestinationAvailability() {
        let videos = (0..<5).map { VideoItem(videoId: "v\($0)", title: "動画\($0)") }
        let noDestination = ChannelShelf(id: "s1", title: "おすすめ", videos: videos)
        #expect(noDestination.hasMoreThanPreview)
        #expect(!noDestination.isDestinationAvailable(in: [.home, .videos]))
        let tabDestination = ChannelShelf(id: "s2", title: "ライブ", videos: videos, destination: .tab(.live))
        #expect(!tabDestination.isDestinationAvailable(in: [.home, .videos]))
        #expect(tabDestination.isDestinationAvailable(in: [.home, .live]))
        let playlistDestination = ChannelShelf(id: "s3", title: "再生リスト", videos: videos,
                                               destination: .playlist(id: "PL1", title: "再生リスト"))
        #expect(playlistDestination.isDestinationAvailable(in: [.home]))
        #expect(!ChannelShelf(id: "s4", title: "少し", videos: Array(videos.prefix(4))).hasMoreThanPreview)
    }

    /// F8: 共通の lockup 解析には視聴回数を付けず、チャンネルページの解析だけで付ける
    @Test func viewCountOnlyOnChannelPage() {
        let lockup: [String: Any] = [
            "contentId": "v1",
            "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
            "metadata": ["lockupMetadataViewModel": [
                "title": ["content": "動画1"],
                "metadata": ["contentMetadataViewModel": ["metadataRows": [
                    ["metadataParts": [["text": ["content": "26万回視聴"]], ["text": ["content": "4 時間前"]]]]
                ]]]
            ]]
        ]
        #expect(ContentClient.parseLockupViewModel(lockup)?.viewCountText == nil)
        let json: [String: Any] = ["contents": [["richItemRenderer": ["content": ["lockupViewModel": lockup]]]]]
        let content = ContentClient.parseChannelTabContent(from: json, tab: .videos)
        #expect(content.videos.first?.viewCountText == "26万回視聴")
        #expect(content.videos.first?.timePostedText == "4 時間前")
    }

    /// F11: 概要の読み直しで前のエラーが消える
    @Test func aboutErrorClearedOnRetry() async {
        var calls = 0
        let client = ContentClient.mock(
            fetchChannel: { _ in self.info() },
            fetchChannelTabContent: { _, _, _ in ChannelTabContent() },
            fetchChannelAbout: { _ in
                calls += 1
                if calls == 1 { throw URLError(.notConnectedToInternet) }
                return ChannelAbout(description: "説明")
            }
        )
        let vm = ChannelViewModel(contentClient: client)
        await vm.load(channelId: "UC123")
        await vm.loadAbout()
        #expect(vm.aboutError != nil)
        await vm.loadAbout()
        #expect(vm.aboutError == nil)
        #expect(vm.about?.description == "説明")
    }

    /// ホームの continuation を捨てず、続きの棚を足す
    @Test func homeContinuationAppendsShelves() async {
        let client = ContentClient.mock(
            fetchChannel: { _ in self.info() },
            fetchChannelTabContent: { _, _, _ in
                ChannelTabContent(shelves: [ChannelShelf(id: "s1", title: "棚1",
                                                         videos: [VideoItem(videoId: "v1", title: "動画1")])],
                                  continuation: "home-page2")
            },
            fetchChannelContinuation: { _ in
                ChannelTabContent(shelves: [ChannelShelf(id: "s2", title: "棚2",
                                                         videos: [VideoItem(videoId: "v2", title: "動画2")])])
            }
        )
        let vm = ChannelViewModel(contentClient: client)
        await vm.load(channelId: "UC123")
        #expect(vm.hasMore(.home))
        await vm.loadMore(tab: .home)
        #expect(vm.tabContents[.home]?.shelves.map(\.id) == ["s1", "s2"])
        #expect(!vm.hasMore(.home))
    }

    /// 投稿の複数画像を全部取る
    @Test func postMultiImage() {
        func image(_ url: String) -> [String: Any] {
            ["backstageImageRenderer": ["image": ["thumbnails": [["url": url]]]]]
        }
        let json: [String: Any] = ["contents": [[
            "backstagePostRenderer": [
                "postId": "p1",
                "contentText": ["runs": [["text": "本文"]]],
                "backstageAttachment": ["postMultiImageRenderer": ["images": [
                    image("https://example.com/1.jpg"), image("https://example.com/2.jpg")
                ]]]
            ]
        ]]]
        let content = ContentClient.parseChannelTabContent(from: json, tab: .posts)
        #expect(content.posts.first?.imageURLs.count == 2)
        #expect(content.posts.first?.imageURL?.absoluteString == "https://example.com/1.jpg")
    }
}

/// 続きの読み込みを途中で止めておくための門
actor AsyncGate {
    private var entered = false
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        entered = true
        enteredWaiters.forEach { $0.resume() }
        enteredWaiters = []
        if opened { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { enteredWaiters.append($0) }
    }

    func open() {
        opened = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

// MARK: - 差し戻し対応（G4・G5）

@MainActor
struct ChannelPageFix2Tests {
    /// G4: load に失敗したあと開き直して成功したらエラーが消える
    @Test func loadErrorClearedOnRetry() async {
        var calls = 0
        let client = ContentClient.mock(
            fetchChannel: { _ in
                calls += 1
                if calls == 1 { throw URLError(.notConnectedToInternet) }
                return ChannelInfo(channelId: "UC123", name: "テスト", handle: "@test",
                                   subscriberCount: nil, videoCount: nil, avatarURL: nil, bannerURL: nil,
                                   availableTabs: [ChannelTabInfo(tab: .home, params: nil)])
            },
            fetchChannelTabContent: { _, _, _ in ChannelTabContent() }
        )
        let vm = ChannelViewModel(contentClient: client)
        await vm.load(channelId: "UC123")
        #expect(vm.error != nil)
        await vm.load(channelId: "UC123")
        #expect(vm.error == nil)
        #expect(vm.channelInfo?.name == "テスト")
    }

    /// G5: 続きの棚の ID が重なっても別の棚は残り、同じ中身だけ除く
    @Test func mergedShelvesKeepsDifferentShelfWithSameId() {
        let current = [ChannelShelf(id: "shelf-0-動画", title: "動画",
                                    videos: [VideoItem(videoId: "v1", title: "動画1")])]
        let page = [
            ChannelShelf(id: "shelf-0-動画", title: "動画",
                         videos: [VideoItem(videoId: "v1", title: "動画1")]),
            ChannelShelf(id: "shelf-0-おすすめ", title: "おすすめ",
                         videos: [VideoItem(videoId: "v2", title: "動画2")]),
            ChannelShelf(id: "shelf-0-動画", title: "別の動画",
                         videos: [VideoItem(videoId: "v3", title: "動画3")])
        ]
        let merged = ChannelViewModel.mergedShelves(current, page)
        #expect(merged.map(\.title) == ["動画", "おすすめ", "別の動画"])
        #expect(Set(merged.map(\.id)).count == merged.count)
    }
}
