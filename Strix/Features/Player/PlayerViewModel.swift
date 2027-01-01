//
//  PlayerViewModel.swift
//  Strix
//
//  Created by Shuya Izumi on 2026/04/08.
//

import Foundation
import AVFoundation
import SwiftData

@Observable
final class PlayerViewModel {
    var player: AVPlayer?
    var videoInfo: VideoInfo?
    var relatedVideos: [VideoItem] = []
    var isLoadingStream = true
    var isLoadingRelated = true
    var streamError: Error?
    /// YouTube のボット検出エラーかどうか
    var isBotDetected = false
    /// 現在の再生速度。AppSettings（UserDefaults）と共有し、設定画面とプレイヤー間で同期する。
    var playbackRate: Float {
        get { settings.playbackRate }
        set { settings.playbackRate = newValue }
    }
    /// 音声のみモード（AppSettings / UserDefaults に永続化）
    var isAudioOnly: Bool {
        get { settings.isAudioOnly }
        set { settings.isAudioOnly = newValue }
    }
    /// ループ再生が有効かどうか
    var isLooping = false
    /// 次動画を自動再生するかどうか（AppSettings / UserDefaults に永続化し、再生中も設定画面と同期する）
    var autoPlayNext: Bool {
        get { settings.autoPlayNext }
        set { settings.autoPlayNext = newValue }
    }
    /// auto-next 時に View がセットした次動画 ID（View の onChange で消費される）
    var autoNextVideoID: String?
    /// /next API から取得したチャンネルオーナーのアバター URL
    var ownerAvatarURL: URL?
    /// 動画の説明欄データ
    var videoDescription: RichTextContent?
    var viewCountText: String?
    var publishDateText: String?
    var chapters: [VideoChapter] = []
    /// コメントの総数の表示
    var commentCountText: String?
    /// 高評価・低評価ボタンの状態（未ログインで評価できないときは nil）
    var likeState: LikeState?
    private var isSendingLike = false
    /// コメント一覧
    var comments: [CommentItem] = []
    var isLoadingComments = true
    var commentsContinuation: String?
    var isLoadingMoreComments = false
    /// 返信スレッド（キー: 親コメント ID、値: 返信コメント配列）
    var replies: [String: [CommentItem]] = [:]
    /// 返信読み込み中の親コメント ID
    var loadingRepliesFor: Set<String> = []
    /// 展開中の返信スレッドの親コメント ID
    var expandedReplies: Set<String> = []
    /// 返信の次ページ continuation（キー: 親コメント ID）
    var repliesContinuation: [String: String] = [:]
    /// 現在ロード済みの動画 ID（View の .task(id:) による二重ロードを防ぐ）
    private(set) var loadedVideoID: String?
    /// 現在の再生アイテム種別（失敗時フォールバック分岐に使用）
    enum PlaybackItemKind: Equatable {
        case standard
        case originalAudioMaster
        case audioOnlyPlaylist
        case fixedQuality(VideoQuality)
    }

    /// 現在の動画の HLS マスタープレイリスト解析結果（音声専用 URL・画質一覧の共通キャッシュ）
    private(set) var hlsMasterPlaylist: HLSMasterPlaylist?
    /// 現在のアイテム種別（マスター再取得後に差し替えてよいかの判定に使う）
    private(set) var currentItemKind: PlaybackItemKind = .standard
    /// 現在再生中の動画で指定している画質（メニューで選ぶと既定画質設定にも保存され、次の動画にも効く）
    private(set) var selectedVideoQuality: VideoQuality = .auto
    /// フォールバック解決後に実際に適用されている画質（自動時は `.auto`）
    private(set) var appliedVideoQuality: VideoQuality = .auto
    /// アイテム差し替えごとに増やすリビジョン番号（CustomPlayerView が KVO を貼り直す契機）
    private(set) var itemRevision = 0

    /// 現在の動画で選べる固定画質一覧（高画質順）
    var availableVideoQualities: [VideoQuality] {
        hlsMasterPlaylist?.availableQualities ?? []
    }

    /// 画質選択メニューを出せるか（音声のみ・保存済みローカル・非 HLS・候補無しでは非表示）
    var canSelectVideoQuality: Bool {
        guard !isAudioOnly,
              let info = videoInfo,
              Self.isHLSURL(info.streamURL),
              !availableVideoQualities.isEmpty else { return false }
        return true
    }

    // MARK: - プレイリスト再生モード
    /// プレイリストの動画リスト（セット済みなら関連動画ではなくこのリスト順に再生する）
    var playlistQueue: [VideoItem] = []
    /// 現在再生中のプレイリスト内インデックス
    var playlistIndex: Int = 0

    /// 現在ロード済みの動画を VideoItem として返す（手動キューの種化用）
    var currentVideoItem: VideoItem? {
        guard let id = loadedVideoID, let info = videoInfo else { return nil }
        return VideoItem(videoId: id, title: info.title, channelId: info.channelId,
                         channelName: info.channelName, thumbnailURL: URL(string: info.thumbnailURL),
                         channelAvatarURL: info.channelAvatarURL)
    }

    /// 再生開始を待たせる同期取得のタイムアウト（秒）
    static let blockingMasterFetchTimeout: TimeInterval = 4.0
    /// マスター同期取得に失敗したときの裏再取得タイムアウト（秒）
    static let prefetchMasterFetchTimeout: TimeInterval = 15.0

    private let youtubeClient: YouTubeClient
    private let contentClient: ContentClient
    private let settings: AppSettings
    private let hlsMasterFetcher: (URL, TimeInterval) async -> HLSMasterPlaylist?
    private let prefetchRetryDelay: Duration
    /// rate 変更監視トークン（再生再開時に playbackRate を復元するため）
    private var rateObserver: Any?
    /// 動画終端監視トークン（ループ・自動再生で使用）
    private var endObserver: Any?
    /// 再生位置の定期監視トークン（バックアップの終端検出用）
    private var timeObserver: Any?
    /// 現在の AVPlayerItem.status 監視（失敗検知・自動フォールバック用）
    private var itemStatusObservation: NSKeyValueObservation?
    /// AVPlayerItemFailedToPlayToEndTime 通知監視
    private var itemFailedToEndObserver: NSObjectProtocol?
    /// ロード世代番号（load / cleanup ごとに増やし、閉じた後の遅延完了を無効化する）
    private var loadGeneration = 0
    /// アイテムの世代番号（差し替え・曲送り・終了で増やし、古い item の失敗を無視する）
    private(set) var itemGeneration = 0
    /// 失敗フォールバック時に引き継ぐ目標再生位置（続きから再生・切替前の位置）
    private(set) var pendingSeekTime: CMTime?
    /// テスト・検証用: 最後にプレイヤーへ要求したシーク先（秒）
    private(set) var lastRequestedSeekSeconds: Double?
    /// 切替・開始時に再生を続けるべきだったか（失敗で player.rate が 0 に落ちた際のフォールバック復帰用）
    private var shouldPlayAfterSwitch = false
    /// 音声専用プレイリストから通常 HLS へ 1 回フォールバック済みか
    private var hasFallenBackFromAudioOnly = false
    /// 元の音声に絞ったマスター（strixhls://）から通常 HLS へ 1 回フォールバック済みか
    private var hasFallenBackFromOriginalAudio = false
    /// 固定画質アイテムから自動画質へフォールバック済みか
    private var hasFallenBackFromFixedQuality = false
    /// マスター同期取得に失敗したときの再取得タスク
    private var hlsMasterFetchTask: Task<Void, Never>?
    /// 再生中トグル時のマスター取得タスク
    private var audioSwitchTask: Task<Void, Never>?
    /// YouTube に視聴履歴を報告するトラッカー
    private let playbackTracker = PlaybackTracker()
    /// バックグラウンドでの次曲遷移（終端検知〜次曲ロード開始）を守るタスク
    private var nextTrackBackgroundTask: BackgroundTaskToken?

    init(
        youtubeClient: YouTubeClient = .live,
        contentClient: ContentClient = .live,
        settings: AppSettings = .shared,
        hlsMasterFetcher: @escaping (URL, TimeInterval) async -> HLSMasterPlaylist? = { url, timeout in
            await HLSMasterPlaylist.fetch(from: url, timeout: timeout)
        },
        prefetchRetryDelay: Duration = .milliseconds(500)
    ) {
        self.youtubeClient = youtubeClient
        self.contentClient = contentClient
        self.settings = settings
        self.hlsMasterFetcher = hlsMasterFetcher
        self.prefetchRetryDelay = prefetchRetryDelay
        settings.syncFromDefaults()
    }

    deinit {
        if let obs = rateObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = endObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = itemFailedToEndObserver { NotificationCenter.default.removeObserver(obs) }
        itemStatusObservation?.invalidate()
        hlsMasterFetchTask?.cancel()
        audioSwitchTask?.cancel()
    }

    /// プレイヤー終了・破棄時に全 observer とバックグラウンドタスクを確実に外す
    func cleanup() {
        loadGeneration += 1
        loadedVideoID = nil
        clearItemObservers()
        itemGeneration += 1
        pendingSeekTime = nil
        shouldPlayAfterSwitch = false
        hlsMasterFetchTask?.cancel()
        hlsMasterFetchTask = nil
        audioSwitchTask?.cancel()
        audioSwitchTask = nil
        if let obs = rateObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = endObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = timeObserver, let p = player { p.removeTimeObserver(obs) }
        rateObserver = nil
        endObserver = nil
        timeObserver = nil
        playbackTracker.stop()
        nextTrackBackgroundTask?.end()
        nextTrackBackgroundTask = nil
        player?.pause()
    }

    private func clearItemObservers() {
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        if let obs = itemFailedToEndObserver {
            NotificationCenter.default.removeObserver(obs)
            itemFailedToEndObserver = nil
        }
    }

    func load(videoID: String, modelContext: ModelContext) async {
        // 前の動画の再生位置を保存してから切り替える
        savePlaybackPosition(modelContext: modelContext)
        // 再ロード時: 前のプレイヤーの監視を全て外して状態をリセットする
        loadGeneration += 1
        let expectedLoadGen = loadGeneration
        loadedVideoID = videoID
        clearItemObservers()
        itemGeneration += 1
        pendingSeekTime = nil
        lastRequestedSeekSeconds = nil
        shouldPlayAfterSwitch = false
        hlsMasterFetchTask?.cancel()
        hlsMasterFetchTask = nil
        audioSwitchTask?.cancel()
        audioSwitchTask = nil
        hlsMasterPlaylist = nil
        selectedVideoQuality = settings.defaultVideoQuality
        appliedVideoQuality = .auto
        hasFallenBackFromAudioOnly = false
        hasFallenBackFromOriginalAudio = false
        hasFallenBackFromFixedQuality = false
        if let obs = rateObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = endObserver  { NotificationCenter.default.removeObserver(obs) }
        if let obs = timeObserver, let p = player { p.removeTimeObserver(obs) }
        rateObserver = nil
        endObserver = nil
        timeObserver = nil
        autoNextVideoID = nil
        playbackTracker.stop()
        player?.pause()
        player = nil
        videoInfo = nil
        relatedVideos = []
        ownerAvatarURL = nil
        videoDescription = nil
        viewCountText = nil
        publishDateText = nil
        chapters = []
        commentCountText = nil
        likeState = nil
        comments = []
        isLoadingComments = true
        commentsContinuation = nil
        isLoadingMoreComments = false
        isLoadingStream = true
        isLoadingRelated = true
        streamError = nil
        isBotDetected = false

        // ストリームと関連動画とコメントを並列取得
        async let streamTask: Void = loadStream(videoID: videoID, expectedLoadGen: expectedLoadGen, modelContext: modelContext)
        async let relatedTask: Void = loadRelated(videoID: videoID, expectedLoadGen: expectedLoadGen)
        async let commentsTask: Void = loadComments(videoID: videoID, expectedLoadGen: expectedLoadGen)
        _ = await (streamTask, relatedTask, commentsTask)
    }

    private func loadStream(videoID: String, expectedLoadGen: Int, modelContext: ModelContext) async {
        // バックグラウンドでの次曲取得〜再生開始までを保護し、完了・失敗・キャンセルのいずれでも必ず終了する
        let streamBackgroundTask = BackgroundTaskToken(name: "Strix.LoadStream")
        defer {
            streamBackgroundTask.end()
            nextTrackBackgroundTask?.end()
            nextTrackBackgroundTask = nil
        }
        do {
            // オフライン保存済みならローカルファイルを優先する（ネットワーク不要で即再生）
            let info: VideoInfo
            if let localInfo = Self.downloadedVideoInfo(videoID: videoID, modelContext: modelContext) {
                info = localInfo
                strixLog("player[Download] ローカルファイルから再生")
            } else {
                info = try await youtubeClient.fetchVideo(videoID)
            }
            guard !Task.isCancelled, loadGeneration == expectedLoadGen, loadedVideoID == videoID else { return }
            videoInfo = info

            // 元の音声を選ぶにはマスターの音声一覧が要るため、画質・モードによらず
            // 短いタイムアウトで同期取得する。失敗時は通常 HLS で再生を始め、裏で再取得して差し替える。
            if Self.isHLSURL(info.streamURL) {
                hlsMasterPlaylist = await hlsMasterFetcher(info.streamURL, Self.blockingMasterFetchTimeout)
                guard !Task.isCancelled, loadGeneration == expectedLoadGen, loadedVideoID == videoID else { return }
                if hlsMasterPlaylist == nil {
                    let streamURL = info.streamURL
                    let fetcher = hlsMasterFetcher
                    let retryDelay = prefetchRetryDelay
                    hlsMasterFetchTask = Task { [weak self] in
                        if retryDelay > .zero {
                            try? await Task.sleep(for: retryDelay)
                        }
                        guard !Task.isCancelled,
                              let master = await fetcher(streamURL, Self.prefetchMasterFetchTimeout),
                              !Task.isCancelled,
                              let self,
                              self.loadGeneration == expectedLoadGen,
                              self.loadedVideoID == videoID else { return }
                        self.hlsMasterPlaylist = master
                        // 吹き替えのある動画で通常 HLS のまま再生していたら、元の音声のアイテムへ差し替える
                        // （既にフォールバック済みの場合は同じ差し替えを繰り返さない）
                        let shouldUpgradeToAudioOnly = self.isAudioOnly
                            && !self.hasFallenBackFromAudioOnly
                            && (master.preferredAudioOnlyURL != nil
                                || (master.hasMarkedAudioTracks && !self.hasFallenBackFromOriginalAudio))
                        let shouldUpgradeToOriginalAudio = !self.isAudioOnly
                            && master.hasMarkedAudioTracks
                            && !self.hasFallenBackFromOriginalAudio
                        if (shouldUpgradeToAudioOnly || shouldUpgradeToOriginalAudio),
                           self.currentItemKind == .standard,
                           let currentInfo = self.videoInfo {
                            self.replaceCurrentItemPreservingState(info: currentInfo)
                        }
                    }
                }
            }

            guard !Task.isCancelled, loadGeneration == expectedLoadGen, loadedVideoID == videoID else { return }

            let (item, itemKind, appliedQuality) = makePlayerItemWithMeta(
                info: info,
                audioOnly: isAudioOnly,
                quality: selectedVideoQuality,
                hlsMaster: hlsMasterPlaylist
            )
            appliedVideoQuality = appliedQuality
            currentItemKind = itemKind
            let avPlayer = AVPlayer(playerItem: item)
            // 既定では映像を表示中の layer があると背景・ロックへの移行で止まるため、PiP が始まらない場合も音声だけで再生を続けさせる
            avPlayer.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
            StreamResourceLoader.attachPlayer(avPlayer, to: item)
            player = avPlayer
            itemGeneration += 1
            let currentGen = itemGeneration
            shouldPlayAfterSwitch = true
            observeItemStatus(for: item, generation: currentGen, itemKind: itemKind)
            itemRevision += 1
            // PiP コントロールで再生再開すると rate が 1.0 に戻るため、
            // rateDidChangeNotification で監視して playbackRate を復元する
            rateObserver = NotificationCenter.default.addObserver(
                forName: AVPlayer.rateDidChangeNotification,
                object: avPlayer,
                queue: .main
            ) { [weak self] _ in
                guard let self, let p = self.player, p.rate > 0 else { return }
                if p.rate != self.playbackRate {
                    p.rate = self.playbackRate
                }
            }
            // 動画終端: ループ or 次動画自動再生（通知ベース）
            registerEndObserver(for: avPlayer)
            // バックアップ: 再生位置の定期監視で終端を検出（通知が来ない場合の保険）
            let interval = CMTime(seconds: 1, preferredTimescale: 1)
            timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
                guard let self, let item = self.player?.currentItem else { return }
                let duration = item.duration
                guard duration.isNumeric, duration.seconds > 0 else { return }
                let remaining = duration.seconds - time.seconds
                if remaining < 0.5, self.player?.rate == 0, self.player?.currentItem?.status == .readyToPlay {
                    self.handlePlaybackEnded()
                }
            }
            avPlayer.play()
            if playbackRate != 1.0 {
                avPlayer.rate = playbackRate
            }
            resumeIfNeeded(modelContext: modelContext)
            isLoadingStream = false
            NowPlayingManager.shared.start(
                player: avPlayer,
                title: info.title,
                artist: info.channelName,
                thumbnailURL: info.thumbnailURL
            )
            if settings.recordWatchHistory {
                let fromPlayer = info.playbackTrackingURLs
                playbackTracker.start(player: avPlayer) { [youtubeClient] in
                    await youtubeClient.resolvePlaybackTracking(videoID, fromPlayer)
                }
            }
            saveToHistory(videoID: videoID, info: info, modelContext: modelContext)
        } catch {
            if error is CancellationError
                || (error as? URLError)?.code == .cancelled
                || Task.isCancelled
                || loadGeneration != expectedLoadGen
                || loadedVideoID != videoID {
                return
            }
            streamError = error
            let desc = error.localizedDescription.lowercased()
            isBotDetected = desc.contains("bot") || desc.contains("ログイン") || desc.contains("sign in")
            isLoadingStream = false
        }
    }

    private func loadRelated(videoID: String, expectedLoadGen: Int) async {
        do {
            let result = try await contentClient.fetchRelated(videoID)
            guard !Task.isCancelled, loadGeneration == expectedLoadGen, loadedVideoID == videoID else { return }
            relatedVideos = result.videos
            ownerAvatarURL = result.ownerAvatarURL
            videoDescription = result.description
            viewCountText = result.viewCount
            publishDateText = result.publishDate
            chapters = result.chapters
            commentCountText = result.commentCountText
            likeState = result.like
        } catch {
            if !Task.isCancelled {
                strixLog("関連動画取得エラー: \(error.localizedDescription)")
            }
        }
        if loadGeneration == expectedLoadGen, loadedVideoID == videoID {
            isLoadingRelated = false
        }
    }

    /// 評価を切り替える。同じ評価をもう一度押すと取り消す。先に表示を変え、送信に失敗したら戻す。
    func toggleRating(_ rating: VideoRating) async {
        guard let videoID = loadedVideoID, let current = likeState, !isSendingLike else { return }
        isSendingLike = true
        defer { isSendingLike = false }
        let next: VideoRating = current.rating == rating ? .none : rating
        likeState?.rating = next
        do {
            try await contentClient.setRating(videoID, next)
        } catch {
            strixLog("高評価の送信エラー: \(error.localizedDescription)")
            if loadedVideoID == videoID { likeState = current }
        }
    }

    /// 指定位置へ移動する（チャプター一覧から呼ぶ）
    func seek(to seconds: Double) {
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        pendingSeekTime = seconds > 0 ? target : nil
        lastRequestedSeekSeconds = seconds
        let expectedGen = itemGeneration
        player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self,
                      finished,
                      self.itemGeneration == expectedGen,
                      self.player?.currentItem?.status != .failed else { return }
                self.pendingSeekTime = nil
            }
        }
        player?.play()
    }

    private func loadComments(videoID: String, expectedLoadGen: Int) async {
        do {
            let result = try await contentClient.fetchComments(videoID)
            guard !Task.isCancelled, loadGeneration == expectedLoadGen, loadedVideoID == videoID else { return }
            comments = result.comments
            commentsContinuation = result.continuation
        } catch {
            if !Task.isCancelled {
                strixLog("コメント取得エラー: \(error.localizedDescription)")
            }
        }
        if loadGeneration == expectedLoadGen, loadedVideoID == videoID {
            isLoadingComments = false
        }
    }

    /// コメントの次ページを読み込む
    func loadMoreComments() async {
        guard let token = commentsContinuation, !isLoadingMoreComments else { return }
        isLoadingMoreComments = true
        do {
            let result = try await contentClient.fetchCommentsPage(token)
            comments.append(contentsOf: result.comments)
            commentsContinuation = result.continuation
        } catch {
            strixLog("コメント次ページ取得エラー: \(error.localizedDescription)")
        }
        isLoadingMoreComments = false
    }

    /// 返信スレッドを展開/折りたたみする
    func toggleReplies(for comment: CommentItem) async {
        if expandedReplies.contains(comment.id) {
            expandedReplies.remove(comment.id)
            return
        }
        expandedReplies.insert(comment.id)
        // まだ読み込んでいなければ取得する
        if replies[comment.id] == nil {
            await loadReplies(for: comment)
        }
    }

    /// 返信を読み込む
    private func loadReplies(for comment: CommentItem) async {
        guard let token = comment.repliesContinuation else { return }
        loadingRepliesFor.insert(comment.id)
        do {
            let result = try await ContentClient.fetchReplies(continuation: token)
            replies[comment.id] = result.comments
            repliesContinuation[comment.id] = result.continuation
        } catch {
            strixLog("返信取得エラー: \(error.localizedDescription)")
        }
        loadingRepliesFor.remove(comment.id)
    }

    /// 返信の次ページを読み込む
    func loadMoreReplies(for commentId: String) async {
        guard let token = repliesContinuation[commentId],
              !loadingRepliesFor.contains(commentId) else { return }
        loadingRepliesFor.insert(commentId)
        do {
            let result = try await ContentClient.fetchReplies(continuation: token)
            replies[commentId, default: []].append(contentsOf: result.comments)
            repliesContinuation[commentId] = result.continuation
        } catch {
            strixLog("返信次ページ取得エラー: \(error.localizedDescription)")
        }
        loadingRepliesFor.remove(commentId)
    }

    /// 再生速度を 1.0 → 2.0 → 1.0 の順に切り替える
    func togglePlaybackRate() {
        playbackRate = (playbackRate == 1.0) ? 2.0 : 1.0
        player?.rate = playbackRate
    }

    /// 任意の再生速度を適用する（倍速メニュー用）
    func setPlaybackRate(_ rate: Float) {
        playbackRate = rate
        if player?.rate ?? 0 > 0 {
            player?.rate = rate
        }
    }

    /// 現在位置から指定秒数だけ進める（正で前進、負で後退）
    func skip(by seconds: Double) {
        guard let player, let item = player.currentItem else { return }
        let now = player.currentTime().seconds
        let maxTime: Double = item.duration.isNumeric ? item.duration.seconds : .infinity
        let target = max(0, min(now + seconds, maxTime))
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    /// ループ再生のオン/オフを切り替える
    func toggleLoop() {
        isLooping.toggle()
    }

    /// 次動画自動再生のオン/オフを切り替える
    func toggleAutoPlayNext() {
        autoPlayNext.toggle()
    }

    /// 通常モード ↔ 音声のみモードを切り替える。
    /// 同じ AVPlayer のままアイテムを差し替え、位置・再生/停止状態・再生速度を保つ。
    func toggleAudioOnly() {
        guard let info = videoInfo, player != nil else { return }
        isAudioOnly.toggle()
        hasFallenBackFromAudioOnly = false
        audioSwitchTask?.cancel()
        audioSwitchTask = nil

        if isAudioOnly, hlsMasterPlaylist == nil, Self.isHLSURL(info.streamURL) {
            let expectedVideoID = loadedVideoID
            let expectedLoadGen = loadGeneration
            let streamURL = info.streamURL
            let fetcher = hlsMasterFetcher
            audioSwitchTask = Task { [weak self] in
                let master = await fetcher(streamURL, Self.blockingMasterFetchTimeout)
                guard !Task.isCancelled,
                      let self,
                      self.loadGeneration == expectedLoadGen,
                      self.loadedVideoID == expectedVideoID,
                      self.isAudioOnly else { return }
                self.hlsMasterPlaylist = master
                self.replaceCurrentItemPreservingState(info: info)
            }
        } else {
            replaceCurrentItemPreservingState(info: info)
        }
    }

    /// 画質を切り替え、設定画面の既定画質にも保存して次の動画にも効かせる。
    /// 音声のみ・保存済み・非 HLS ではメニューが出ないため、ここでは何も変えず選択を保つ。
    func selectVideoQuality(_ quality: VideoQuality) {
        guard !isAudioOnly,
              let info = videoInfo,
              Self.isHLSURL(info.streamURL),
              player != nil else { return }
        selectedVideoQuality = quality
        settings.defaultVideoQuality = quality
        hasFallenBackFromFixedQuality = false
        if hlsMasterPlaylist == nil {
            let expectedVideoID = loadedVideoID
            let expectedLoadGen = loadGeneration
            let streamURL = info.streamURL
            let fetcher = hlsMasterFetcher
            audioSwitchTask?.cancel()
            audioSwitchTask = Task { [weak self] in
                let master = await fetcher(streamURL, Self.blockingMasterFetchTimeout)
                guard !Task.isCancelled,
                      let self,
                      self.loadGeneration == expectedLoadGen,
                      self.loadedVideoID == expectedVideoID,
                      !self.isAudioOnly else { return }
                self.hlsMasterPlaylist = master
                self.replaceCurrentItemPreservingState(info: info)
            }
        } else {
            replaceCurrentItemPreservingState(info: info)
        }
    }

    /// URL が HLS マニフェストかどうかを判定する。
    static func isHLSURL(_ url: URL) -> Bool {
        guard !url.isFileURL else { return false }
        let s = url.absoluteString
        return s.contains("manifest") || s.contains(".m3u8")
    }

    /// 再生モード・画質指定に応じた AVPlayerItem を作る。
    /// 音声のみモードでは HLS マスターの音声専用プレイリストを直接再生し、
    /// 不在・非 HLS 時は通常ストリームにビットレート上限を掛けて通信量を抑える。
    /// 通常モードで特定画質が指定された場合は 1 バリアントに絞ったフィルタ済みマスターで固定し、
    /// 「自動」時は従来の `AVPlayerItem(url:)` をそのまま返す。
    func makePlayerItem(
        info: VideoInfo,
        audioOnly: Bool,
        quality: VideoQuality = .auto,
        hlsMaster: HLSMasterPlaylist? = nil
    ) -> AVPlayerItem {
        makePlayerItemWithMeta(info: info, audioOnly: audioOnly, quality: quality, hlsMaster: hlsMaster).item
    }

    private func makePlayerItemWithMeta(
        info: VideoInfo,
        audioOnly: Bool,
        quality: VideoQuality,
        hlsMaster: HLSMasterPlaylist?
    ) -> (item: AVPlayerItem, itemKind: PlaybackItemKind, appliedQuality: VideoQuality) {
        // ローカルファイル（オフライン保存済み）はそのまま再生する。
        // 音声のみモードでも muxed ファイルをそのまま流す（追加通信を避ける）。
        if info.streamURL.isFileURL {
            return (AVPlayerItem(url: info.streamURL), .standard, .auto)
        }
        if audioOnly {
            if let audioPlaylistURL = hlsMaster?.preferredAudioOnlyURL {
                return (AVPlayerItem(url: audioPlaylistURL), .audioOnlyPlaylist, .auto)
            }
            let (fallbackItem, fallbackKind) = makeFallbackAudioOnlyItemWithMeta(info: info, hlsMaster: hlsMaster)
            return (fallbackItem, fallbackKind, .auto)
        }
        // HLS（マニフェスト）: 自動はそのまま AVPlayerItem(url:)、特定画質は 1 バリアント固定マスターを使う
        if Self.isHLSURL(info.streamURL) {
            if quality != .auto,
               let master = hlsMaster,
               let resolved = HLSMasterPlaylist.resolveQuality(requested: quality, available: master.availableQualities),
               let variant = master.representativeVariantsByQuality[resolved] {
                let item = HLSFilteredMasterLoader.makePlayerItem(master: master, variant: variant)
                return (item, .fixedQuality(resolved), resolved)
            }
            // 自動画質でも、吹き替えのある動画は元の音声だけに絞ったマスターで ABR 再生する
            if !hasFallenBackFromOriginalAudio,
               let master = hlsMaster,
               let item = HLSFilteredMasterLoader.makeOriginalAudioPlayerItem(master: master) {
                return (item, .originalAudioMaster, .auto)
            }
            return (AVPlayerItem(url: info.streamURL), .standard, .auto)
        }
        // progressive な直 URL は全体先読みされるため ResourceLoader でページングする。
        let asset = StreamResourceLoader.makeAsset(realURL: info.streamURL, userAgent: YouTubeConstants.visionOSUserAgent)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 60
        return (item, .standard, .auto)
    }

    /// 音声専用プレイリストが使えない／失敗したときのフォールバック用 AVPlayerItem（通常ストリーム + ビットレート上限）
    private func makeFallbackAudioOnlyItemWithMeta(
        info: VideoInfo,
        hlsMaster: HLSMasterPlaylist? = nil
    ) -> (item: AVPlayerItem, itemKind: PlaybackItemKind) {
        if Self.isHLSURL(info.streamURL) {
            // 吹き替えのある動画では、フォールバックでも元の音声だけに絞る（未フォールバック時）
            if !hasFallenBackFromOriginalAudio,
               let master = hlsMaster,
               let item = HLSFilteredMasterLoader.makeOriginalAudioPlayerItem(master: master) {
                item.preferredPeakBitRate = 300_000
                return (item, .originalAudioMaster)
            }
            let item = AVPlayerItem(url: info.streamURL)
            item.preferredPeakBitRate = 300_000
            return (item, .standard)
        }
        let asset = StreamResourceLoader.makeAsset(realURL: info.streamURL, userAgent: YouTubeConstants.visionOSUserAgent)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 60
        item.preferredPeakBitRate = 300_000
        return (item, .standard)
    }

    /// 再生位置・再生/停止状態・再生速度を保ったまま現在の AVPlayerItem を差し替える。
    private func replaceCurrentItemPreservingState(
        info: VideoInfo,
        forceAudioOnlyFallback: Bool = false,
        forceAutoQuality: Bool = false,
        forceOriginalAudioFallback: Bool = false
    ) {
        guard let player else { return }
        let rawCurrentTime = player.currentTime()
        let targetTime: CMTime
        if rawCurrentTime.isValid, rawCurrentTime.isNumeric, rawCurrentTime.seconds > 0 {
            targetTime = rawCurrentTime
        } else if let pending = pendingSeekTime, pending.isValid, pending.isNumeric, pending.seconds > 0 {
            targetTime = pending
        } else {
            targetTime = .zero
        }
        let isFallback = forceAudioOnlyFallback || forceAutoQuality || forceOriginalAudioFallback
        let currentlyPlaying = player.rate != 0 || player.timeControlStatus != .paused
        let wasPlaying = isFallback ? (currentlyPlaying || shouldPlayAfterSwitch) : currentlyPlaying
        if !isFallback {
            shouldPlayAfterSwitch = currentlyPlaying
        }
        let targetRate = playbackRate

        clearItemObservers()
        itemGeneration += 1
        let gen = itemGeneration

        let newItem: AVPlayerItem
        let itemKind: PlaybackItemKind
        let appliedQuality: VideoQuality
        if forceOriginalAudioFallback {
            if isAudioOnly {
                let fallback = makeFallbackAudioOnlyItemWithMeta(info: info, hlsMaster: nil)
                (newItem, itemKind, appliedQuality) = (fallback.item, fallback.itemKind, .auto)
            } else {
                (newItem, itemKind, appliedQuality) = (AVPlayerItem(url: info.streamURL), .standard, .auto)
            }
        } else if forceAudioOnlyFallback {
            let fallback = makeFallbackAudioOnlyItemWithMeta(info: info, hlsMaster: hlsMasterPlaylist)
            (newItem, itemKind, appliedQuality) = (fallback.item, fallback.itemKind, .auto)
        } else if forceAutoQuality {
            (newItem, itemKind, appliedQuality) = makePlayerItemWithMeta(info: info, audioOnly: false, quality: .auto, hlsMaster: hlsMasterPlaylist)
        } else {
            (newItem, itemKind, appliedQuality) = makePlayerItemWithMeta(info: info, audioOnly: isAudioOnly, quality: selectedVideoQuality, hlsMaster: hlsMasterPlaylist)
        }
        appliedVideoQuality = appliedQuality
        currentItemKind = itemKind

        player.replaceCurrentItem(with: newItem)
        StreamResourceLoader.attachPlayer(player, to: newItem)
        registerEndObserver(for: player)
        observeItemStatus(for: newItem, generation: gen, itemKind: itemKind)
        itemRevision += 1

        if targetTime.isValid, targetTime.isNumeric, targetTime.seconds > 0 {
            pendingSeekTime = targetTime
            lastRequestedSeekSeconds = targetTime.seconds
            player.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                Task { @MainActor [weak self] in
                    guard let self,
                          finished,
                          self.itemGeneration == gen,
                          self.player?.currentItem === newItem,
                          newItem.status != .failed else { return }
                    self.pendingSeekTime = nil
                }
            }
        }
        if wasPlaying {
            player.play()
            if targetRate != 1.0 {
                player.rate = targetRate
            }
        } else {
            player.pause()
        }
    }

    /// 現在の AVPlayerItem の status / 再生失敗通知を監視する。
    /// 差し替え・曲送り・終了時には `clearItemObservers()` で必ず解除する。
    private func observeItemStatus(
        for item: AVPlayerItem,
        generation expectedGen: Int,
        itemKind: PlaybackItemKind
    ) {
        clearItemObservers()
        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.itemGeneration == expectedGen,
                      self.player?.currentItem === observedItem else { return }
                switch observedItem.status {
                case .readyToPlay:
                    let size = observedItem.presentationSize
                    strixLog("AVPlayerItem readyToPlay (audioOnly=\(self.isAudioOnly), quality=\(self.appliedVideoQuality.displayName), size=\(Int(size.width))x\(Int(size.height)))")
                case .failed:
                    self.handleItemFailure(
                        observedItem.error,
                        generation: expectedGen,
                        itemKind: itemKind,
                        itemStatus: .failed
                    )
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }
        itemFailedToEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] notification in
            let err = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor [weak self] in
                guard let self,
                      self.itemGeneration == expectedGen,
                      self.player?.currentItem === item else { return }
                self.handleItemFailure(
                    err,
                    generation: expectedGen,
                    itemKind: itemKind,
                    itemStatus: item.status
                )
            }
        }
    }

    /// AVPlayerItem の失敗時のハンドリング。
    /// - 音声専用プレイリスト失敗: 1 回だけ通常 HLS（低ビットレート上限）へ戻す
    /// - 固定画質アイテム失敗: 自動画質（通常 HLS）へ戻して再生を続け、メニュー表示も自動へ合わせる（既定画質は書き換えず、次の動画では固定画質に戻る）
    /// - それ以外・フォールバック後の再失敗: `itemStatus == .failed` のときだけ `streamError` を設定して再生を止める
    func handleItemFailure(
        _ error: Error?,
        generation expectedGen: Int,
        itemKind: PlaybackItemKind,
        itemStatus: AVPlayerItem.Status = .failed
    ) {
        guard itemGeneration == expectedGen else { return }
        switch itemKind {
        case .audioOnlyPlaylist:
            if isAudioOnly, !hasFallenBackFromAudioOnly, let info = videoInfo {
                hasFallenBackFromAudioOnly = true
                strixLog("音声専用プレイリスト失敗のため通常 HLS（低ビットレート上限）へフォールバック: \(error?.localizedDescription ?? "unknown")")
                replaceCurrentItemPreservingState(info: info, forceAudioOnlyFallback: true)
                return
            }
        case .fixedQuality(let failedQuality):
            if !isAudioOnly, !hasFallenBackFromFixedQuality, let info = videoInfo {
                hasFallenBackFromFixedQuality = true
                selectedVideoQuality = .auto
                appliedVideoQuality = .auto
                strixLog("固定画質（\(failedQuality.displayName)）失敗のため自動画質へフォールバック: \(error?.localizedDescription ?? "unknown")")
                replaceCurrentItemPreservingState(info: info, forceAutoQuality: true)
                return
            }
        case .originalAudioMaster:
            if itemStatus == .failed, !hasFallenBackFromOriginalAudio, let info = videoInfo {
                hasFallenBackFromOriginalAudio = true
                strixLog("元の音声に絞ったマスター失敗のため通常 HLS へフォールバック: \(error?.localizedDescription ?? "unknown")")
                replaceCurrentItemPreservingState(info: info, forceOriginalAudioFallback: true)
                return
            }
        case .standard:
            break
        }
        guard itemStatus == .failed else {
            strixLog("AVPlayerItem 一時的な再生中断（status=\(itemStatus.rawValue)）: \(error?.localizedDescription ?? "unknown")")
            return
        }
        let resolvedError = error ?? YouTubeClientError.streamNotFound
        strixLog("AVPlayerItem 再生失敗: \(resolvedError.localizedDescription)")
        player?.pause()
        streamError = resolvedError
    }

    /// 動画終端通知の監視を登録する（AVPlayerItem 単位のため、アイテム差し替え時に貼り直す）
    private func registerEndObserver(for player: AVPlayer) {
        if let obs = endObserver { NotificationCenter.default.removeObserver(obs) }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { [weak self] _ in
            self?.handlePlaybackEnded()
        }
    }

    /// 再生終了時の処理（通知 + 定期監視の両方から呼ばれるため二重発火を防止）
    private func handlePlaybackEnded() {
        guard autoNextVideoID == nil else { return }
        let hideRelated = settings.disableRecommendations
        if isLooping {
            pendingSeekTime = nil
            player?.seek(to: .zero)
            player?.play()
        } else if !playlistQueue.isEmpty {
            let nextIndex = playlistIndex + 1
            if nextIndex < playlistQueue.count {
                playlistIndex = nextIndex
                beginNextTrackBackgroundTask()
                autoNextVideoID = playlistQueue[nextIndex].videoId
            } else if autoPlayNext, !hideRelated, let next = relatedVideos.first {
                beginNextTrackBackgroundTask()
                autoNextVideoID = next.videoId
            }
        } else if autoPlayNext, !hideRelated, let next = relatedVideos.first {
            beginNextTrackBackgroundTask()
            autoNextVideoID = next.videoId
        }
    }

    private func beginNextTrackBackgroundTask() {
        nextTrackBackgroundTask?.end()
        nextTrackBackgroundTask = BackgroundTaskToken(name: "Strix.NextTrackHandoff")
    }

    /// プレイリスト内の前のトラックへ戻る
    func playPrevious() {
        guard !playlistQueue.isEmpty, playlistIndex > 0 else { return }
        playlistIndex -= 1
        autoNextVideoID = playlistQueue[playlistIndex].videoId
    }

    /// プレイリスト内の次のトラックへ進む
    func playNext() {
        guard !playlistQueue.isEmpty, playlistIndex + 1 < playlistQueue.count else { return }
        playlistIndex += 1
        autoNextVideoID = playlistQueue[playlistIndex].videoId
    }

    /// 現在の再生位置を SwiftData に保存する
    func savePlaybackPosition(modelContext: ModelContext) {
        guard let videoID = loadedVideoID,
              let player,
              let item = player.currentItem,
              item.duration.isNumeric else { return }
        let position = player.currentTime().seconds
        let duration = item.duration.seconds
        guard position.isFinite, duration.isFinite else { return }

        let targetID = videoID
        var descriptor = FetchDescriptor<WatchedVideo>(
            predicate: #Predicate { $0.videoID == targetID }
        )
        descriptor.fetchLimit = 1
        guard let record = try? modelContext.fetch(descriptor).first else { return }
        record.playbackPosition = position
        record.videoDuration = duration
    }

    /// 保存済みの再生位置があればシークして復帰する。シークした場合は移動先秒数を返す。
    @discardableResult
    func resumeIfNeeded(modelContext: ModelContext) -> Double? {
        guard settings.resumePlayback, let videoID = loadedVideoID else { return nil }
        let targetID = videoID
        var descriptor = FetchDescriptor<WatchedVideo>(
            predicate: #Predicate { $0.videoID == targetID }
        )
        descriptor.fetchLimit = 1
        guard let record = try? modelContext.fetch(descriptor).first,
              record.playbackPosition > 5,
              record.videoDuration > 0 else { return nil }

        let ratio = record.playbackPosition / record.videoDuration
        let remaining = record.videoDuration - record.playbackPosition
        if ratio >= 0.95 || remaining < 10 { return nil }

        let target = CMTime(seconds: record.playbackPosition, preferredTimescale: 600)
        pendingSeekTime = target
        lastRequestedSeekSeconds = record.playbackPosition
        let expectedGen = itemGeneration
        player?.seek(to: target) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self,
                      finished,
                      self.itemGeneration == expectedGen,
                      self.player?.currentItem?.status != .failed else { return }
                self.pendingSeekTime = nil
            }
        }
        return record.playbackPosition
    }

    /// オフライン保存済み動画があればローカルファイル URL の VideoInfo を返す。
    /// 保存レコードはあるがファイルが存在しない場合は nil（＝ネットワーク再生へフォールバック）。
    static func downloadedVideoInfo(videoID: String, modelContext: ModelContext) -> VideoInfo? {
        let targetID = videoID
        let completed = DownloadState.completed.rawValue
        var descriptor = FetchDescriptor<DownloadedVideo>(
            predicate: #Predicate { $0.videoID == targetID && $0.stateRaw == completed }
        )
        descriptor.fetchLimit = 1
        guard let record = try? modelContext.fetch(descriptor).first else { return nil }
        let fileURL = DownloadManager.localFileURL(fileName: record.fileName)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return VideoInfo(
            streamURL: fileURL,
            title: record.title,
            thumbnailURL: record.remoteThumbnailURL,
            channelId: nil,
            channelName: record.channelName,
            channelAvatarURL: nil
        )
    }

    /// 視聴履歴を保存する（既存レコードがあれば更新、なければ挿入）
    private func saveToHistory(videoID: String, info: VideoInfo, modelContext: ModelContext) {
        let targetID = videoID
        var descriptor = FetchDescriptor<WatchedVideo>(
            predicate: #Predicate { $0.videoID == targetID }
        )
        descriptor.fetchLimit = 1
        if let existing = try? modelContext.fetch(descriptor).first {
            existing.watchedAt = .now
            existing.title = info.title
            existing.thumbnailURL = info.thumbnailURL
        } else {
            let video = WatchedVideo(
                videoID: videoID,
                title: info.title,
                thumbnailURL: info.thumbnailURL
            )
            modelContext.insert(video)
        }
    }
}
