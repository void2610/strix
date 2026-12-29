//
//  ChannelSubviews.swift
//  Strix
//

import SwiftUI
import NukeUI
import YouTubeKit

/// 枠の大きさを先に決めてから画像を重ねる。
/// scaledToFill の画像そのものを配置に使うと、画像の大きさで枠が広がり、列がずれて端が切れる。
struct ChannelAspectImage: View {
    let url: URL?
    let aspectRatio: CGFloat
    var cornerRadius: CGFloat = 8

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                if let url {
                    LazyImage(url: url) { state in
                        if let image = state.image {
                            image.resizable().scaledToFill()
                        } else {
                            Color.clear
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

// MARK: - ヘッダー

struct ChannelHeaderView: View {
    let info: ChannelInfo
    let isToggling: Bool
    let onToggleSubscription: () -> Void
    let onAbout: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 14) {
                avatar
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(info.name ?? "チャンネル")
                            .font(.title3.bold())
                            .lineLimit(2)
                        if info.isVerified {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("確認済み")
                        }
                    }
                    if let handle = info.handle {
                        Text(handle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    let meta = [info.subscriberCount, info.videoCount].compactMap { $0 }
                    if !meta.isEmpty {
                        Text(meta.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }

            if let preview = info.descriptionPreview {
                Button(action: onAbout) {
                    // 説明と「さらに表示」を分け、長い説明でも「さらに表示」が見えるようにする
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preview)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        Text("…さらに表示")
                            .font(.subheadline.bold())
                            .foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("channel.descriptionPreview")
            }

            Button(action: onToggleSubscription) {
                Text(info.subscribed ? "登録済み" : "チャンネル登録")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(info.subscribed ? Color.primary : Color(.systemBackground))
                    .background(info.subscribed ? Color(.secondarySystemBackground) : Color.primary, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isToggling)
            .accessibilityIdentifier("channel.subscribe")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var avatar: some View {
        if let avatarURL = info.avatarURL {
            LazyImage(url: avatarURL) { state in
                if let image = state.image {
                    image.resizable().scaledToFill()
                } else {
                    Circle().fill(Color(.secondarySystemBackground))
                }
            }
            .frame(width: 72, height: 72)
            .clipShape(Circle())
        } else {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - 概要シート

struct ChannelAboutSheet: View {
    let info: ChannelInfo
    let vm: ChannelViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if vm.isLoadingAbout {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
                if let error = vm.aboutError {
                    Text(error)
                        .foregroundStyle(.secondary)
                }
                if let description = vm.about?.description ?? info.descriptionPreview {
                    Section("説明") {
                        Text(Self.linkified(description))
                            .font(.subheadline)
                            .textSelection(.enabled)
                    }
                }
                if let links = vm.about?.links, !links.isEmpty {
                    Section("リンク") {
                        ForEach(links) { link in
                            Link(destination: link.url) {
                                HStack(spacing: 12) {
                                    if let faviconURL = link.faviconURL {
                                        LazyImage(url: faviconURL) { state in
                                            if let image = state.image {
                                                image.resizable().scaledToFit()
                                            } else {
                                                Image(systemName: "link")
                                            }
                                        }
                                        .frame(width: 24, height: 24)
                                    } else {
                                        Image(systemName: "link")
                                            .frame(width: 24, height: 24)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(link.title)
                                            .foregroundStyle(.primary)
                                        Text(link.displayText)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                }
                Section("チャンネル情報") {
                    infoRow("チャンネル登録者数", vm.about?.subscriberCountText ?? info.subscriberCount)
                    infoRow("動画", vm.about?.videoCountText ?? info.videoCount)
                    infoRow("総再生回数", vm.about?.viewCountText)
                    infoRow("登録日", vm.about?.joinedDateText)
                    infoRow("国", vm.about?.countryText)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("チャンネル URL")
                            Text(info.shareURLDisplayText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button {
                            UIPasteboard.general.url = info.shareURL
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .accessibilityLabel("リンクをコピー")
                        ShareLink(item: info.shareURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("共有")
                    }
                }
            }
            .navigationTitle(info.name ?? "概要")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
            .task { await vm.loadAbout() }
        }
        .presentationDetents([.medium, .large])
    }

    /// 値に見出しと同じ言葉が入っていたら外す（例: 「チャンネル登録者数 2000万人」「3,852 本の動画」）
    static func displayValue(title: String, value: String?) -> String? {
        guard var text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text.hasPrefix(title) {
            text = String(text.dropFirst(title.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: " 　・:："))
        }
        for suffix in ["の\(title)", title] where text.hasSuffix(suffix) && text.count > suffix.count {
            text = String(text.dropLast(suffix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        return text.isEmpty ? nil : text
    }

    @ViewBuilder
    private func infoRow(_ title: String, _ value: String?) -> some View {
        if let value = Self.displayValue(title: title, value: value) {
            HStack {
                Text(title)
                Spacer()
                Text(value)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    /// 説明文中の URL をタップできるようにする
    static func linkified(_ text: String) -> AttributedString {
        var attributed = AttributedString(text)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let nsText = text as NSString
        detector?.enumerateMatches(in: text, range: NSRange(location: 0, length: nsText.length)) { match, _, _ in
            guard let match, let url = match.url,
                  let range = Range(match.range, in: attributed) else { return }
            attributed[range].link = url
        }
        return attributed
    }
}

// MARK: - チャンネル内検索

/// チャンネル内検索ページ。シートではなくナビゲーションで進み、結果と検索語は vm に残す。
struct ChannelSearchView: View {
    @Bindable var vm: ChannelViewModel
    @FocusState private var isFieldFocused: Bool
    @Environment(PlayerCoordinator.self) private var playerCoordinator

    var body: some View {
        Group {
            if vm.isSearching {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = vm.searchError {
                ContentUnavailableView("検索に失敗しました", systemImage: "wifi.exclamationmark", description: Text(error))
            } else if let content = vm.searchContent {
                if content.videos.isEmpty && content.shorts.isEmpty {
                    ContentUnavailableView.search(text: vm.lastSearchQuery)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(content.videos) { video in
                                VideoCardView(video: video, showChannelLink: false)
                                    .videoRowInteraction(video: video) {
                                        playerCoordinator.play(video)
                                    }
                                Divider()
                            }
                            if !content.shorts.isEmpty {
                                ChannelShortsGrid(shorts: content.shorts)
                            }
                            if content.continuation != nil || vm.isLoadingMoreSearch {
                                ProgressView()
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 20)
                                    .onAppear { Task { await vm.loadMoreSearch() } }
                            }
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    "チャンネル内検索",
                    systemImage: "magnifyingglass",
                    description: Text("このチャンネルの動画を検索します")
                )
            }
        }
        .navigationTitle("チャンネル内検索")
        .navigationBarTitleDisplayMode(.inline)
        // .searchable はキャンセルで検索語が消えるため、vm に残る入力欄を上に置く
        .safeAreaInset(edge: .top) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("チャンネル内を検索", text: $vm.searchQueryText)
                    .focused($isFieldFocused)
                    .submitLabel(.search)
                    .onSubmit { Task { await vm.search(query: vm.searchQueryText) } }
                    .accessibilityIdentifier("channel.searchField")
                if !vm.searchQueryText.isEmpty {
                    Button {
                        vm.searchQueryText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("検索語を消す")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemBackground), in: Capsule())
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(.systemBackground))
        }
        .onAppear {
            // 結果が残っているときはキーボードを出さない
            if vm.searchQueryText.isEmpty { isFieldFocused = true }
        }
    }
}

// MARK: - ショート

struct ChannelShortsGrid: View {
    let shorts: [VideoItem]
    @Environment(PlayerCoordinator.self) private var playerCoordinator

    private let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 4), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(shorts) { video in
                ChannelShortCell(video: video)
                    .videoRowInteraction(video: video) {
                        playerCoordinator.play(video)
                    }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
        .accessibilityIdentifier("channel.shortsGrid")
    }
}

struct ChannelShortCell: View {
    let video: VideoItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ChannelAspectImage(url: video.thumbnailURL, aspectRatio: 9 / 16)
                .overlay(alignment: .bottomLeading) {
                    if let viewCount = video.viewCountText {
                        Text(viewCount)
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .shadow(radius: 2)
                            .padding(6)
                    }
                }
            // 1行と2行が混ざっても行の上端と次の行がずれないよう、2行分の高さを取る
            Text(video.title)
                .font(.caption)
                .lineLimit(2, reservesSpace: true)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 再生リスト行

struct ChannelPlaylistRow: View {
    let playlist: ChannelPlaylistItem

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let url = playlist.thumbnailURL {
                    LazyImage(url: url) { state in
                        if let image = state.image {
                            image.resizable().scaledToFill()
                        } else {
                            RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground))
                        }
                    }
                } else {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color(.secondarySystemBackground))
                        .overlay {
                            Image(systemName: "play.rectangle")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .frame(width: 160, height: 90)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.title)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .lineLimit(2)
                    .foregroundStyle(.primary)
                if let count = playlist.videoCount {
                    Text(count)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

// MARK: - 投稿

struct ChannelPostView: View {
    let post: ChannelPostItem

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if let url = post.authorAvatarURL {
                    LazyImage(url: url) { state in
                        if let image = state.image {
                            image.resizable().scaledToFill()
                        } else {
                            Circle().fill(Color(.secondarySystemBackground))
                        }
                    }
                    .frame(width: 36, height: 36)
                    .clipShape(Circle())
                }
                VStack(alignment: .leading, spacing: 1) {
                    if let name = post.authorName {
                        Text(name)
                            .font(.subheadline.bold())
                    }
                    if let published = post.publishedText {
                        Text(published)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            if !post.text.isEmpty {
                Text(ChannelAboutSheet.linkified(post.text))
                    .font(.subheadline)
                    .textSelection(.enabled)
            }
            if post.imageURLs.count > 1 {
                // 複数画像は2列に並べ、枚数も出す（横スクロールはタブの横スワイプと取り合うため）
                VStack(alignment: .leading, spacing: 4) {
                    LazyVGrid(columns: [GridItem(.flexible(minimum: 0), spacing: 8), GridItem(.flexible(minimum: 0), spacing: 8)], spacing: 8) {
                        ForEach(post.imageURLs, id: \.self) { url in
                            postImage(url)
                        }
                    }
                    Text("\(post.imageURLs.count)枚の画像")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if let imageURL = post.imageURL {
                // 1枚は切らずに全体を見せ、読み込み中は正方形の仮枠を置く
                LazyImage(url: imageURL) { state in
                    if let image = state.image {
                        image.resizable().scaledToFit()
                    } else {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color(.secondarySystemBackground))
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if let likeCount = post.likeCountText {
                Label(likeCount, systemImage: "hand.thumbsup")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func postImage(_ url: URL) -> some View {
        ChannelAspectImage(url: url, aspectRatio: 1, cornerRadius: 12)
    }
}

// MARK: - ホーム棚

struct ChannelShelfView: View {
    let shelf: ChannelShelf
    let availableTabs: [ChannelTab]
    let onSelectTab: (ChannelTab) -> Void
    @State private var isExpanded = false
    @Environment(PlayerCoordinator.self) private var playerCoordinator

    /// 行き先が無い棚は「もっと見る」でその場に全部出す
    private var showsExpandButton: Bool {
        shelf.destination == nil && shelf.hasMoreThanPreview
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(shelf.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if showsExpandButton {
                    Button(isExpanded ? "閉じる" : "もっと見る") { isExpanded.toggle() }
                        .font(.subheadline)
                        .accessibilityIdentifier("channel.shelf.expand.\(shelf.title)")
                } else if let destination = shelf.destination, shelf.isDestinationAvailable(in: availableTabs) {
                    switch destination {
                    case .playlist(let id, let title):
                        NavigationLink {
                            PlaylistDetailView(playlist: YTPlaylist(playlistId: id, title: title))
                        } label: {
                            Text("すべて見る")
                                .font(.subheadline)
                        }
                    case .tab(let tab):
                        Button("すべて見る") { onSelectTab(tab) }
                            .font(.subheadline)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)

            // 横スクロールにするとタブの横スワイプと競合するため、棚の中は縦に並べる
            if !shelf.videos.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(minimum: 0), spacing: 12), GridItem(.flexible(minimum: 0), spacing: 12)],
                          alignment: .leading, spacing: 16) {
                    ForEach(isExpanded ? shelf.videos : Array(shelf.videos.prefix(4))) { video in
                        ChannelShelfVideoCard(video: video)
                            .videoRowInteraction(video: video) {
                                playerCoordinator.play(video)
                            }
                    }
                }
                .padding(.horizontal, 16)
            }
            if !shelf.shorts.isEmpty {
                ChannelShortsGrid(shorts: isExpanded ? shelf.shorts : Array(shelf.shorts.prefix(6)))
            }
            if !shelf.playlists.isEmpty {
                ForEach(isExpanded ? shelf.playlists : Array(shelf.playlists.prefix(4))) { playlist in
                    NavigationLink {
                        PlaylistDetailView(playlist: YTPlaylist(playlistId: playlist.playlistId, title: playlist.title))
                    } label: {
                        ChannelPlaylistRow(playlist: playlist)
                    }
                    .buttonStyle(.plain)
                }
            }
            if !shelf.posts.isEmpty {
                ForEach(isExpanded ? shelf.posts : Array(shelf.posts.prefix(3))) { post in
                    ChannelPostView(post: post)
                    Divider()
                }
            }
            if !shelf.channels.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4),
                          alignment: .leading, spacing: 16) {
                    ForEach(isExpanded ? shelf.channels : Array(shelf.channels.prefix(8))) { channel in
                        NavigationLink(value: ChannelDestination(channelId: channel.channelId)) {
                            VStack(spacing: 6) {
                                if let url = channel.avatarURL {
                                    LazyImage(url: url) { state in
                                        if let image = state.image {
                                            image.resizable().scaledToFill()
                                        } else {
                                            Circle().fill(Color(.secondarySystemBackground))
                                        }
                                    }
                                    .frame(width: 64, height: 64)
                                    .clipShape(Circle())
                                }
                                Text(channel.name)
                                    .font(.caption)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                    .foregroundStyle(.primary)
                                if let count = channel.subscriberCount {
                                    Text(count)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            Divider()
                .padding(.top, 8)
        }
    }
}

struct ChannelShelfVideoCard: View {
    let video: VideoItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ChannelAspectImage(url: video.thumbnailURL, aspectRatio: 16 / 9)

            Text(video.title)
                .font(.subheadline)
                .fontWeight(.medium)
                .lineLimit(2, reservesSpace: true)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            let meta = [video.viewCountText, video.timePostedText].compactMap { $0 }
            if !meta.isEmpty {
                Text(meta.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
