//
//  HLSAudioOnlyTests.swift
//  StrixTests
//

import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import Strix

// MARK: - HLS 音声のみモード & 失敗フォールバック ユニットテスト (#46)

@Suite(.serialized)
struct HLSAudioOnlyTests {

    private func makeInMemoryContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: WatchedVideo.self, DownloadedVideo.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    // MARK: HLSMasterPlaylist 音声抽出

    @Test func prefersHighQualityAACAudioOverHEAACAndIgnoresSubtitles() {
        let m3u8 = [
            "#EXTM3U",
            "#EXT-X-INDEPENDENT-SEGMENTS",
            "#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID=\"subs\",NAME=\"Japanese, CC\",LANGUAGE=\"ja\",URI=\"subs/ja.vtt\"",
            "#EXT-X-MEDIA:URI=\"audio/233.m3u8\",TYPE=AUDIO,GROUP-ID=\"233\",NAME=\"Default\",DEFAULT=YES,AUTOSELECT=YES",
            "#EXT-X-MEDIA:URI=\"audio/234.m3u8\",TYPE=AUDIO,GROUP-ID=\"234\",NAME=\"Default, Stereo\",DEFAULT=YES,AUTOSELECT=YES",
            "#EXT-X-STREAM-INF:BANDWIDTH=350000,CODECS=\"avc1.4D4015,mp4a.40.5\",RESOLUTION=426x240,FRAME-RATE=24,AUDIO=\"233\",SUBTITLES=\"subs\"",
            "video/240.m3u8",
            "#EXT-X-STREAM-INF:BANDWIDTH=800000,CODECS=\"avc1.4D401E,mp4a.40.2\",RESOLUTION=640x360,FRAME-RATE=24,AUDIO=\"234\",SUBTITLES=\"subs\"",
            "video/360.m3u8",
        ].joined(separator: "\r\n")

        let base = URL(string: "https://cdn.example.com/hls/master.m3u8")!
        let master = HLSMasterPlaylist(text: m3u8, baseURL: base)

        #expect(master.preferredAudioOnlyURL?.absoluteString == "https://cdn.example.com/hls/audio/234.m3u8")
        #expect(master.mediaTracks.count == 3)
        #expect(master.mediaTracks.first(where: { $0.type == "SUBTITLES" })?.name == "Japanese, CC")
    }

    @Test func returnsNilWhenNoAudioMediaExists() {
        let m3u8 = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="English",URI="https://example.com/en.vtt"
        #EXT-X-STREAM-INF:BANDWIDTH=800000,CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=640x360
        https://example.com/360.m3u8
        """
        let master = HLSMasterPlaylist(text: m3u8)
        #expect(master.preferredAudioOnlyURL == nil)
    }

    // MARK: 音声専用失敗 → 通常 HLS フォールバック → 再失敗で streamError

    @MainActor
    @Test func audioOnlyItemFailureFallsBackOnceThenSetsStreamError() async throws {
        let savedAudioOnly = UserDefaults.standard.object(forKey: "isAudioOnly")
        defer {
            if let savedAudioOnly {
                UserDefaults.standard.set(savedAudioOnly, forKey: "isAudioOnly")
            } else {
                UserDefaults.standard.removeObject(forKey: "isAudioOnly")
            }
        }
        UserDefaults.standard.set(true, forKey: "isAudioOnly")

        let masterURL = URL(string: "https://192.0.2.1/master.m3u8")!
        let audioURL = "https://192.0.2.1/audio234.m3u8"
        let master = HLSMasterPlaylist(text: """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES,URI="\(audioURL)"
        #EXT-X-STREAM-INF:BANDWIDTH=800000,CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=640x360,AUDIO="234"
        https://example.com/360.m3u8
        """)

        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "音声テスト", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            hlsMasterFetcher: { _, _ in master }
        )
        defer { vm.cleanup() }

        let ctx = try makeInMemoryContext()
        await vm.load(videoID: "vid1", modelContext: ctx)

        // 最初は音声専用プレイリストを直接再生
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url.absoluteString == audioURL)
        #expect(vm.streamError == nil)

        // 1 回目の失敗: 通常 HLS（低ビットレート上限）へフォールバックし、streamError はまだ nil
        let audioGen = vm.itemGeneration
        vm.handleItemFailure(URLError(.cannotLoadFromNetwork), generation: audioGen, itemKind: .audioOnlyPlaylist)

        #expect(vm.streamError == nil)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url == masterURL)
        #expect(vm.player?.currentItem?.preferredPeakBitRate == 300_000)

        // 古い世代の遅延失敗は無視されること
        vm.handleItemFailure(URLError(.timedOut), generation: audioGen, itemKind: .audioOnlyPlaylist)
        #expect(vm.streamError == nil)

        // フォールバック先も失敗したら streamError が設定され、プレイヤーも停止する
        let fallbackGen = vm.itemGeneration
        vm.handleItemFailure(URLError(.badServerResponse), generation: fallbackGen, itemKind: .standard, itemStatus: .failed)
        #expect(vm.streamError != nil)
        #expect(vm.player?.rate == 0)
    }

    // MARK: R1: 読み込み中のキャンセル・cleanup で再生開始しない & エラーにしない

    @MainActor
    @Test func cancellingLoadDuringMasterFetchDoesNotStartPlaybackOrSetError() async throws {
        let suiteName = "strix.test.r1.cancel.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.isAudioOnly = true

        let masterURL = URL(string: "https://192.0.2.1/master.m3u8")!
        var fetchContinuation: CheckedContinuation<HLSMasterPlaylist?, Never>?

        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "キャンセルテスト", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in
                await withCheckedContinuation { cont in
                    fetchContinuation = cont
                }
            }
        )
        defer { vm.cleanup() }

        let ctx = try makeInMemoryContext()
        let loadTask = Task {
            await vm.load(videoID: "vidCancel", modelContext: ctx)
        }
        // hlsMasterFetcher に入るまで待つ
        while fetchContinuation == nil {
            await Task.yield()
        }
        loadTask.cancel()
        fetchContinuation?.resume(returning: nil)
        await loadTask.value

        #expect(vm.player == nil)
        #expect(vm.streamError == nil)
    }

    @MainActor
    @Test func cleanupDuringMasterFetchInvalidatesLoadAndDoesNotStartPlayback() async throws {
        let suiteName = "strix.test.r1.cleanup.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.isAudioOnly = true

        let masterURL = URL(string: "https://192.0.2.1/master.m3u8")!
        let master = HLSMasterPlaylist(text: """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES,URI="https://example.com/audio234.m3u8"
        """)
        var fetchContinuation: CheckedContinuation<HLSMasterPlaylist?, Never>?

        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "クローズテスト", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in
                await withCheckedContinuation { cont in
                    fetchContinuation = cont
                }
            }
        )

        let ctx = try makeInMemoryContext()
        let loadTask = Task {
            await vm.load(videoID: "vidClose", modelContext: ctx)
        }
        while fetchContinuation == nil {
            await Task.yield()
        }
        vm.cleanup()
        fetchContinuation?.resume(returning: master)
        await loadTask.value

        #expect(vm.player == nil)
        #expect(vm.streamError == nil)
        #expect(vm.loadedVideoID == nil)
    }

    @MainActor
    @Test func cancellationErrorFromFetchVideoDoesNotSetStreamError() async throws {
        let suiteName = "strix.test.r1.fetchcancel.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in throw CancellationError() }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in nil }
        )
        defer { vm.cleanup() }

        let ctx = try makeInMemoryContext()
        await vm.load(videoID: "vidCancelErr", modelContext: ctx)

        #expect(vm.player == nil)
        #expect(vm.streamError == nil)
    }

    // MARK: R2: フォールバック時に失敗アイテムの currentTime が 0 でも移動先を引き継ぐ

    @MainActor
    @Test func audioOnlyFallbackPreservesResumePositionWhenFailedItemCurrentTimeIsZero() async throws {
        let suiteName = "strix.test.r2.resume.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.isAudioOnly = true
        settings.resumePlayback = true

        let masterURL = URL(string: "https://192.0.2.1/master.m3u8")!
        let audioURL = "https://example.com/broken-audio.m3u8"
        let master = HLSMasterPlaylist(text: """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES,URI="\(audioURL)"
        """)

        let ctx = try makeInMemoryContext()
        let watched = WatchedVideo(videoID: "vidResumeFallback", title: "続きからテスト", thumbnailURL: "")
        watched.playbackPosition = 48.0
        watched.videoDuration = 300.0
        ctx.insert(watched)
        try ctx.save()

        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "続きからテスト", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in master }
        )
        defer { vm.cleanup() }

        await vm.load(videoID: "vidResumeFallback", modelContext: ctx)
        #expect(vm.lastRequestedSeekSeconds == 48.0)

        // currentTime == 0 のまま音声専用アイテムが失敗 → フォールバック後も 48.0 秒へシークする
        let gen = vm.itemGeneration
        vm.handleItemFailure(URLError(.cannotLoadFromNetwork), generation: gen, itemKind: .audioOnlyPlaylist)

        #expect(vm.streamError == nil)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url == masterURL)
        #expect(vm.lastRequestedSeekSeconds == 48.0)
        #expect(vm.pendingSeekTime?.seconds == 48.0)
    }

    // MARK: R3: 一時的な AVPlayerItemFailedToPlayToEndTime ではエラー画面にしない

    @MainActor
    @Test func transientFailedToPlayToEndTimeDoesNotSetStreamErrorWhenItemNotFailed() async throws {
        let suiteName = "strix.test.r3.transient.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.isAudioOnly = false

        let masterURL = URL(string: "https://192.0.2.1/master.m3u8")!
        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "一時切断テスト", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in nil }
        )
        defer { vm.cleanup() }

        let ctx = try makeInMemoryContext()
        await vm.load(videoID: "vidTransient", modelContext: ctx)
        let item = try #require(vm.player?.currentItem)
        #expect(item.status != .failed)

        // item.status != .failed の状態で FailedToPlayToEndTime が来ても streamError を立てない
        NotificationCenter.default.post(
            name: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            userInfo: [AVPlayerItemFailedToPlayToEndTimeErrorKey: URLError(.networkConnectionLost)]
        )
        try? await Task.sleep(for: .milliseconds(30))
        #expect(vm.streamError == nil)

        // itemStatus == .readyToPlay で直接呼ばれても streamError にしない
        let gen = vm.itemGeneration
        vm.handleItemFailure(URLError(.timedOut), generation: gen, itemKind: .standard, itemStatus: .readyToPlay)
        #expect(vm.streamError == nil)

        // itemStatus == .failed のときだけ streamError を立てて player を止める
        vm.handleItemFailure(URLError(.cannotLoadFromNetwork), generation: gen, itemKind: .standard, itemStatus: .failed)
        #expect(vm.streamError != nil)
        #expect(vm.player?.rate == 0)
    }

    @MainActor
    @Test func toggleAudioOnlyPreservesPausedStateAndPlaybackRate() async throws {
        let savedAudioOnly = UserDefaults.standard.object(forKey: "isAudioOnly")
        let savedRate = UserDefaults.standard.object(forKey: "playbackRate")
        defer {
            if let savedAudioOnly { UserDefaults.standard.set(savedAudioOnly, forKey: "isAudioOnly") } else { UserDefaults.standard.removeObject(forKey: "isAudioOnly") }
            if let savedRate { UserDefaults.standard.set(savedRate, forKey: "playbackRate") } else { UserDefaults.standard.removeObject(forKey: "playbackRate") }
        }
        UserDefaults.standard.set(false, forKey: "isAudioOnly")
        UserDefaults.standard.set(Float(1.5), forKey: "playbackRate")

        let masterURL = URL(string: "https://192.0.2.1/master.m3u8")!
        let audioURL = "https://192.0.2.1/audio234.m3u8"
        let master = HLSMasterPlaylist(text: """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES,URI="\(audioURL)"
        """)

        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "切替テスト", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            hlsMasterFetcher: { _, _ in master }
        )
        defer { vm.cleanup() }

        let ctx = try makeInMemoryContext()
        await vm.load(videoID: "vid2", modelContext: ctx)
        try? await Task.sleep(for: .milliseconds(30))

        // 一時停止状態で音声のみへ切り替え → 一時停止のまま & playbackRate 保持
        vm.player?.pause()
        vm.toggleAudioOnly()
        try? await Task.sleep(for: .milliseconds(30))

        #expect(vm.isAudioOnly)
        #expect(vm.playbackRate == 1.5)
        #expect(vm.player?.rate == 0)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url.absoluteString == audioURL)
    }
}
