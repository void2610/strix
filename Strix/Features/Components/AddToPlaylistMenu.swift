//
//  AddToPlaylistMenu.swift
//  Strix
//
//  Created by Shuya Izumi on 2026/04/18.
//

import SwiftUI
import YouTubeKit

/// プレイリスト一覧を取得・キャッシュし、コンテキストメニューのサブメニューとして提供する。
@MainActor
@Observable
final class PlaylistMenuState {
    static let shared = PlaylistMenuState()

    var playlists: [YTPlaylist] = []
    private var lastFetched: Date?

    private init() {}

    /// LibraryResponse からメニュー表示用のプレイリスト一覧を重複排除して組み立てる。
    static func combineLibraryPlaylists(_ library: LibraryResponse) -> [YTPlaylist] {
        var list: [YTPlaylist] = []
        if let wl = library.watchLater { list.append(wl) }
        if let likes = library.likes { list.append(likes) }
        list.append(contentsOf: library.playlists)
        return AccountClient.deduplicatePlaylists(list)
    }

    /// 最後の取得から60秒以上経っていれば再取得する
    func refreshIfNeeded() async {
        if let last = lastFetched, Date().timeIntervalSince(last) < 60 { return }
        do {
            let library = try await AccountClient.live.fetchLibrary()
            playlists = Self.combineLibraryPlaylists(library)
            lastFetched = Date()
        } catch {
            strixLog("プレイリスト一覧取得エラー: \(error)")
        }
    }
}

/// コンテキストメニュー内で「プレイリストに追加」サブメニューを表示するビュー。
struct AddToPlaylistMenu<MenuLabel: View>: View {
    let videoId: String
    @ViewBuilder var label: () -> MenuLabel

    @State private var menuState = PlaylistMenuState.shared

    var body: some View {
        Menu {
            if menuState.playlists.isEmpty {
                Text("読み込み中...")
            } else {
                ForEach(menuState.playlists, id: \.playlistId) { playlist in
                    Button {
                        Task {
                            try? await ContentClient.addToPlaylist(
                                playlistId: playlist.playlistId,
                                videoId: videoId
                            )
                        }
                    } label: {
                        Label(playlist.title ?? "不明なプレイリスト", systemImage: "music.note.list")
                    }
                }
            }
        } label: {
            label()
        }
        .task {
            await menuState.refreshIfNeeded()
        }
    }
}

extension AddToPlaylistMenu where MenuLabel == Label<Text, Image> {
    init(videoId: String) {
        self.init(videoId: videoId) { Label("プレイリストに追加", systemImage: "text.badge.plus") }
    }
}
