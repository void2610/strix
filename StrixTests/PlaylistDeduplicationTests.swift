//
//  PlaylistDeduplicationTests.swift
//  StrixTests
//

import Foundation
import SwiftData
import Testing
import YouTubeKit
@testable import Strix

// MARK: - プレイリスト正規化・重複排除 ユニットテスト (#48)

struct PlaylistDeduplicationTests {

    private func makeInMemoryContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: WatchedVideo.self, PinnedPlaylist.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "strix.test.playlist.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    private func makeFElibraryJSON(shelves: [[String: Any]]) -> [String: Any] {
        let gridContents = shelves.map { shelf -> [String: Any] in
            [
                "richSectionRenderer": [
                    "content": [
                        "richShelfRenderer": shelf
                    ]
                ]
            ]
        }
        return [
            "contents": [
                "twoColumnBrowseResultsRenderer": [
                    "tabs": [
                        [
                            "tabRenderer": [
                                "content": [
                                    "richGridRenderer": [
                                        "contents": gridContents
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    }

    private func makeLockupPlaylistItem(
        id: String,
        title: String,
        thumbURL: String? = nil
    ) -> [String: Any] {
        var lockup: [String: Any] = [
            "contentId": id,
            "metadata": [
                "lockupMetadataViewModel": [
                    "title": ["content": title]
                ]
            ]
        ]
        if let thumbURL {
            lockup["contentImage"] = [
                "collectionThumbnailViewModel": [
                    "primaryThumbnail": [
                        "thumbnailViewModel": [
                            "image": [
                                "sources": [
                                    ["url": thumbURL, "width": 320, "height": 180]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        }
        return [
            "richItemRenderer": [
                "content": [
                    "lockupViewModel": lockup
                ]
            ]
        ]
    }

    @Test func normalizePlaylistIdStripsVLPrefixOnly() {
        #expect(AccountClient.normalizePlaylistId("VLLL") == "LL")
        #expect(AccountClient.normalizePlaylistId("VLWL") == "WL")
        #expect(AccountClient.normalizePlaylistId("VLPLabc123") == "PLabc123")
        #expect(AccountClient.normalizePlaylistId("LL") == "LL")
        #expect(AccountClient.normalizePlaylistId("WL") == "WL")
        #expect(AccountClient.normalizePlaylistId(PinnedPlaylist.downloadsId) == PinnedPlaylist.downloadsId)
        #expect(AccountClient.normalizePlaylistId("VL") == "VL")
    }

    @Test func parseLibraryExcludesLikesDuplicatesAndInheritsThumbnail() {
        let thumb = "https://i.ytimg.com/vi/liked1/hqdefault.jpg"
        let json = makeFElibraryJSON(shelves: [
            [
                "title": ["runs": [["text": "高く評価した動画"]]],
                "endpoint": ["browseEndpoint": ["browseId": "VLLL"]]
            ],
            [
                "title": ["runs": [["text": "再生リスト"]]],
                "contents": [
                    makeLockupPlaylistItem(id: "LL", title: "高く評価した動画", thumbURL: thumb),
                    makeLockupPlaylistItem(id: "VLLL", title: "高く評価した動画"),
                    makeLockupPlaylistItem(id: "PLcustom1", title: "お気に入り")
                ]
            ]
        ])

        let library = AccountClient.parseLibraryResponse(from: json)
        #expect(library.likes?.playlistId == "VLLL")
        #expect(library.likes?.thumbnails.first?.url.absoluteString == thumb)
        #expect(library.playlists.map(\.playlistId) == ["PLcustom1"])
    }

    @Test func parseLibraryExcludesWatchLaterDuplicatesAndDeduplicatesCustomPlaylists() {
        let wlThumb = "https://i.ytimg.com/vi/wl1/hqdefault.jpg"
        let json = makeFElibraryJSON(shelves: [
            [
                "title": ["runs": [["text": "後で見る"]]],
                "endpoint": ["browseEndpoint": ["browseId": "VLWL"]]
            ],
            [
                "title": ["runs": [["text": "再生リスト"]]],
                "contents": [
                    makeLockupPlaylistItem(id: "WL", title: "後で見る", thumbURL: wlThumb),
                    makeLockupPlaylistItem(id: "VLWL", title: "後で見る"),
                    makeLockupPlaylistItem(id: "PLmusic", title: "音楽"),
                    makeLockupPlaylistItem(id: "VLPLmusic", title: "音楽（重複）")
                ]
            ]
        ])

        let library = AccountClient.parseLibraryResponse(from: json)
        #expect(library.watchLater?.playlistId == "VLWL")
        #expect(library.watchLater?.thumbnails.first?.url.absoluteString == wlThumb)
        #expect(library.playlists.map(\.playlistId) == ["PLmusic"])
    }

    @MainActor
    @Test func homeViewModelLoadQuickPlaylistsDeduplicatesNormalizedIds() async throws {
        let ctx = try makeInMemoryContext()
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(false, forKey: "hasCustomizedHomePlaylists")

        let accountClient = AccountClient.mock(fetchLibrary: {
            LibraryResponse(
                watchLater: YTPlaylist(playlistId: "VLWL", title: "後で見る"),
                likes: YTPlaylist(playlistId: "VLLL", title: "高く評価した動画"),
                playlists: [
                    YTPlaylist(playlistId: "LL", title: "高く評価した動画"),
                    YTPlaylist(playlistId: "WL", title: "後で見る"),
                    YTPlaylist(playlistId: "PL1", title: "作業用")
                ]
            )
        })

        let vm = HomeViewModel(
            client: .mock(),
            accountClient: accountClient,
            isSignedIn: { true },
            defaults: defaults
        )
        await vm.load(modelContext: ctx)

        #expect(vm.allPlaylists.map(\.playlistId) == [
            PinnedPlaylist.downloadsId, "VLWL", "VLLL", "PL1"
        ])
        let normalized = vm.allPlaylists.map { AccountClient.normalizePlaylistId($0.playlistId) }
        #expect(Set(normalized).count == normalized.count)
    }

    @MainActor
    @Test func refilterPlaylistsPreservesLikesForLLOnlyPinnedData() throws {
        let ctx = try makeInMemoryContext()
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: "hasCustomizedHomePlaylists")

        ctx.insert(PinnedPlaylist(playlistId: "LL", sortOrder: 0))
        try ctx.save()

        let vm = HomeViewModel(client: .mock(), defaults: defaults)
        vm.allPlaylists = [
            YTPlaylist(playlistId: "VLWL", title: "後で見る"),
            YTPlaylist(playlistId: "VLLL", title: "高く評価した動画"),
            YTPlaylist(playlistId: "PL1", title: "作業用")
        ]
        vm.refilterPlaylists(modelContext: ctx)

        #expect(vm.quickPlaylists.map(\.playlistId) == ["VLLL"])
    }

    @MainActor
    @Test func refilterPlaylistsPreservesLikesForVLLLOnlyAndBothPinnedData() throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: "hasCustomizedHomePlaylists")

        let all = [
            YTPlaylist(playlistId: "VLWL", title: "後で見る"),
            YTPlaylist(playlistId: "VLLL", title: "高く評価した動画")
        ]

        // VLLL のみ
        let ctx1 = try makeInMemoryContext()
        ctx1.insert(PinnedPlaylist(playlistId: "VLLL", sortOrder: 0))
        try ctx1.save()
        let vm1 = HomeViewModel(client: .mock(), defaults: defaults)
        vm1.allPlaylists = all
        vm1.refilterPlaylists(modelContext: ctx1)
        #expect(vm1.quickPlaylists.map(\.playlistId) == ["VLLL"])

        // LL と VLLL の両方
        let ctx2 = try makeInMemoryContext()
        ctx2.insert(PinnedPlaylist(playlistId: "LL", sortOrder: 0))
        ctx2.insert(PinnedPlaylist(playlistId: "VLLL", sortOrder: 1))
        try ctx2.save()
        let vm2 = HomeViewModel(client: .mock(), defaults: defaults)
        vm2.allPlaylists = all
        vm2.refilterPlaylists(modelContext: ctx2)
        #expect(vm2.quickPlaylists.map(\.playlistId) == ["VLLL"])
    }

    @Test func editViewResolvedSelectionHandlesLLVLLLAndBoth() {
        let all = [
            YTPlaylist(playlistId: "VLWL", title: "後で見る"),
            YTPlaylist(playlistId: "VLLL", title: "高く評価した動画"),
            YTPlaylist(playlistId: "PL1", title: "作業用")
        ]

        #expect(HomePlaylistEditView.resolvedSelection(allPlaylists: all, pinnedIds: ["LL"], hasCustomized: true) == ["VLLL"])
        #expect(HomePlaylistEditView.resolvedSelection(allPlaylists: all, pinnedIds: ["VLLL"], hasCustomized: true) == ["VLLL"])
        #expect(HomePlaylistEditView.resolvedSelection(allPlaylists: all, pinnedIds: ["LL", "VLLL"], hasCustomized: true) == ["VLLL"])
        #expect(HomePlaylistEditView.resolvedSelection(allPlaylists: all, pinnedIds: ["WL"], hasCustomized: true) == ["VLWL"])
        #expect(HomePlaylistEditView.resolvedSelection(allPlaylists: all, pinnedIds: [], hasCustomized: false) == ["VLWL", "VLLL", "PL1"])
    }

    @MainActor
    @Test func playlistMenuStateCombinesWithoutDuplicates() {
        let library = LibraryResponse(
            watchLater: YTPlaylist(playlistId: "VLWL", title: "後で見る"),
            likes: YTPlaylist(playlistId: "VLLL", title: "高く評価した動画"),
            playlists: [
                YTPlaylist(playlistId: "LL", title: "高く評価した動画"),
                YTPlaylist(playlistId: "WL", title: "後で見る"),
                YTPlaylist(playlistId: "PL1", title: "作業用")
            ]
        )
        let combined = PlaylistMenuState.combineLibraryPlaylists(library)
        #expect(combined.map(\.playlistId) == ["VLWL", "VLLL", "PL1"])
    }
}
