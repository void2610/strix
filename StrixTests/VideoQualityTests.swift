//
//  VideoQualityTests.swift
//  StrixTests
//

import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import Strix

// MARK: - 画質解析・フォールバック・フィルタ済み M3U8 ユニットテスト (#51)

struct VideoQualityParserTests {

    /// 9bZkp7q19f0 相当: avc1 144p〜1080p、同一解像度の 1fps 高ビットレート罠、240p の 233/234 混在、vp09 混在
    private let sample9bZkp7q19f0 = """
    #EXTM3U\r
    #EXT-X-INDEPENDENT-SEGMENTS\r
    #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="English, Auto",URI="subs/en.vtt"\r
    #EXT-X-MEDIA:URI="audio/233.m3u8",TYPE=AUDIO,GROUP-ID="233",NAME="Default",DEFAULT=YES,AUTOSELECT=YES\r
    #EXT-X-MEDIA:URI="audio/234.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES,AUTOSELECT=YES\r
    #EXT-X-STREAM-INF:BANDWIDTH=192262,CODECS="avc1.4D400C,mp4a.40.5",RESOLUTION=256x144,FRAME-RATE=24,AUDIO="233"\r
    video/144.m3u8\r
    #EXT-X-STREAM-INF:BANDWIDTH=349137,CODECS="avc1.4D4015,mp4a.40.5",RESOLUTION=426x240,FRAME-RATE=24,AUDIO="233"\r
    video/240_low_audio.m3u8\r
    #EXT-X-STREAM-INF:BANDWIDTH=433698,CODECS="avc1.4D4015,mp4a.40.2",RESOLUTION=426x240,FRAME-RATE=24,AUDIO="234"\r
    video/240_high_audio.m3u8\r
    #EXT-X-STREAM-INF:BANDWIDTH=796314,CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=640x360,FRAME-RATE=24,AUDIO="234"\r
    video/360.m3u8\r
    #EXT-X-STREAM-INF:BANDWIDTH=1266518,CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=854x480,FRAME-RATE=24,AUDIO="234"\r
    video/480.m3u8\r
    #EXT-X-STREAM-INF:BANDWIDTH=3672571,CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=1,AUDIO="234"\r
    video/720_1fps.m3u8\r
    #EXT-X-STREAM-INF:BANDWIDTH=2378462,CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=24,AUDIO="234"\r
    video/720_24fps.m3u8\r
    #EXT-X-STREAM-INF:BANDWIDTH=4831344,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1920x1080,FRAME-RATE=24,AUDIO="234"\r
    video/1080_avc1.m3u8\r
    #EXT-X-STREAM-INF:BANDWIDTH=5801644,CODECS="vp09.00.40.08,mp4a.40.2",RESOLUTION=1920x1080,FRAME-RATE=24,AUDIO="234"\r
    video/1080_vp09.m3u8\r
    #EXT-X-STREAM-INF:BANDWIDTH=9000000,CODECS="vp09.00.50.08,mp4a.40.2",RESOLUTION=2560x1440,FRAME-RATE=60,AUDIO="234"\r
    video/1440_vp09.m3u8\r
    #EXT-X-STREAM-INF:BANDWIDTH=18000000,CODECS="vp09.00.51.08,mp4a.40.2",RESOLUTION=3840x2160,FRAME-RATE=60,AUDIO="234"\r
    video/2160_vp09.m3u8\r
    """

    @Test func parses9bZkp7q19f0AndExcludesVP09AndPicksBestRepresentatives() {
        let base = URL(string: "https://manifest.example.com/hls/master.m3u8")!
        let master = HLSMasterPlaylist(text: sample9bZkp7q19f0, baseURL: base)

        #expect(master.availableQualities == [.p1080, .p720, .p480, .p360, .p240, .p144])

        let reps = master.representativeVariantsByQuality
        // 240p は高音質音声（AUDIO="234" / mp4a.40.2）側を選ぶ
        #expect(reps[.p240]?.uri.absoluteString == "https://manifest.example.com/hls/video/240_high_audio.m3u8")
        // 720p は帯域が低くても 24fps > 1fps を優先する
        #expect(reps[.p720]?.uri.absoluteString == "https://manifest.example.com/hls/video/720_24fps.m3u8")
        // 1080p は vp09 を除外し avc1 を選ぶ
        #expect(reps[.p1080]?.uri.absoluteString == "https://manifest.example.com/hls/video/1080_avc1.m3u8")
    }

    @Test func parsesLowResVideoAndVerticalVideoByShortSide() {
        // jNQXAC9IVRw 相当（240p まで）
        let lowResM3U8 = """
        #EXTM3U
        #EXT-X-MEDIA:URI="https://example.com/a233.m3u8",TYPE=AUDIO,GROUP-ID="233",NAME="Default",DEFAULT=YES
        #EXT-X-STREAM-INF:BANDWIDTH=120000,CODECS="avc1.4D400C,mp4a.40.5",RESOLUTION=192x144,FRAME-RATE=15,AUDIO="233"
        https://example.com/144.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=260000,CODECS="avc1.4D4015,mp4a.40.5",RESOLUTION=320x240,FRAME-RATE=15,AUDIO="233"
        https://example.com/240.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=280000,CODECS="vp09.00.20.08,mp4a.40.5",RESOLUTION=320x240,FRAME-RATE=15,AUDIO="233"
        https://example.com/240_vp9.m3u8
        """
        let lowMaster = HLSMasterPlaylist(text: lowResM3U8)
        #expect(lowMaster.availableQualities == [.p240, .p144])

        // 縦動画（720x1280）は短辺 720 で 720p 扱い
        let verticalM3U8 = """
        #EXTM3U
        #EXT-X-MEDIA:URI="https://example.com/a234.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES
        #EXT-X-STREAM-INF:BANDWIDTH=2000000,CODECS="avc1.640020,mp4a.40.2",RESOLUTION=720x1280,FRAME-RATE=30,AUDIO="234"
        https://example.com/v720.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=4000000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1080x1920,FRAME-RATE=60,AUDIO="234"
        https://example.com/v1080.m3u8
        """
        let verticalMaster = HLSMasterPlaylist(text: verticalM3U8)
        #expect(verticalMaster.availableQualities == [.p1080, .p720])
    }

    @Test func resolveQualityFollowsLowerOrEqualThenMinimumFallbackRule() {
        // 1080p 指定で [144p, 240p] → 240p
        #expect(HLSMasterPlaylist.resolveQuality(requested: .p1080, available: [.p144, .p240]) == .p240)
        // 720p 指定で [360p, 480p, 1080p] → 480p
        #expect(HLSMasterPlaylist.resolveQuality(requested: .p720, available: [.p360, .p480, .p1080]) == .p480)
        // 144p 指定で [360p, 720p] → 360p
        #expect(HLSMasterPlaylist.resolveQuality(requested: .p144, available: [.p360, .p720]) == .p360)
        // 完全一致
        #expect(HLSMasterPlaylist.resolveQuality(requested: .p720, available: [.p360, .p720, .p1080]) == .p720)
        // 自動・空候補は nil
        #expect(HLSMasterPlaylist.resolveQuality(requested: .auto, available: [.p360, .p720]) == nil)
        #expect(HLSMasterPlaylist.resolveQuality(requested: .p720, available: []) == nil)
    }

    @Test func filteredMasterContainsOnlyChosenVariantAndMatchingMedia() throws {
        let base = URL(string: "https://manifest.example.com/hls/master.m3u8")!
        let master = HLSMasterPlaylist(text: sample9bZkp7q19f0, baseURL: base)
        let variant360 = try #require(master.representativeVariantsByQuality[.p360])

        let filtered = master.filteredMasterPlaylist(for: variant360)
        let reparsed = HLSMasterPlaylist(text: filtered)

        #expect(reparsed.variants.count == 1)
        #expect(reparsed.variants.first?.quality == .p360)
        #expect(reparsed.variants.first?.uri.absoluteString == "https://manifest.example.com/hls/video/360.m3u8")

        // 対応する AUDIO GROUP-ID="234" のみ残る（233 や未参照の SUBTITLES は含まれない）
        #expect(reparsed.mediaTracks.count == 1)
        #expect(reparsed.mediaTracks.first?.type == "AUDIO")
        #expect(reparsed.mediaTracks.first?.groupId == "234")
        #expect(reparsed.mediaTracks.first?.uri?.absoluteString == "https://manifest.example.com/hls/audio/234.m3u8")
    }
}

// MARK: - PlayerViewModel 画質設定・切替・フォールバック ユニットテスト (#51)

@MainActor
struct PlayerViewModelVideoQualityTests {

    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "strix.test.quality.\(UUID().uuidString)"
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

    private var sampleMaster: HLSMasterPlaylist {
        HLSMasterPlaylist(text: """
        #EXTM3U
        #EXT-X-MEDIA:URI="https://example.com/a234.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES
        #EXT-X-STREAM-INF:BANDWIDTH=800000,CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=640x360,FRAME-RATE=24,AUDIO="234"
        https://example.com/360.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=24,AUDIO="234"
        https://example.com/720.m3u8
        """)
    }

    @Test func autoQualityUsesDirectStreamURLAndMenuSwitchPersistsAsDefault() async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.defaultVideoQuality == .auto)

        let masterURL = URL(string: "https://example.com/master.m3u8")!
        let master = sampleMaster
        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "画質テスト", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in master }
        )
        defer { vm.cleanup() }

        let ctx = try makeInMemoryContext()
        await vm.load(videoID: "vid1", modelContext: ctx)
        try? await Task.sleep(for: .milliseconds(30))

        // 既定は自動で AVPlayerItem(url:) をそのまま使う
        #expect(vm.appliedVideoQuality == .auto)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url == masterURL)
        #expect(vm.canSelectVideoQuality)

        // メニューから 720p へ変更 → 設定の既定画質も 720p になり、設定画面と食い違わない
        vm.selectVideoQuality(.p720)
        #expect(vm.appliedVideoQuality == .p720)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url.scheme == HLSFilteredMasterLoader.scheme)
        #expect(settings.defaultVideoQuality == .p720)

        // 次の動画も最後に選んだ 720p で開始する
        await vm.load(videoID: "vid2", modelContext: ctx)
        #expect(vm.selectedVideoQuality == .p720)
        #expect(vm.appliedVideoQuality == .p720)
    }

    @Test func selectingAutoAfter144pDefaultAppliesToNextVideo() async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.defaultVideoQuality = .p144

        let masterURL = URL(string: "https://example.com/master.m3u8")!
        let master = HLSMasterPlaylist(text: """
        #EXTM3U
        #EXT-X-MEDIA:URI="https://example.com/a234.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES
        #EXT-X-STREAM-INF:BANDWIDTH=200000,CODECS="avc1.4D400C,mp4a.40.5",RESOLUTION=256x144,FRAME-RATE=24,AUDIO="234"
        https://example.com/144.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=24,AUDIO="234"
        https://example.com/720.m3u8
        """)
        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "自動画質テスト", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in master }
        )
        defer { vm.cleanup() }

        let ctx = try makeInMemoryContext()
        await vm.load(videoID: "vid144", modelContext: ctx)
        #expect(vm.selectedVideoQuality == .p144)
        #expect(vm.appliedVideoQuality == .p144)

        // メニューで自動にしたら、設定の既定画質も自動になる
        vm.selectVideoQuality(.auto)
        #expect(vm.selectedVideoQuality == .auto)
        #expect(vm.appliedVideoQuality == .auto)
        #expect(settings.defaultVideoQuality == .auto)
        #expect(vm.player?.currentItem?.preferredPeakBitRate == 0)

        // 次の動画で 144p 固定に戻らない
        await vm.load(videoID: "vidNext", modelContext: ctx)
        #expect(vm.selectedVideoQuality == .auto)
        #expect(vm.appliedVideoQuality == .auto)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url == masterURL)
        #expect(vm.player?.currentItem?.preferredPeakBitRate == 0)
    }

    @Test func fixedQualityFailureFallsBackToAutoAndUpdatesMenuState() async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.defaultVideoQuality = .p360

        let masterURL = URL(string: "https://example.com/master.m3u8")!
        let master = sampleMaster
        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "失敗フォールバック", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in master }
        )
        defer { vm.cleanup() }

        let ctx = try makeInMemoryContext()
        await vm.load(videoID: "vidFail", modelContext: ctx)
        #expect(vm.appliedVideoQuality == .p360)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url.scheme == HLSFilteredMasterLoader.scheme)

        // 固定画質アイテムが失敗 → 自動画質（通常 HLS）へ戻して streamError は nil、メニュー状態も自動に揃う
        let gen = vm.itemGeneration
        vm.handleItemFailure(URLError(.cannotDecodeContentData), generation: gen, itemKind: .fixedQuality(.p360))

        #expect(vm.streamError == nil)
        #expect(vm.selectedVideoQuality == .auto)
        #expect(vm.appliedVideoQuality == .auto)
        #expect((vm.player?.currentItem?.asset as? AVURLAsset)?.url == masterURL)
        // 一時的なフォールバックでは設定画面の既定値を書き換えない
        #expect(settings.defaultVideoQuality == .p360)

        // 次の動画では既定の 360p で開始し直す
        await vm.load(videoID: "vidAfterFallback", modelContext: ctx)
        #expect(vm.selectedVideoQuality == .p360)
        #expect(vm.appliedVideoQuality == .p360)
        #expect(settings.defaultVideoQuality == .p360)
    }

    @Test func qualityMenuIsHiddenForAudioOnlyLocalAndNonHLS() async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let ctx = try makeInMemoryContext()
        let master = sampleMaster

        // 非 HLS（progressive mp4）
        let progressiveURL = URL(string: "https://example.com/video.mp4")!
        let vmProg = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: progressiveURL, title: "MP4", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in master }
        )
        defer { vmProg.cleanup() }
        await vmProg.load(videoID: "prog", modelContext: ctx)
        #expect(!vmProg.canSelectVideoQuality)

        // ローカル保存済み
        let fileURL = URL(fileURLWithPath: "/tmp/local-test.mp4")
        let vmLocal = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: fileURL, title: "Local", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in master }
        )
        defer { vmLocal.cleanup() }
        await vmLocal.load(videoID: "local", modelContext: ctx)
        #expect(!vmLocal.canSelectVideoQuality)

        // 音声のみモード
        settings.isAudioOnly = true
        let hlsURL = URL(string: "https://example.com/master.m3u8")!
        let vmAudio = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: hlsURL, title: "Audio", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in master }
        )
        defer { vmAudio.cleanup() }
        await vmAudio.load(videoID: "audio", modelContext: ctx)
        #expect(!vmAudio.canSelectVideoQuality)
    }

    @Test func qualitySelectionSurvivesAudioOnlyLocalAndNonHLSVideos() async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.defaultVideoQuality = .p720

        let masterURL = URL(string: "https://example.com/master.m3u8")!
        let progressiveURL = URL(string: "https://example.com/video.mp4")!
        let fileURL = URL(fileURLWithPath: "/tmp/local-test.mp4")
        let masterWithoutAudio = HLSMasterPlaylist(text: """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=24
        https://example.com/720.m3u8
        """)
        var masterToReturn = sampleMaster
        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { videoID in
                let streamURL: URL
                switch videoID {
                case "mp4": streamURL = progressiveURL
                case "local": streamURL = fileURL
                default: streamURL = masterURL
                }
                return VideoInfo(streamURL: streamURL, title: "画質保持テスト", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in masterToReturn }
        )
        defer { vm.cleanup() }
        let ctx = try makeInMemoryContext()

        await vm.load(videoID: "hls1", modelContext: ctx)
        #expect(vm.appliedVideoQuality == .p720)

        // 非 HLS ではメニューが出ず、選択は失われない
        await vm.load(videoID: "mp4", modelContext: ctx)
        #expect(!vm.canSelectVideoQuality)
        #expect(vm.selectedVideoQuality == .p720)
        #expect(vm.appliedVideoQuality == .auto)
        vm.selectVideoQuality(.auto)
        #expect(vm.selectedVideoQuality == .p720)
        #expect(settings.defaultVideoQuality == .p720)

        // 保存済みローカルでも同じ
        await vm.load(videoID: "local", modelContext: ctx)
        #expect(!vm.canSelectVideoQuality)
        #expect(vm.selectedVideoQuality == .p720)
        #expect(vm.appliedVideoQuality == .auto)
        vm.selectVideoQuality(.auto)
        #expect(settings.defaultVideoQuality == .p720)

        // 音声のみ（音声専用プレイリスト無しで上限付きフォールバック）でも選択は残る
        masterToReturn = masterWithoutAudio
        settings.isAudioOnly = true
        await vm.load(videoID: "audio", modelContext: ctx)
        #expect(!vm.canSelectVideoQuality)
        #expect(vm.selectedVideoQuality == .p720)
        #expect(vm.appliedVideoQuality == .auto)
        #expect(vm.player?.currentItem?.preferredPeakBitRate == 300_000)
        vm.selectVideoQuality(.auto)
        #expect(settings.defaultVideoQuality == .p720)

        // 音声のみを解除すると 720p に戻り、ビットレート上限は残らない
        vm.toggleAudioOnly()
        #expect(!vm.isAudioOnly)
        #expect(vm.selectedVideoQuality == .p720)
        #expect(vm.appliedVideoQuality == .p720)
        #expect(vm.player?.currentItem?.preferredPeakBitRate == 0)

        // 次の HLS 動画も 720p で開始する
        masterToReturn = sampleMaster
        await vm.load(videoID: "hls2", modelContext: ctx)
        #expect(vm.selectedVideoQuality == .p720)
        #expect(vm.appliedVideoQuality == .p720)
    }

    @Test func appSettingsInstancesSyncDefaultVideoQualityThroughDefaults() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let first = AppSettings(defaults: defaults)
        first.defaultVideoQuality = .p144

        let second = AppSettings(defaults: defaults)
        #expect(second.defaultVideoQuality == .p144)

        // 自動（rawValue 0）へ戻しても古い 144p に戻らない
        first.defaultVideoQuality = .auto
        #expect(defaults.integer(forKey: AppSettings.Keys.defaultVideoQuality) == VideoQuality.auto.rawValue)
        second.syncFromDefaults()
        #expect(second.defaultVideoQuality == .auto)
        #expect(AppSettings(defaults: defaults).defaultVideoQuality == .auto)

        second.defaultVideoQuality = .p360
        first.syncFromDefaults()
        #expect(first.defaultVideoQuality == .p360)
    }

    // MARK: R2: 固定画質切替後に currentTime == 0 で失敗しても切替前位置を維持

    @Test func fixedQualityFallbackPreservesSwitchPositionWhenFailedItemCurrentTimeIsZero() async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.defaultVideoQuality = .p360

        let masterURL = URL(string: "https://example.invalid/master.m3u8")!
        let master = sampleMaster
        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "画質位置保持", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, _ in master },
            prefetchRetryDelay: .zero
        )
        defer { vm.cleanup() }

        let ctx = try makeInMemoryContext()
        await vm.load(videoID: "vidPos", modelContext: ctx)

        // 72 秒へ移動した直後に 720p へ切り替え、新アイテムが currentTime == 0 のまま失敗するケース
        vm.seek(to: 72.0)
        vm.selectVideoQuality(.p720)
        #expect(vm.lastRequestedSeekSeconds == 72.0)

        let gen = vm.itemGeneration
        vm.handleItemFailure(URLError(.cannotDecodeContentData), generation: gen, itemKind: .fixedQuality(.p720))

        #expect(vm.streamError == nil)
        #expect(vm.appliedVideoQuality == .auto)
        #expect(vm.lastRequestedSeekSeconds == 72.0)
        #expect(vm.pendingSeekTime?.seconds == 72.0)
    }

    // MARK: R5: 自動画質でも元の音声を選ぶためマスターを 4 秒で同期取得し、失敗時は 15 秒で 1 回再取得

    @Test func autoQualityFetchesMasterBlockingAndRetriesOnceOnFailure() async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.defaultVideoQuality = .auto

        let masterURL = URL(string: "https://example.com/master.m3u8")!
        let master = sampleMaster
        var recordedTimeouts: [TimeInterval] = []
        var attempts = 0

        let vm = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "自動先読みリトライ", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, timeout in
                recordedTimeouts.append(timeout)
                attempts += 1
                return attempts == 1 ? nil : master
            },
            prefetchRetryDelay: .zero
        )
        defer { vm.cleanup() }

        let ctx = try makeInMemoryContext()
        await vm.load(videoID: "vidPrefetch", modelContext: ctx)
        try? await Task.sleep(for: .milliseconds(50))

        #expect(attempts == 2)
        #expect(recordedTimeouts == [4.0, 15.0])
        #expect(vm.hlsMasterPlaylist != nil)
        #expect(vm.canSelectVideoQuality)

        // 固定画質指定時は短いタイムアウト（4 秒）で同期取得する
        var blockingTimeouts: [TimeInterval] = []
        settings.defaultVideoQuality = .p360
        let vmFixed = PlayerViewModel(
            youtubeClient: YouTubeClient(fetchVideo: { _ in
                VideoInfo(streamURL: masterURL, title: "固定同期取得", thumbnailURL: "", channelId: nil, channelName: nil, channelAvatarURL: nil)
            }),
            contentClient: .mock(),
            settings: settings,
            hlsMasterFetcher: { _, timeout in
                blockingTimeouts.append(timeout)
                return master
            }
        )
        defer { vmFixed.cleanup() }

        await vmFixed.load(videoID: "vidBlocking", modelContext: ctx)
        #expect(blockingTimeouts == [4.0])
    }
}

// MARK: - 実動画の無音結合テスト（360p / 720p 固定の readyToPlay & presentationSize 検証） (#51)

@Suite(.serialized)
struct VideoQualityIntegrationTests {

    @MainActor
    @Test func fixed360pAnd720pBecomeReadyToPlayWithExactPresentationSize() async throws {
        let info = try await YouTubeClient.live.fetchVideo("9bZkp7q19f0")
        let master = try #require(await HLSMasterPlaylist.fetch(from: info.streamURL))
        let vm = PlayerViewModel(youtubeClient: .live, contentClient: .mock())

        let expectations: [(VideoQuality, CGSize)] = [
            (.p360, CGSize(width: 640, height: 360)),
            (.p720, CGSize(width: 1280, height: 720)),
        ]

        for (quality, expectedSize) in expectations {
            let item = vm.makePlayerItem(info: info, audioOnly: false, quality: quality, hlsMaster: master)
            let player = AVPlayer(playerItem: item) // 無音: play() は呼ばない
            defer { player.replaceCurrentItem(with: nil) }

            let deadline = ContinuousClock.now + .seconds(15)
            while (item.status == .unknown || (item.status == .readyToPlay && item.presentationSize == .zero))
                && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }

            #expect(item.status == .readyToPlay, "[\(quality.displayName)] status=\(item.status.rawValue) error=\(String(describing: item.error))")
            #expect(item.error == nil)
            #expect(item.presentationSize == expectedSize, "[\(quality.displayName)] size=\(item.presentationSize) expected=\(expectedSize)")
        }
    }
}
