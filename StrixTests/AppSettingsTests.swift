//
//  AppSettingsTests.swift
//  StrixTests
//

import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import Strix

// MARK: - 設定画面・AppSettings ユニットテスト (#50)

@MainActor
struct AppSettingsTests {

    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "strix.test.settings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    private func makeInMemoryContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: WatchedVideo.self, DownloadedVideo.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    @Test func defaultsMatchExistingBehaviorWhenUnsaved() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.playbackRate == 1.0)
        #expect(settings.skipIntervalSeconds == 10)
        #expect(settings.autoPlayNext == true)
        #expect(settings.isAutoPiPEnabled == true)
        #expect(settings.resumePlayback == true)
        #expect(settings.recordWatchHistory == true)
        #expect(settings.disableRecommendations == false)
    }

    @Test func resumeIfNeededSkipsSeekWhenResumePlaybackIsFalse() async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        let dummyURL = URL(string: "https://example.com/v.m3u8")!
        let ctx = try makeInMemoryContext()
        let record = WatchedVideo(videoID: "vidResume", title: "テスト", thumbnailURL: "")
        record.playbackPosition = 60
        record.videoDuration = 300
        ctx.insert(record)
        try ctx.save()

        // resumePlayback == false → シークしない
        settings.resumePlayback = false
        let vmOff = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: dummyURL, title: "テスト", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in nil }
        )
        defer { vmOff.cleanup() }
        await vmOff.load(videoID: "vidResume", modelContext: ctx)
        #expect(vmOff.resumeIfNeeded(modelContext: ctx) == nil)

        // resumePlayback == true → 保存位置へシークする
        settings.resumePlayback = true
        #expect(vmOff.resumeIfNeeded(modelContext: ctx) == 60)
    }

    @Test func loadSkipsPlaybackTrackingWhenRecordWatchHistoryIsFalse() async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.recordWatchHistory = false

        var trackingResolveCalls = 0
        let dummyURL = URL(string: "https://example.com/v.m3u8")!
        let tracking = PlaybackTrackingURLs(
            videostatsPlaybackURL: "https://example.com/playback",
            videostatsWatchtimeURL: "https://example.com/watchtime"
        )
        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(
                fetchVideo: { _ in
                    VideoInfo(
                        streamURL: dummyURL,
                        title: "履歴オフ",
                        thumbnailURL: "",
                        channelId: nil,
                        channelName: nil,
                        channelAvatarURL: nil,
                        playbackTrackingURLs: tracking
                    )
                },
                resolvePlaybackTracking: { _, _ in
                    trackingResolveCalls += 1
                    return nil
                }
            ),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in nil }
        )
        defer { vm.cleanup() }

        let ctx = try makeInMemoryContext()
        await vm.load(videoID: "noHistory", modelContext: ctx)
        try? await Task.sleep(for: .milliseconds(80))

        #expect(trackingResolveCalls == 0)
    }

    @Test func autoPlayNextPersistsAndSyncsAcrossInstancesAndSettings() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        let vm1 = PlayerViewModel(youtubeClient: YouTubeClient(fetchVideo: { _ in fatalError() }), contentClient: .mock(), settings: settings)
        #expect(vm1.autoPlayNext == true)

        // プレイヤー側で切り替え → 設定と UserDefaults に即反映
        vm1.toggleAutoPlayNext()
        #expect(vm1.autoPlayNext == false)
        #expect(settings.autoPlayNext == false)
        #expect(defaults.object(forKey: AppSettings.Keys.autoPlayNext) as? Bool == false)

        // 新しい AppSettings / PlayerViewModel インスタンスでも維持される
        let reloadedSettings = AppSettings(defaults: defaults)
        let vm2 = PlayerViewModel(youtubeClient: YouTubeClient(fetchVideo: { _ in fatalError() }), contentClient: .mock(), settings: reloadedSettings)
        #expect(vm2.autoPlayNext == false)

        // 設定画面側で変更 → 再生中の既存 PlayerViewModel にも即反映
        settings.autoPlayNext = true
        #expect(vm1.autoPlayNext == true)
    }

    @Test func autoPiPSyncsBetweenSettingsAndPiPController() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let pip = PlayerPiPController(settings: settings)

        #expect(pip.isAutoPiPEnabled == true)
        settings.isAutoPiPEnabled = false
        #expect(pip.isAutoPiPEnabled == false)

        pip.isAutoPiPEnabled = true
        #expect(settings.isAutoPiPEnabled == true)
    }

    @Test func togglePlaybackRateKeepsOneAndTwoXBehavior() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let vm = PlayerViewModel(youtubeClient: YouTubeClient(fetchVideo: { _ in fatalError() }), contentClient: .mock(), settings: settings)

        #expect(vm.playbackRate == 1.0)
        vm.togglePlaybackRate()
        #expect(vm.playbackRate == 2.0)
        vm.togglePlaybackRate()
        #expect(vm.playbackRate == 1.0)
    }
}
