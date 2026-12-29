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
        #expect(info(handle: "HikakinTV").shareURL.absoluteString == "https://www.youtube.com/@HikakinTV")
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
        #expect(info.tabs == [.home, .videos, .shorts])
        #expect(info.params(for: .shorts) == "EgZzaG9ydHPyBgUKA5oBAA%3D%3D")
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

    @Test func shortsAndPodcastAndShowAndPost() {
        let shorts: [String: Any] = ["contents": [[
            "shortsLockupViewModel": [
                "onTap": ["innertubeCommand": ["reelWatchEndpoint": ["videoId": "s1"]]],
                "overlayMetadata": [
                    "primaryText": ["content": "ショート1"],
                    "secondRow": ["metadataParts": [["text": ["content": "46万回視聴"]]]]
                ],
                "thumbnailViewModel": ["thumbnailViewModel": ["image": ["sources": [["url": "https://i.ytimg.com/vi/s1/sar.jpg"]]]]]
            ]
        ]]]
        let parsedShorts = ContentClient.parseChannelTabContent(from: shorts, tab: .shorts)
        #expect(parsedShorts.shorts.first?.videoId == "s1")
        #expect(parsedShorts.shorts.first?.viewCountText == "46万回視聴")
        #expect(parsedShorts.videos.isEmpty)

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
        #expect(content.shelves.map(\.title) == ["動画", "ショート", "人気動画", "他のチャンネル"])
        #expect(content.shelves[0].videos.first?.videoId == "v1")
        if case .tab(let tab) = content.shelves[0].destination { #expect(tab == .videos) } else { Issue.record("動画棚の行き先が動画タブでない") }
        #expect(content.shelves[1].shorts.first?.videoId == "s1")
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
        ChannelTabInfo(tab: .shorts, params: "shorts-params")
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
        #expect(vm.availableTabs == [.home, .videos, .shorts])
        #expect(vm.adjacentTab(1) == .videos)
        vm.selectedTab = .shorts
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
        let client = ContentClient.mock(
            fetchChannel: { _ in self.info() },
            fetchChannelTabContent: { _, _, _ in ChannelTabContent() },
            fetchChannelContinuation: { _ in
                ChannelTabContent(videos: [VideoItem(videoId: "r2", title: "結果2")])
            },
            fetchChannelSearch: { _, query in
                #expect(query == "ゲーム")
                return ChannelTabContent(videos: [VideoItem(videoId: "r1", title: "結果1")], continuation: "search-page2")
            }
        )
        let vm = ChannelViewModel(contentClient: client)
        await vm.load(channelId: "UC123")
        await vm.search(query: " ゲーム ")
        #expect(vm.searchContent?.videos.map(\.videoId) == ["r1"])
        await vm.loadMoreSearch()
        #expect(vm.searchContent?.videos.map(\.videoId) == ["r1", "r2"])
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
