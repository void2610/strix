//
//  NowPlayingManager.swift
//  Strix
//
//  Created by Shuya Izumi on 2026/04/08.
//

import AVFoundation
import MediaPlayer
import Nuke
import UIKit

/// `UIApplication.beginBackgroundTask` の安全なラッパー。
/// 期限切れハンドラと明示終了・解放のいずれが先に走っても、必ず 1 回だけ `endBackgroundTask` を呼ぶ。
@MainActor
final class BackgroundTaskToken {
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private var isEnded = false
    private let endHandler: @MainActor (UIBackgroundTaskIdentifier) -> Void

    init(
        name: String,
        begin: (_ name: String, _ expiration: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier = { name, expiration in
            UIApplication.shared.beginBackgroundTask(withName: name) {
                MainActor.assumeIsolated {
                    expiration()
                }
            }
        },
        end: @escaping @MainActor (UIBackgroundTaskIdentifier) -> Void = { id in
            UIApplication.shared.endBackgroundTask(id)
        }
    ) {
        self.endHandler = end
        let id = begin(name) { [weak self] in
            self?.end()
        }
        if isEnded {
            if id != .invalid { end(id) }
        } else {
            identifier = id
        }
    }

    func end() {
        guard !isEnded else { return }
        isEnded = true
        let id = identifier
        identifier = .invalid
        if id != .invalid {
            endHandler(id)
        }
    }

    deinit {
        let id = identifier
        let alreadyEnded = isEnded
        let endHandler = endHandler
        if !alreadyEnded, id != .invalid {
            Task { @MainActor in
                endHandler(id)
            }
        }
    }
}

/// コントロールセンター・ロック画面・ダイナミックアイランドの Now Playing 情報と
/// リモートコマンド（再生/一時停止/シーク）を管理するマネージャ。
@MainActor
final class NowPlayingManager {
    static let shared = NowPlayingManager()

    /// 現在コントロール対象の AVPlayer（strong で保持し、次の start() 呼び出しまで確実に停止できるようにする）
    private var player: AVPlayer?
    /// 再生位置の定期更新タスク
    private var positionUpdateTask: Task<Void, Never>?
    /// サムネイル取得タスク（曲切替・stop 時にキャンセルする）
    private var artworkTask: Task<Void, Never>?
    /// バックグラウンドでのサムネイル取得を守るタスク
    private var artworkBackgroundTask: BackgroundTaskToken?
    /// 曲切替ごとに増やす世代番号。古い曲の画像取得結果を捨てるために使う
    private var generation = 0
    /// 位置更新と画像更新が共通で読み書きする単一の Now Playing 辞書
    private(set) var currentInfo: [String: Any] = [:]

    private let registerSystemObservers: Bool
    private let nowPlayingInfoSink: @MainActor ([String: Any]?) -> Void
    private let cachedArtworkProvider: @MainActor (URL) -> UIImage?
    private let artworkFetcher: @MainActor (URL) async throws -> UIImage
    private let artworkRetryDelay: Duration
    private let positionUpdateInterval: Duration
    private let makeBackgroundTask: @MainActor (String) -> BackgroundTaskToken

    init(
        registerSystemObservers: Bool = true,
        nowPlayingInfoSink: @escaping @MainActor ([String: Any]?) -> Void = { MPNowPlayingInfoCenter.default().nowPlayingInfo = $0 },
        cachedArtworkProvider: @escaping @MainActor (URL) -> UIImage? = { url in
            ImagePipeline.shared.cache.cachedImage(for: ImageRequest(url: url))?.image
        },
        artworkFetcher: @escaping @MainActor (URL) async throws -> UIImage = { url in
            try await ImagePipeline.shared.image(for: url)
        },
        artworkRetryDelay: Duration = .milliseconds(300),
        positionUpdateInterval: Duration = .milliseconds(500),
        makeBackgroundTask: @escaping @MainActor (String) -> BackgroundTaskToken = { name in
            BackgroundTaskToken(name: name)
        }
    ) {
        self.registerSystemObservers = registerSystemObservers
        self.nowPlayingInfoSink = nowPlayingInfoSink
        self.cachedArtworkProvider = cachedArtworkProvider
        self.artworkFetcher = artworkFetcher
        self.artworkRetryDelay = artworkRetryDelay
        self.positionUpdateInterval = positionUpdateInterval
        self.makeBackgroundTask = makeBackgroundTask

        if registerSystemObservers {
            setupRemoteCommands()
            setupAudioSessionObservers()
        }
    }

    // MARK: - 外部インターフェース

    /// 動画の再生開始時に呼ぶ。Now Playing 情報を設定してリモートコマンドを有効化する。
    func start(player: AVPlayer, title: String, artist: String? = nil, thumbnailURL: String) {
        // 前の動画が再生中の場合は停止して同時再生を防ぐ
        if self.player !== player {
            self.player?.pause()
        }
        self.player = player
        generation += 1
        let expectedGeneration = generation
        artworkTask?.cancel()
        artworkTask = nil
        artworkBackgroundTask?.end()
        artworkBackgroundTask = nil

        if registerSystemObservers {
            activateAudioSession()
        }
        updateNowPlayingInfo(
            title: title,
            artist: artist,
            thumbnailURL: thumbnailURL,
            generation: expectedGeneration
        )
        startPositionUpdates()
    }

    /// 動画停止・画面離脱時に呼ぶ。Now Playing 情報とタスクをクリアする。
    /// player 参照は nil にしない。次の start() が呼ばれるまで strong 参照を保持することで、
    /// PiP 中に onDisappear → stop() で参照が失われても start(new) で旧プレイヤーを確実に停止できる。
    func stop() {
        generation += 1
        positionUpdateTask?.cancel()
        positionUpdateTask = nil
        artworkTask?.cancel()
        artworkTask = nil
        artworkBackgroundTask?.end()
        artworkBackgroundTask = nil
        currentInfo = [:]
        nowPlayingInfoSink(nil)
    }

    /// 単一の `currentInfo` を更新して再生位置・再生速度・長さを反映する。
    /// アートワークやタイトル、アーティスト名を消さずに更新する。
    func refreshPlaybackPosition() {
        guard let player, !currentInfo.isEmpty else { return }
        let elapsed = CMTimeGetSeconds(player.currentTime())
        if elapsed.isFinite {
            currentInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        }
        currentInfo[MPNowPlayingInfoPropertyPlaybackRate] = player.rate
        // HLS は再生開始直後に duration が不明なため、取得できたタイミングで設定する
        // duration が未設定だとロック画面のシークバーが非アクティブになる
        if currentInfo[MPMediaItemPropertyPlaybackDuration] == nil,
           let duration = player.currentItem?.duration,
           duration.isNumeric {
            currentInfo[MPMediaItemPropertyPlaybackDuration] = CMTimeGetSeconds(duration)
        }
        publishNowPlayingInfo()
    }

    // MARK: - AVAudioSession

    private func activateAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            strixLog(" AVAudioSession アクティブ化失敗: \(error)")
        }
    }

    /// AVAudioSession の割り込み・ルート変更通知を登録する
    private func setupAudioSessionObservers() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                self?.handleAudioInterruption(notification)
            }
        }

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                self?.handleRouteChange(notification)
            }
        }
    }

    /// 割り込み（電話・他アプリ音声など）への対処
    private func handleAudioInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

        switch type {
        case .began:
            // 割り込み開始: プレイヤーは自動停止するため何もしない
            strixLog(" AVAudioSession 割り込み開始")

        case .ended:
            // 割り込み終了: セッションを再アクティブ化して再生を再開する
            let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
            strixLog(" AVAudioSession 割り込み終了 (shouldResume: \(options.contains(.shouldResume)))")
            activateAudioSession()
            if options.contains(.shouldResume) {
                player?.play()
            }

        @unknown default:
            break
        }
    }

    /// ヘッドフォン抜き差しなどのルート変更への対処
    private func handleRouteChange(_ notification: Notification) {
        guard let info = notification.userInfo,
              let reasonValue = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else { return }

        // イヤフォン・ヘッドフォンが抜かれたときは停止（標準的な動作）
        if reason == .oldDeviceUnavailable {
            strixLog(" オーディオルート変更: 出力デバイス切断 → 再生停止")
            player?.pause()
        }
    }

    // MARK: - Now Playing 情報

    private func updateNowPlayingInfo(
        title: String,
        artist: String?,
        thumbnailURL: String,
        generation expectedGeneration: Int
    ) {
        // 前の曲のジャケットを引き継がないよう新しい辞書を作る
        var info: [String: Any] = [
            MPMediaItemPropertyTitle:             title,
            MPMediaItemPropertyMediaType:         MPMediaType.anyVideo.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
            MPNowPlayingInfoPropertyPlaybackRate: player?.rate ?? 0,
        ]
        if let artist, !artist.isEmpty {
            info[MPMediaItemPropertyArtist] = artist
        }

        // 再生時間・現在位置
        if let duration = player?.currentItem?.duration, duration.isNumeric {
            info[MPMediaItemPropertyPlaybackDuration] = CMTimeGetSeconds(duration)
        }
        if let current = player?.currentTime() {
            let seconds = CMTimeGetSeconds(current)
            if seconds.isFinite {
                info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = seconds
            }
        }

        let url = URL(string: thumbnailURL)
        // キャッシュから同期で取れるなら題名と同時にジャケットを入れる
        if let url, let cachedImage = cachedArtworkProvider(url) {
            info[MPMediaItemPropertyArtwork] = Self.makeArtwork(from: cachedImage)
            currentInfo = info
            publishNowPlayingInfo()
            return
        }

        currentInfo = info
        publishNowPlayingInfo()

        // 未取得のサムネイルはバックグラウンドタスクで保護しつつ非同期取得する（失敗時は 1 回だけリトライ）
        guard let url else { return }
        let bgTask = makeBackgroundTask("Strix.NowPlayingArtwork")
        artworkBackgroundTask = bgTask
        artworkTask = Task { [weak self] in
            defer {
                bgTask.end()
                if let self, self.artworkBackgroundTask === bgTask {
                    self.artworkBackgroundTask = nil
                }
            }
            var fetchedImage: UIImage?
            for attempt in 0..<2 {
                guard !Task.isCancelled, let self, self.generation == expectedGeneration else { return }
                do {
                    fetchedImage = try await self.artworkFetcher(url)
                    break
                } catch {
                    guard !Task.isCancelled, self.generation == expectedGeneration else { return }
                    if attempt == 0 {
                        strixLog("NowPlaying アートワーク取得失敗、1 回再試行: \(error.localizedDescription)")
                        if self.artworkRetryDelay > .zero {
                            try? await Task.sleep(for: self.artworkRetryDelay)
                        }
                    } else {
                        strixLog("NowPlaying アートワーク取得失敗: \(error.localizedDescription)")
                    }
                }
            }
            guard !Task.isCancelled,
                  let self,
                  self.generation == expectedGeneration,
                  let uiImage = fetchedImage else { return }
            self.currentInfo[MPMediaItemPropertyArtwork] = Self.makeArtwork(from: uiImage)
            self.publishNowPlayingInfo()
        }
    }

    private func publishNowPlayingInfo() {
        nowPlayingInfoSink(currentInfo)
    }

    private static func makeArtwork(from image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    /// 再生位置を 0.5 秒ごとに更新する
    private func startPositionUpdates() {
        positionUpdateTask?.cancel()
        let interval = positionUpdateInterval
        positionUpdateTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self, self.player != nil else { break }
                self.refreshPlaybackPosition()
            }
        }
    }

    // MARK: - リモートコマンド（コントロールセンター・ヘッドフォンボタン等）

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        // 再生: セッションを再アクティブ化してから play()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            self?.activateAudioSession()
            self?.player?.play()
            return .success
        }

        // 一時停止
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            self?.player?.pause()
            return .success
        }

        // トグル再生/一時停止
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let player = self?.player else { return .commandFailed }
            if player.rate == 0 {
                self?.activateAudioSession()
                player.play()
            } else {
                player.pause()
            }
            return .success
        }

        // 15秒スキップ
        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.addTarget { [weak self] event in
            guard let player = self?.player,
                  let e = event as? MPSkipIntervalCommandEvent else { return .commandFailed }
            let newTime = CMTimeAdd(player.currentTime(), CMTimeMakeWithSeconds(e.interval, preferredTimescale: 1))
            player.seek(to: newTime)
            return .success
        }

        // 15秒戻し
        center.skipBackwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.addTarget { [weak self] event in
            guard let player = self?.player,
                  let e = event as? MPSkipIntervalCommandEvent else { return .commandFailed }
            let newTime = CMTimeSubtract(player.currentTime(), CMTimeMakeWithSeconds(e.interval, preferredTimescale: 1))
            player.seek(to: newTime)
            return .success
        }

        // シークバー操作
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let player = self?.player,
                  let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            player.seek(to: CMTimeMakeWithSeconds(e.positionTime, preferredTimescale: 1))
            return .success
        }
    }
}
