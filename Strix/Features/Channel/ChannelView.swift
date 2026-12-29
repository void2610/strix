//
//  ChannelView.swift
//  Strix
//
//  Created by Shuya Izumi on 2026/04/11.
//

import SwiftUI
import NukeUI
import YouTubeKit

// MARK: - ViewModel

@MainActor
@Observable
final class ChannelViewModel {
    var channelInfo: ChannelInfo?
    var selectedTab: ChannelTab = .home
    var tabContents: [ChannelTab: ChannelTabContent] = [:]
    var isLoading = true
    var loadingTabs: Set<ChannelTab> = []
    var loadingMoreTabs: Set<ChannelTab> = []
    var sortingTabs: Set<ChannelTab> = []
    var isTogglingSubscription = false
    var error: String?

    var about: ChannelAbout?
    var isLoadingAbout = false
    var aboutError: String?

    var searchContent: ChannelTabContent?
    var isSearching = false
    var isLoadingMoreSearch = false
    var searchError: String?
    var lastSearchQuery = ""
    /// 検索ページの入力。戻って開き直しても残す
    var searchQueryText = ""
    /// 読み込み済みのチャンネル。詳細から戻るたびに読み直さない
    private var loadedChannelId: String?

    /// ショートだけのページが続くことがあるため、1 回の追加読み込みで試すページ数の上限
    static let maxEmptyPagesPerLoad = 5

    private let contentClient: ContentClient

    init(contentClient: ContentClient = .live) {
        self.contentClient = contentClient
    }

    var availableTabs: [ChannelTab] {
        channelInfo?.tabs ?? [.home, .videos, .live, .playlists]
    }

    var tabVideos: [ChannelTab: [VideoItem]] {
        tabContents.mapValues(\.videos)
    }

    var playlists: [ChannelPlaylistItem] {
        tabContents[.playlists]?.playlists ?? []
    }

    /// 現在のタブの動画リスト
    var currentVideos: [VideoItem] {
        tabContents[selectedTab]?.videos ?? []
    }

    /// 現在のタブに次ページがあるか
    var hasMore: Bool {
        tabContents[selectedTab]?.continuation != nil
    }

    func hasMore(_ tab: ChannelTab) -> Bool {
        tabContents[tab]?.continuation != nil
    }

    /// チャンネルヘッダー + 初期タブ（ホーム）を読み込む。同じ応答から両方作る。
    /// 読み込み済みの同じチャンネルなら何もしない（詳細から戻ってもタブと位置を保つ）。
    func load(channelId: String) async {
        guard loadedChannelId != channelId else { return }
        // 前回の失敗が残らないように、読み直す前に消す
        error = nil
        isLoading = true
        defer { isLoading = false }
        do {
            let (info, home) = try await contentClient.fetchChannelInitial(channelId)
            channelInfo = info
            loadedChannelId = channelId
            selectedTab = info.tabs.contains(.home) ? .home : (info.tabs.first ?? .home)
            if info.tabs.contains(.home) {
                tabContents[.home] = home
            }
        } catch {
            self.error = error.localizedDescription
            return
        }
        await loadTab(selectedTab)
    }

    /// タブ切り替え時にコンテンツを取得
    func selectTab(_ tab: ChannelTab) async {
        selectedTab = tab
        await loadTab(tab)
    }

    /// タブの中身を、まだ持っていなければ取得する（選択は変えない）
    func loadTab(_ tab: ChannelTab) async {
        // 既にデータがあればスキップ
        guard let info = channelInfo, tabContents[tab] == nil, !loadingTabs.contains(tab) else { return }
        loadingTabs.insert(tab)
        defer { loadingTabs.remove(tab) }
        do {
            tabContents[tab] = try await contentClient.fetchChannelTabContent(
                info.channelId, tab, info.params(for: tab)
            )
        } catch {
            strixLog("チャンネルタブ取得エラー: \(error.localizedDescription)")
            tabContents[tab] = ChannelTabContent()
        }
    }

    /// 隣のタブ（offset が正なら右隣）。端の先には無い
    func adjacentTab(_ offset: Int) -> ChannelTab? {
        let tabs = availableTabs
        guard let index = tabs.firstIndex(of: selectedTab), tabs.indices.contains(index + offset) else { return nil }
        return tabs[index + offset]
    }

    /// 現在のタブの次ページを読み込む
    func loadMore() async {
        await loadMore(tab: selectedTab)
    }

    func loadMore(tab: ChannelTab) async {
        guard var token = tabContents[tab]?.continuation,
              !loadingMoreTabs.contains(tab) else { return }
        loadingMoreTabs.insert(tab)
        defer { loadingMoreTabs.remove(tab) }
        for _ in 0..<Self.maxEmptyPagesPerLoad {
            do {
                let page = try await contentClient.fetchChannelContinuation(token)
                // 待っている間に並び替え等で一覧が入れ替わっていたら、古い続きは足さない
                guard var content = tabContents[tab], content.continuation == token else { return }
                let countBefore = Self.itemCount(content)
                content.videos = Self.merged(content.videos, page.videos)
                content.playlists = Self.mergedPlaylists(content.playlists, page.playlists)
                content.posts = Self.mergedPosts(content.posts, page.posts)
                content.shelves = Self.mergedShelves(content.shelves, page.shelves)
                if !page.sortOptions.isEmpty { content.sortOptions = page.sortOptions }
                content.continuation = page.continuation
                tabContents[tab] = content
                // ショートだけのページでは何も増えないので、続きがあれば次も試す
                guard Self.itemCount(content) == countBefore, let next = page.continuation else { return }
                token = next
            } catch {
                strixLog("チャンネル次ページ取得エラー: \(error.localizedDescription)")
                if tabContents[tab]?.continuation == token {
                    tabContents[tab]?.continuation = nil
                }
                return
            }
        }
    }

    private static func itemCount(_ content: ChannelTabContent) -> Int {
        content.videos.count + content.playlists.count + content.posts.count + content.shelves.count
    }

    /// 並び替えチップを適用する。失敗したら今の一覧を残す。
    func sort(tab: ChannelTab, option: ChannelSortOption) async {
        guard !sortingTabs.contains(tab), !option.selected else { return }
        sortingTabs.insert(tab)
        defer { sortingTabs.remove(tab) }
        do {
            var content = try await contentClient.fetchChannelContinuation(option.continuation)
            if content.sortOptions.isEmpty, let old = tabContents[tab] {
                content.sortOptions = old.sortOptions.map {
                    ChannelSortOption(title: $0.title, continuation: $0.continuation, selected: $0.title == option.title)
                }
            }
            tabContents[tab] = content
        } catch {
            strixLog("チャンネル並び替えエラー: \(error.localizedDescription)")
        }
    }

    func loadAbout() async {
        guard about == nil, !isLoadingAbout, let continuation = channelInfo?.aboutContinuation else { return }
        // 前回の失敗が残らないように、読み直す前に消す
        aboutError = nil
        isLoadingAbout = true
        defer { isLoadingAbout = false }
        do {
            about = try await contentClient.fetchChannelAbout(continuation)
        } catch {
            aboutError = error.localizedDescription
        }
    }

    func search(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let channelId = channelInfo?.channelId, !trimmed.isEmpty, !isSearching else { return }
        isSearching = true
        searchError = nil
        lastSearchQuery = trimmed
        defer { isSearching = false }
        do {
            var content = try await contentClient.fetchChannelSearch(channelId, trimmed)
            // 先頭がショートだけのページでも、空のまま終わらず続きを試す
            for _ in 1..<Self.maxEmptyPagesPerLoad {
                guard content.videos.isEmpty, let token = content.continuation else { break }
                do {
                    let page = try await contentClient.fetchChannelContinuation(token)
                    content.videos = Self.merged(content.videos, page.videos)
                    content.continuation = page.continuation
                } catch {
                    strixLog("チャンネル検索次ページ取得エラー: \(error.localizedDescription)")
                    content.continuation = nil
                    break
                }
            }
            searchContent = content
        } catch {
            searchError = error.localizedDescription
            searchContent = ChannelTabContent()
        }
    }

    func loadMoreSearch() async {
        guard var token = searchContent?.continuation, !isLoadingMoreSearch else { return }
        isLoadingMoreSearch = true
        defer { isLoadingMoreSearch = false }
        for _ in 0..<Self.maxEmptyPagesPerLoad {
            do {
                let page = try await contentClient.fetchChannelContinuation(token)
                // 待っている間に新しい検索が始まっていたら、古い続きは足さない
                guard var content = searchContent, content.continuation == token else { return }
                let countBefore = content.videos.count
                content.videos = Self.merged(content.videos, page.videos)
                content.continuation = page.continuation
                searchContent = content
                // ショートだけのページでは何も増えないので、続きがあれば次も試す
                guard content.videos.count == countBefore, let next = page.continuation else { return }
                token = next
            } catch {
                strixLog("チャンネル検索次ページ取得エラー: \(error.localizedDescription)")
                if searchContent?.continuation == token {
                    searchContent?.continuation = nil
                }
                return
            }
        }
    }

    /// チャンネル登録 ↔ 解除を切り替える（楽観的更新、失敗時はロールバック）
    func toggleSubscription() async {
        guard let info = channelInfo, !isTogglingSubscription else { return }
        isTogglingSubscription = true
        defer { isTogglingSubscription = false }
        let newState = !info.subscribed
        channelInfo?.subscribed = newState
        do {
            if newState {
                try await contentClient.subscribe(info.channelId)
            } else {
                try await contentClient.unsubscribe(info.channelId)
            }
        } catch {
            strixLog("チャンネル登録切替エラー: \(error.localizedDescription)")
            channelInfo?.subscribed = !newState
        }
    }

    private static func merged(_ current: [VideoItem], _ page: [VideoItem]) -> [VideoItem] {
        var seen = Set(current.map(\.videoId))
        return current + page.filter { seen.insert($0.videoId).inserted }
    }

    private static func mergedPlaylists(_ current: [ChannelPlaylistItem], _ page: [ChannelPlaylistItem]) -> [ChannelPlaylistItem] {
        var seen = Set(current.map(\.playlistId))
        return current + page.filter { seen.insert($0.playlistId).inserted }
    }

    /// 続きの棚を足す。棚の ID はページごとに 0 から数え直すため重なりうるので、
    /// 同じ中身の棚だけを除き、ID が重なる別の棚は ID を付け替えて残す。
    static func mergedShelves(_ current: [ChannelShelf], _ page: [ChannelShelf]) -> [ChannelShelf] {
        func signature(_ shelf: ChannelShelf) -> String {
            ([shelf.title] + shelf.videos.map(\.videoId)
                + shelf.playlists.map(\.playlistId) + shelf.posts.map(\.id)
                + shelf.channels.map(\.channelId)).joined(separator: "|")
        }
        var signatures = Set(current.map(signature))
        var ids = Set(current.map(\.id))
        var result = current
        for var shelf in page where signatures.insert(signature(shelf)).inserted {
            if ids.contains(shelf.id) {
                var suffix = 2
                while ids.contains("\(shelf.id)-\(suffix)") { suffix += 1 }
                shelf.id = "\(shelf.id)-\(suffix)"
            }
            ids.insert(shelf.id)
            result.append(shelf)
        }
        return result
    }

    private static func mergedPosts(_ current: [ChannelPostItem], _ page: [ChannelPostItem]) -> [ChannelPostItem] {
        var seen = Set(current.map(\.id))
        return current + page.filter { seen.insert($0.id).inserted }
    }
}

// MARK: - ナビゲーション用の型

struct ChannelDestination: Hashable {
    let channelId: String
}

// MARK: - View

struct ChannelView: View {
    let channelId: String

    @State private var vm = ChannelViewModel()
    /// タブの中身を指に合わせて横にずらす量
    @State private var pageOffset: CGFloat = 0
    @State private var pageWidth: CGFloat = 0
    /// 選択中のタブの中身の高さ（隣のタブはこの高さで切り、スクロール量を変えない）
    @State private var currentPageHeight: CGFloat = 0
    /// タブ列の中での各タブの位置（下線の位置合わせに使う）
    @State private var tabFrames: [ChannelTab: CGRect] = [:]
    /// 離れたタブをタップしたとき、送る間だけ隣に並べるタブ
    @State private var slideTarget: (tab: ChannelTab, direction: Int)?
    @State private var pageTicker = FrameTicker()
    @State private var showsAbout = false
    @Environment(PlayerCoordinator.self) private var playerCoordinator
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if vm.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = vm.error {
                ContentUnavailableView(
                    "読み込みエラー",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            } else if let info = vm.channelInfo {
                channelContent(info: info)
            }
        }
        // 公式アプリと同じく、ヘッダーが流れたあともどのチャンネルかをナビゲーションバーで示す
        .navigationTitle(vm.channelInfo?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color(.systemBackground), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        // 背景を systemBackground に固定しているため、文字色も下の中身でなく表示モードに合わせる
        .toolbarColorScheme(colorScheme, for: .navigationBar)
        .toolbar {
            if let info = vm.channelInfo {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // シートだと動画を押したときプレイヤーが裏に出るため、検索ページへ進む
                    NavigationLink {
                        ChannelSearchView(vm: vm)
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("チャンネル内検索")
                    .accessibilityIdentifier("channel.search")

                    Menu {
                        ShareLink(item: info.shareURL) {
                            Label("共有", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            UIPasteboard.general.url = info.shareURL
                        } label: {
                            Label("リンクをコピー", systemImage: "doc.on.doc")
                        }
                        if info.aboutContinuation != nil || info.descriptionPreview != nil {
                            Button {
                                showsAbout = true
                            } label: {
                                Label("概要", systemImage: "info.circle")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("その他の操作")
                    .accessibilityIdentifier("channel.menu")
                }
            }
        }
        .sheet(isPresented: $showsAbout) {
            if let info = vm.channelInfo {
                ChannelAboutSheet(info: info, vm: vm)
            }
        }
        .task { await vm.load(channelId: channelId) }
    }

    // MARK: - チャンネルコンテンツ

    private func channelContent(info: ChannelInfo) -> some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                // バナー
                bannerSection(info: info)
                // チャンネルヘッダー
                ChannelHeaderView(info: info, isToggling: vm.isTogglingSubscription) {
                    Task { await vm.toggleSubscription() }
                } onAbout: {
                    showsAbout = true
                }
                Section {
                    // タブコンテンツ（左右の隣のタブも並べ、引いたときに続けて見せる）
                    pagedTabContent
                } header: {
                    // タブ列はスクロールしても上端に残す
                    tabPicker
                }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { pageWidth = $0 }
        .gesture(
            DirectionalPanGesture(
                direction: .horizontal,
                leadingEdgeInset: 24,
                onChange: { translation, _ in
                    pageTicker.finish()
                    if let next = vm.adjacentTab(translation < 0 ? 1 : -1) {
                        Task { await vm.loadTab(next) }
                    }
                    var t = Transaction()
                    t.disablesAnimations = true
                    // 隣のタブが無い向きには重く動かして、端であることを伝える
                    let hasNext = vm.adjacentTab(translation < 0 ? 1 : -1) != nil
                    withTransaction(t) { pageOffset = hasNext ? translation : translation / 3 }
                },
                onEnd: { translation, velocity in
                    let offset = translation < 0 ? 1 : -1
                    let flicked = abs(velocity) > 500 && (velocity < 0) == (translation < 0)
                    guard abs(translation) > pageWidth * 0.25 || flicked, let next = vm.adjacentTab(offset) else {
                        withAnimation(.spring(duration: 0.3)) { pageOffset = 0 }
                        return
                    }
                    switchPage(to: next, direction: CGFloat(offset))
                }
            )
        )
    }

    /// 並べてある隣のタブまで送り、送り終えたら選択を移して位置を戻す（見た目は変わらない）
    private func switchPage(to tab: ChannelTab, direction: CGFloat) {
        let start = pageOffset
        let end = -direction * pageWidth
        pageTicker.start(duration: 0.25) { progress in
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { pageOffset = start + (end - start) * progress }
        } completion: {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                vm.selectedTab = tab
                slideTarget = nil
                pageOffset = 0
            }
            Task { await vm.loadTab(tab) }
        }
    }

    private var pagedTabContent: some View {
        // 3 枚の真ん中を画面に合わせる
        let tabs = [neighborTab(-1), vm.selectedTab, neighborTab(1)]
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.offset) { index, tab in
                if let tab {
                    let isCurrent = index == 1
                    LazyVStack(spacing: 0) { tabContent(tab, isCurrent: isCurrent) }
                        .id(tab)
                        .frame(width: pageWidth)
                        .frame(height: isCurrent ? nil : currentPageHeight, alignment: .top)
                        .clipped()
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                            if isCurrent { currentPageHeight = height }
                        }
                } else {
                    Color.clear.frame(width: pageWidth, height: 1)
                }
            }
        }
        .frame(width: pageWidth)
        .offset(x: pageOffset)
    }

    // MARK: - タブ切り替え

    private var tabPicker: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(vm.availableTabs, id: \.self) { tab in
                        Button {
                            tapTab(tab)
                        } label: {
                            Text(tab.rawValue)
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundStyle(tab == highlightedTab ? Color.primary : Color.secondary)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("channel.tab.\(tab.rawValue)")
                        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(tabBarSpace)) }) { tabFrames[tab] = $0 }
                        .id(tab)
                    }
                }
                .padding(.horizontal, 2)
                .coordinateSpace(.named(tabBarSpace))
                .overlay(alignment: .bottomLeading) { tabIndicator }
            }
            // スワイプで画面外のタブへ移ったときも選択中のタブを見せる
            .onChange(of: vm.selectedTab) { _, tab in
                withAnimation { proxy.scrollTo(tab, anchor: .center) }
            }
        }
        // 下線を区切り線の上に重ねる
        .background(alignment: .bottom) { Divider() }
        // 上端に残したタブ列の上へ中身が透けないようにする
        .background(Color(.systemBackground))
    }

    private let tabBarSpace = "channelTabBar"

    /// 払ったときと同じく横に送る。離れたタブは送る間だけ隣に並べる
    private func tapTab(_ tab: ChannelTab) {
        // 送っている途中なら、その送りを終えてから次へ送る
        pageTicker.finish()
        guard tab != vm.selectedTab else { return }
        Task { await vm.loadTab(tab) }
        let tabs = vm.availableTabs
        guard let from = tabs.firstIndex(of: vm.selectedTab), let to = tabs.firstIndex(of: tab) else { return }
        let direction = to > from ? 1 : -1
        guard tab != vm.adjacentTab(direction) else {
            switchPage(to: tab, direction: CGFloat(direction))
            return
        }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { slideTarget = (tab, direction) }
        switchPage(to: tab, direction: CGFloat(direction))
    }

    /// 中身の隣に並べるタブ。離れたタブへ送る間はそのタブを隣に置く
    private func neighborTab(_ direction: Int) -> ChannelTab? {
        if let slideTarget, slideTarget.direction == direction { return slideTarget.tab }
        return vm.adjacentTab(direction)
    }

    /// 引いている量の割合（左へ引くと正）
    private var pageProgress: CGFloat {
        guard pageWidth > 0 else { return 0 }
        return -pageOffset / pageWidth
    }

    /// 下線が半分以上かかっているタブを、文字の強調にも使う
    private var highlightedTab: ChannelTab {
        guard abs(pageProgress) >= 0.5, let next = neighborTab(pageProgress > 0 ? 1 : -1) else { return vm.selectedTab }
        return next
    }

    /// 選択中のタブの下線。引いている間は隣のタブへ指に合わせて移る
    @ViewBuilder
    private var tabIndicator: some View {
        if let from = tabFrames[vm.selectedTab] {
            let to = neighborTab(pageProgress > 0 ? 1 : -1).flatMap { tabFrames[$0] } ?? from
            let t = min(abs(pageProgress), 1)
            let x = from.minX + (to.minX - from.minX) * t
            let width = from.width + (to.width - from.width) * t
            // 公式アプリと同じく、角のない線をタブの幅いっぱいに引く
            Rectangle()
                .fill(Color.primary)
                .frame(width: max(0, width), height: 2)
                .offset(x: x)
        }
    }

    // MARK: - タブコンテンツ

    @ViewBuilder
    private func tabContent(_ tab: ChannelTab, isCurrent: Bool) -> some View {
        let content = vm.tabContents[tab]
        if vm.loadingTabs.contains(tab) || content == nil {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        } else if let content {
            if tab.supportsSort, content.sortOptions.count > 1 {
                sortChips(tab: tab, options: content.sortOptions)
            }
            if vm.sortingTabs.contains(tab) {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            switch tab {
            case .home:
                homeContent(content)
            case .playlists, .podcasts, .shows, .releases:
                collectionsContent(content.playlists, tab: tab)
            case .posts:
                postsContent(content.posts)
            case .videos, .live:
                videosContent(content.videos, tab: tab)
            }
            // ページネーション
            if isCurrent, vm.hasMore(tab) || vm.loadingMoreTabs.contains(tab) {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .onAppear { Task { await vm.loadMore(tab: tab) } }
            }
        }
    }

    private func sortChips(tab: ChannelTab, options: [ChannelSortOption]) -> some View {
        // 横スクロールにするとタブの横スワイプと取り合うため、横に並べるだけにする
        HStack(spacing: 8) {
            ForEach(options) { option in
                Button {
                    Task { await vm.sort(tab: tab, option: option) }
                } label: {
                    Text(option.title)
                        .font(.subheadline)
                        .fontWeight(option.selected ? .semibold : .regular)
                        .foregroundStyle(option.selected ? Color(.systemBackground) : Color.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(option.selected ? Color.primary : Color(.secondarySystemBackground), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("channel.sort.\(tab.rawValue).\(option.title)")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func homeContent(_ content: ChannelTabContent) -> some View {
        if content.shelves.isEmpty {
            if content.videos.isEmpty {
                emptyContent(tab: .home)
            } else {
                videosContent(content.videos, tab: .home)
            }
        } else {
            ForEach(content.shelves) { shelf in
                ChannelShelfView(shelf: shelf, availableTabs: vm.availableTabs) { tab in
                    tapTab(tab)
                }
            }
        }
    }

    @ViewBuilder
    private func videosContent(_ videos: [VideoItem], tab: ChannelTab) -> some View {
        if videos.isEmpty {
            emptyContent(tab: tab)
        } else {
            ForEach(videos) { video in
                videoRow(video)
                Divider()
            }
        }
    }

    @ViewBuilder
    func videoRow(_ video: VideoItem) -> some View {
        if let playlistId = video.playlistId {
            NavigationLink {
                PlaylistDetailView(playlist: YTPlaylist(playlistId: playlistId, title: video.title))
            } label: {
                VideoCardView(video: video, showChannelLink: false)
            }
            .buttonStyle(.plain)
            .contextMenu {
                if let url = URL(string: "https://www.youtube.com/playlist?list=\(playlistId)") {
                    Button {
                        UIPasteboard.general.url = url
                    } label: {
                        Label("リンクをコピー", systemImage: "doc.on.doc")
                    }
                    ShareLink(item: url) {
                        Label("共有", systemImage: "square.and.arrow.up")
                    }
                }
            }
        } else {
            VideoCardView(video: video, showChannelLink: false)
                .videoRowInteraction(video: video) {
                    playerCoordinator.play(video)
                }
        }
    }

    @ViewBuilder
    private func collectionsContent(_ playlists: [ChannelPlaylistItem], tab: ChannelTab) -> some View {
        if playlists.isEmpty {
            emptyContent(tab: tab)
        } else {
            ForEach(playlists) { playlist in
                NavigationLink {
                    PlaylistDetailView(playlist: YTPlaylist(playlistId: playlist.playlistId, title: playlist.title))
                } label: {
                    ChannelPlaylistRow(playlist: playlist)
                }
                .buttonStyle(.plain)
                Divider()
            }
        }
    }

    @ViewBuilder
    private func postsContent(_ posts: [ChannelPostItem]) -> some View {
        if posts.isEmpty {
            emptyContent(tab: .posts)
        } else {
            ForEach(posts) { post in
                ChannelPostView(post: post)
                Divider()
            }
        }
    }

    private func emptyContent(tab: ChannelTab) -> some View {
        ContentUnavailableView(
            "\(tab.rawValue)がありません",
            systemImage: "play.slash"
        )
        .padding(.top, 40)
    }

    // MARK: - バナー

    @ViewBuilder
    private func bannerSection(info: ChannelInfo) -> some View {
        if let bannerURL = info.bannerURL {
            ChannelAspectImage(url: bannerURL, aspectRatio: 6.2, cornerRadius: 0)
        }
    }
}
