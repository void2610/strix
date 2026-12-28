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

        let masterURL = URL(string: "https://example.com/master.m3u8")!
        let audioURL = "https://example.com/audio234.m3u8"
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
            hlsMasterFetcher: { _ in master }
        )
        defer { vm.cleanup() }

        let ctx = try makeInMemoryContext()
        await vm.load(videoID: "vid1", modelContext: ctx)

        // 最初は音声専用プレイリストを直接再生
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url.absoluteString == audioURL)
        #expect(vm.streamError == nil)

        // 1 回目の失敗: 通常 HLS（低ビットレート上限）へフォールバックし、streamError はまだ nil
        let audioGen = vm.itemGeneration
        vm.handleItemFailure(URLError(.cannotLoadFromNetwork), generation: audioGen, isAudioOnlyPlaylist: true)

        #expect(vm.streamError == nil)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url == masterURL)
        #expect(vm.player?.currentItem?.preferredPeakBitRate == 300_000)

        // 古い世代の遅延失敗は無視されること
        vm.handleItemFailure(URLError(.timedOut), generation: audioGen, isAudioOnlyPlaylist: true)
        #expect(vm.streamError == nil)

        // フォールバック先も失敗したら streamError が設定される
        let fallbackGen = vm.itemGeneration
        vm.handleItemFailure(URLError(.badServerResponse), generation: fallbackGen, isAudioOnlyPlaylist: false)
        #expect(vm.streamError != nil)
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

        let masterURL = URL(string: "https://example.com/master.m3u8")!
        let audioURL = "https://example.com/audio234.m3u8"
        let master = HLSMasterPlaylist(text: """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES,URI="\(audioURL)"
        """)

        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "切替テスト", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            hlsMasterFetcher: { _ in master }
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
