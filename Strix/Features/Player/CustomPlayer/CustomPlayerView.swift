//
//  CustomPlayerView.swift
//  Strix
//
//  Created by Shuya Izumi on 2026/04/22.
//

import SwiftUI
import AVFoundation
import UIKit
import SwiftData
import NukeUI

/// YouTube 風のカスタムプレイヤー本体。
/// AVPlayerLayer で映像を描画し、SwiftUI でオーバーレイコントロールを重ねる。
///
/// Phase 1 + 2 + 3 の統合構成:
///  - 映像表示・タップでオーバーレイ表示/非表示・3秒自動フェード
///  - 中央: 再生/停止・10秒スキップ（通常時）／前・再生/停止・次（プレイリスト時）
///  - 下部: シークバー + 時刻
///  - 上部: ミニプレイヤー化・タイトル・設定メニュー・フルスクリーン切替
///  - 設定メニュー: 倍速・ループ・自動再生・音声のみ・共有
///  - ダブルタップで左右10秒スキップ（波紋エフェクト）
///  - バッファリングインジケータ
///  - バックグラウンド再生継続
struct CustomPlayerView: View {
    let videoID: String
    var vm: PlayerViewModel
    /// フルスクリーン切替を上位に伝える（PlayerContainerView 側で handle）
    var onToggleFullScreen: (() -> Void)? = nil
    /// フルスクリーン中かどうか（ボタンアイコン切替用）
    var isFullScreen: Bool = false
    /// チャプター名をタップしたときにチャプター一覧を開く
    var onShowChapters: (() -> Void)? = nil

    @Environment(PlayerCoordinator.self) private var coordinator
    @Environment(\.modelContext) private var modelContext

    @State private var controller = PlayerOverlayController()
    @State private var pipManager = PlayerPiPController()
    private let settings = AppSettings.shared
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var isPlaying: Bool = false
    @State private var isBuffering: Bool = false
    /// スクラブ中にユーザーが触っている位置（時刻表示用、nil なら currentTime を表示）
    @State private var scrubPreviewTime: Double? = nil
    /// ダブルタップスキップの波紋エフェクト
    @State private var skipRipple: SkipRipple? = nil

    /// 音量/明るさ調整の HUD（フルスクリーン時の縦ドラッグで表示）
    @State private var adjustHUD: AdjustHUD? = nil
    /// システム音量コントローラ（非表示 MPVolumeView 経由）
    @State private var volumeController = SystemVolumeController()
    /// 非表示 MPVolumeView を置いているか。置いている間は物理ボタンの標準音量 HUD が出ないため、
    /// 右側の縦ドラッグで音量を変えている間だけ true にする
    @State private var isVolumeHostMounted = false
    /// MPVolumeView を外す遅延タスクのトークン
    @State private var volumeHostUnmountID: UUID? = nil
    /// 縦ドラッグ（音量/明るさ調整）の最中か。
    /// DragGesture の onEnded はドラッグが取り消されたとき（コントロールセンターを引き出した、
    /// 全画面が解除された、ほかのジェスチャに奪われた など）には呼ばれない。
    /// GestureState は終了でも取り消しでも初期値に戻るため、ドラッグの後始末はこれの変化で行う。
    /// onEnded に頼ると、取り消し時に MPVolumeView が置かれたままになり、標準の音量 HUD が出なくなる
    @GestureState private var isAdjustDragActive = false
    /// 縦ドラッグ開始時の音量（右側ドラッグ用）
    @State private var dragStartVolume: Float? = nil
    /// 縦ドラッグ開始時の明るさ（左側ドラッグ用）
    @State private var dragStartBrightness: CGFloat? = nil
    /// HUD 自動消去タスクのトークン
    @State private var adjustHUDDismissID: UUID? = nil

    /// PeriodicTimeObserver 解除用トークン
    @State private var timeObserverToken: Any?
    /// player.rate 監視用
    @State private var rateObserverToken: NSObjectProtocol?
    /// AVPlayer KVO トークン（isPlaybackLikelyToKeepUp 監視用）
    @State private var itemBufferObservation: NSKeyValueObservation?

    private var player: AVPlayer? { vm.player }

    var body: some View {
        ZStack {
            // MARK: 映像
            if let player {
                PlayerLayerView(
                    player: player,
                    onLayerReady: {
                        pipManager.isAudioOnly = vm.isAudioOnly
                        pipManager.configure(with: $0)
                    }
                )

                // 音声のみモード: 映像トラックがない（またはフォールバックの低画質映像）ため
                // 代わりにサムネイルを表示する
                if vm.isAudioOnly {
                    audioOnlyArtwork
                }
            } else {
                Color.black
            }

            // MARK: ダブルタップスキップ + シングルタップでオーバーレイ切替
            // 同じ領域に両方を付けると SwiftUI がダブル判定のためシングルを ~250ms 遅延させるが、
            // ダブルタップ領域の上に別のタップレイヤーを置くと count:2 がシングルも消費してしまい
            // シングルが発火しなくなるため、同居させて遅延は受け入れる方針にする
            doubleTapSkipLayer

            // MARK: オーバーレイ背景（フェード）
            Color.black.opacity(controller.isVisible ? 0.35 : 0)
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.1), value: controller.isVisible)

            // MARK: オーバーレイ UI
            overlay
                .opacity(controller.isVisible ? 1 : 0)
                .animation(.easeInOut(duration: 0.1), value: controller.isVisible)
                .allowsHitTesting(controller.isVisible)

            // MARK: バッファリング表示
            if isBuffering {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(.white)
                    .scaleEffect(1.3)
                    .allowsHitTesting(false)
            }

            // MARK: システム音量制御用の非表示 MPVolumeView
            // 右側の縦ドラッグ中だけ置く（常に置くと物理ボタンの標準音量 HUD が出なくなる）
            if isVolumeHostMounted {
                SystemVolumeHost(controller: volumeController)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
        }
        .environment(controller)
        .onAppear { setup() }
        .onDisappear { teardown() }
        // ドラッグの終了・取り消しのどちらでも後始末する（onEnded は取り消し時に呼ばれない）
        .onChange(of: isAdjustDragActive) { _, isActive in
            if !isActive { finishAdjustDrag() }
        }
        // 全画面を抜けたら縦ドラッグは使えないため、MPVolumeView を残さない
        .onChange(of: isFullScreen) { _, newValue in
            if !newValue { unmountVolumeHostNow() }
        }
        // AVPlayer? は Equatable ではないため、代わりに loadedVideoID で変化を検知する
        .onChange(of: vm.loadedVideoID) { _, _ in
            rebindObservers()
        }
        // 音声のみ切替時は PiP 状態とアイテム単位の KVO を更新する
        .onChange(of: vm.isAudioOnly) { _, isAudioOnly in
            pipManager.isAudioOnly = isAudioOnly
            rebindObservers()
        }
        // アイテム差し替え（フォールバック・非同期切替・画質変更）時も KVO を貼り直す
        .onChange(of: vm.itemRevision) { _, _ in
            rebindObservers()
        }
        // 設定画面で再生速度・自動 PiP が変更された場合も再生中に即反映する
        .onChange(of: settings.playbackRate) { _, newRate in
            if let player, player.rate > 0, player.rate != newRate {
                player.rate = newRate
            }
        }
        .onChange(of: settings.isAutoPiPEnabled) { _, _ in
            pipManager.syncControllerWithSettings()
        }
    }

    /// 音声のみモードで映像の代わりに表示するサムネイル（画像が無いときはアイコンを表示して真っ黒にしない）
    private var audioOnlyArtwork: some View {
        ZStack {
            Color(white: 0.1)
            if let urlStr = vm.videoInfo?.thumbnailURL, !urlStr.isEmpty, let url = URL(string: urlStr) {
                LazyImage(url: url) { state in
                    if let image = state.image {
                        image.resizable().aspectRatio(contentMode: .fit)
                    } else {
                        audioOnlyPlaceholder
                    }
                }
            } else {
                audioOnlyPlaceholder
            }
        }
        .accessibilityIdentifier("player.audioOnlyArtwork")
        .allowsHitTesting(false)
    }

    private var audioOnlyPlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            Text("音声のみ")
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    // MARK: - ダブルタップスキップ

    /// 左半分 = -10秒、右半分 = +10秒。シングルタップはオーバーレイ表示切替に割り当てる。
    /// フルスクリーン時は縦ドラッグで左=明るさ / 右=音量を調整する。
    private var doubleTapSkipLayer: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                skipHalfArea(side: .left, width: geo.size.width / 2, height: geo.size.height)
                skipHalfArea(side: .right, width: geo.size.width / 2, height: geo.size.height)
            }
            .overlay {
                if let ripple = skipRipple {
                    SkipRippleView(ripple: ripple)
                        .allowsHitTesting(false)
                        .id(ripple.triggerID)
                }
            }
            .overlay {
                if let hud = adjustHUD {
                    // 明るさ（左ドラッグ）は左、音量（右ドラッグ）は右に寄せる
                    AdjustHUDView(hud: hud)
                        .transition(.opacity)
                        .id(hud.kind)
                        .frame(maxWidth: .infinity,
                               alignment: hud.kind == .brightness ? .leading : .trailing)
                        .padding(.horizontal, 20)
                }
            }
        }
    }

    private func skipHalfArea(side: SkipSide, width: CGFloat, height: CGFloat) -> some View {
        Color.clear
            .frame(width: width)
            .contentShape(Rectangle())
            // ダブルタップ優先、シングルタップはオーバーレイ表示/非表示
            .onTapGesture(count: 2) {
                let sec = settings.skipIntervalSeconds
                let delta = side == .left ? -Double(sec) : Double(sec)
                vm.skip(by: delta)
                triggerRipple(side: side, amount: sec)
            }
            .onTapGesture {
                controller.tapped()
            }
            // フルスクリーン時のみ縦ドラッグを有効化（左=明るさ、右=音量）
            // 非フルスクリーン時は .subviews にして親のドラッグ（下スワイプで最小化）を優先する
            .gesture(
                verticalAdjustDrag(side: side, height: height),
                including: isFullScreen ? .all : .subviews
            )
    }

    // MARK: - 音量/明るさ 縦ドラッグ

    /// 左側 = 明るさ、右側 = 音量。上へドラッグで増加、下へドラッグで減少。
    /// 画面の高さいっぱいのドラッグで 0→1 になるよう正規化する。
    /// 後始末は onEnded ではなく isAdjustDragActive の変化（finishAdjustDrag）で行う。
    private func verticalAdjustDrag(side: SkipSide, height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($isAdjustDragActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                // 縦方向が横方向より優勢な場合のみ調整とみなす（横スワイプの誤爆防止）
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                let span = max(height, 1)
                let delta = Double(-value.translation.height / span)

                if side == .right {
                    let start = dragStartVolume ?? volumeController.currentVolume
                    if dragStartVolume == nil { dragStartVolume = start }
                    let newValue = min(max(Double(start) + delta, 0), 1)
                    // MPVolumeView を置いてから音量を書く。置いた直後でスライダーが無い間は
                    // コントローラが値を保持し、揃った時点で反映する
                    mountVolumeHost()
                    volumeController.setVolume(Float(newValue))
                    showAdjustHUD(kind: .volume, value: newValue)
                } else {
                    let start = dragStartBrightness ?? UIScreen.main.brightness
                    if dragStartBrightness == nil { dragStartBrightness = start }
                    let newValue = min(max(start + CGFloat(delta), 0), 1)
                    UIScreen.main.brightness = newValue
                    showAdjustHUD(kind: .brightness, value: Double(newValue))
                }
            }
    }

    /// 縦ドラッグが終わった、または取り消されたときの後始末。
    /// 開始値を捨て、自前の HUD を消す予定を入れ、MPVolumeView を外す予定を入れる
    private func finishAdjustDrag() {
        dragStartVolume = nil
        dragStartBrightness = nil
        scheduleAdjustHUDDismiss()
        if isVolumeHostMounted {
            scheduleVolumeHostUnmount()
        }
    }

    /// MPVolumeView を待たずに外す（全画面を抜けたとき・画面が消えるとき用）。
    /// 隠すのはすぐ行い、外すのは隠したことが iOS に伝わってからにする
    private func unmountVolumeHostNow() {
        guard isVolumeHostMounted else {
            volumeHostUnmountID = nil
            return
        }
        hideThenUnmountVolumeHost(after: .zero)
    }

    /// 音量ドラッグ用に MPVolumeView を置く（外す予定があれば取り消し、隠していれば戻す）
    private func mountVolumeHost() {
        volumeHostUnmountID = nil
        if isVolumeHostMounted {
            volumeController.showForDragging()
        } else {
            isVolumeHostMounted = true
        }
    }

    /// ドラッグ終了後に MPVolumeView を外し、物理ボタンで標準音量 HUD が出る状態に戻す。
    /// 最後に書いた音量の反映より先に外すと標準 HUD が出てしまうことがあるため、少し待ってから外す
    private func scheduleVolumeHostUnmount() {
        hideThenUnmountVolumeHost(after: .milliseconds(500))
    }

    /// delay 後に MPVolumeView をウィンドウ内で隠し、さらに少し待ってから外す。
    /// いきなり外すと iOS がシーンの標準 HUD を止めたまま戻さないことがあるため、
    /// 先に隠して「画面に無い」ことを伝える（SystemVolumeController の説明を参照）
    private func hideThenUnmountVolumeHost(after delay: Duration) {
        let token = UUID()
        volumeHostUnmountID = token
        Task { @MainActor in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard volumeHostUnmountID == token else { return }
            volumeController.hideForSystemHUD()
            try? await Task.sleep(for: .milliseconds(300))
            guard volumeHostUnmountID == token else { return }
            isVolumeHostMounted = false
            volumeHostUnmountID = nil
        }
    }

    /// HUD を更新表示する
    private func showAdjustHUD(kind: AdjustKind, value: Double) {
        // 種類が変わった時のみアニメーションで切り替え、同一種類の連続更新は即時反映
        if adjustHUD?.kind != kind {
            withAnimation(.easeInOut(duration: 0.15)) {
                adjustHUD = AdjustHUD(kind: kind, value: value)
            }
        } else {
            adjustHUD?.value = value
        }
        adjustHUDDismissID = nil
    }

    /// ドラッグ終了後、一定時間で HUD を消す
    private func scheduleAdjustHUDDismiss() {
        let token = UUID()
        adjustHUDDismissID = token
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            await MainActor.run {
                guard adjustHUDDismissID == token else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    adjustHUD = nil
                }
                adjustHUDDismissID = nil
            }
        }
    }

    private func triggerRipple(side: SkipSide, amount: Int) {
        // 連続ダブルタップで秒数を累積
        if var r = skipRipple, r.side == side {
            r.amount += amount
            r.triggerID = UUID()
            skipRipple = r
        } else {
            skipRipple = SkipRipple(side: side, amount: amount)
        }
        // 0.6秒後に消す
        let current = skipRipple?.triggerID
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            await MainActor.run {
                // 同一トリガーなら消す（新しいタップで上書きされた場合は残す）
                if skipRipple?.triggerID == current {
                    skipRipple = nil
                }
            }
        }
    }

    // MARK: - オーバーレイ本体

    private var overlay: some View {
        ZStack {
            topBar
            centerControls
            bottomBar
        }
    }

    // MARK: 上部バー

    private var topBar: some View {
        VStack {
            HStack(spacing: 4) {
                // ミニプレイヤー化
                topBarButton(system: "chevron.down") {
                    coordinator.minimize()
                }

                if let title = vm.videoInfo?.title {
                    Text(title)
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer()
                }

                // 倍速トグル（1× / 2×）
                playbackRateToggle

                // フルスクリーン切替
                topBarButton(
                    system: isFullScreen
                        ? "arrow.down.right.and.arrow.up.left"
                        : "arrow.up.left.and.arrow.down.right"
                ) {
                    onToggleFullScreen?()
                    controller.bumpFade()
                }

                // 設定メニュー（一番端）
                settingsMenu
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(
                LinearGradient(
                    colors: [.black.opacity(0.55), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)
            )

            Spacer()
        }
    }

    /// 上部バー用のボタン。アイコンの見た目サイズは 16pt、当たり判定は 44×44pt。
    private func topBarButton(system: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 1× ↔ 2× のトグル。当たり判定は 44×44pt、見た目は小さめのピル。
    private var playbackRateToggle: some View {
        Button {
            vm.togglePlaybackRate()
            controller.bumpFade()
        } label: {
            Text(AppSettings.formatPlaybackRate(vm.playbackRate))
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.white.opacity(0.18), in: Capsule())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 中央コントロール

    private var centerControls: some View {
        let skipSec = settings.skipIntervalSeconds
        return HStack(spacing: 36) {
            if !vm.playlistQueue.isEmpty {
                // プレイリスト再生時: 前トラック
                playerIconButton(
                    system: "backward.end.fill",
                    size: 28,
                    disabled: vm.playlistIndex == 0
                ) {
                    vm.playPrevious()
                    controller.bumpFade()
                }
            } else {
                // 通常再生時: 設定秒数戻る
                playerIconButton(system: "gobackward.\(skipSec)", size: 30) {
                    vm.skip(by: -Double(skipSec))
                    triggerRipple(side: .left, amount: skipSec)
                    controller.bumpFade()
                }
            }

            // 再生/停止（アイコン 40pt のまま、当たり判定 88×88pt）
            Button {
                togglePlay()
                controller.bumpFade()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 88, height: 88)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("player.playPauseButton")

            if !vm.playlistQueue.isEmpty {
                playerIconButton(
                    system: "forward.end.fill",
                    size: 28,
                    disabled: vm.playlistIndex + 1 >= vm.playlistQueue.count
                ) {
                    vm.playNext()
                    controller.bumpFade()
                }
                .accessibilityIdentifier("player.nextButton")
            } else {
                playerIconButton(system: "goforward.\(skipSec)", size: 30) {
                    vm.skip(by: Double(skipSec))
                    triggerRipple(side: .right, amount: skipSec)
                    controller.bumpFade()
                }
            }
        }
    }

    private func playerIconButton(
        system: String,
        size: CGFloat,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(disabled ? Color.white.opacity(0.35) : .white)
                .frame(width: 72, height: 72)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    // MARK: 下部バー

    private var bottomBar: some View {
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: 2) {
                // スクラブ中はプレビュー側にチャプター名を出す
                if !controller.isScrubbing, let chapter = VideoChapter.current(in: vm.chapters, at: displayedTime) {
                    Button {
                        onShowChapters?()
                        controller.bumpFade()
                    } label: {
                        HStack(spacing: 4) {
                            Text(chapter.title)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: 10) {
                    Text(PlaybackTimeFormatter.string(from: displayedTime))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(minWidth: 40, alignment: .leading)

                    PlayerSeekBar(
                        // プレビュー優先で渡すことで、ドラッグ中もシーク完了待ちの間も同じ値で進捗を描画する
                        currentTime: displayedTime,
                        duration: duration,
                        onScrub: { t in
                            scrubPreviewTime = t
                        },
                        onSeek: { t in
                            guard let player else { return }
                            let target = CMTime(seconds: t, preferredTimescale: 600)
                            // completionHandler でシーク完了を待ってからプレビューと isScrubbing を解除することで、
                            // PeriodicTimeObserver の currentTime が追いつく前に「元の位置に戻る」ちらつきを防ぐ
                            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                                Task { @MainActor in
                                    currentTime = t
                                    scrubPreviewTime = nil
                                    controller.isScrubbing = false
                                    controller.bumpFade()
                                }
                            }
                        },
                        chapters: vm.chapters,
                        storyboard: vm.videoInfo?.storyboard
                    )

                    Text(PlaybackTimeFormatter.string(from: max(duration, 0)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(minWidth: 40, alignment: .trailing)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .padding(.top, 20)
            .background(
                LinearGradient(
                    colors: [.clear, .black.opacity(0.55)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)
            )
        }
    }

    // MARK: 設定メニュー

    private var settingsMenu: some View {
        Menu {
            // 画質（音声のみ・保存済み・非 HLS では非表示）
            if vm.canSelectVideoQuality {
                qualityMenu
            }

            // ループ
            Toggle(isOn: loopingBinding) {
                Label("ループ再生", systemImage: "repeat")
            }

            // 自動再生
            Toggle(isOn: autoPlayNextBinding) {
                Label("自動再生", systemImage: "forward.end.fill")
            }

            // 音声のみ
            Toggle(isOn: audioOnlyBinding) {
                Label("音声のみ", systemImage: vm.isAudioOnly ? "speaker.wave.2.fill" : "video.fill")
            }
            .accessibilityIdentifier("player.audioOnlyToggle")

            // 自動 PiP（音声のみモードでは非表示）
            if !vm.isAudioOnly {
                Toggle(isOn: autoPiPBinding) {
                    Label("自動 PiP", systemImage: "pip.enter")
                }
            }

            Divider()

            // ダウンロード（状態に応じてラベルを出し分ける）
            downloadMenuItem

            // 共有
            if let url = URL(string: "https://youtu.be/\(videoID)") {
                ShareLink(item: url) {
                    Label("共有", systemImage: "square.and.arrow.up")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("player.settingsMenu")
        // Menu を開いている間はオーバーレイを消したくない（Menu を開いた瞬間に親が消えると Menu も閉じる）
        // SwiftUI Menu は開閉フックがないので、Picker/Toggle/Button 各アクションで bumpFade を呼ぶ
    }

    /// 画質を切り替えるサブメニュー（選んだ画質は設定の既定画質にも保存され、次の動画にも効く）。
    private var qualityMenu: some View {
        Menu {
            Button {
                vm.selectVideoQuality(.auto)
                controller.bumpFade()
            } label: {
                if vm.appliedVideoQuality == .auto {
                    Label("自動", systemImage: "checkmark")
                } else {
                    Text("自動")
                }
            }
            .accessibilityIdentifier("player.quality.auto")

            ForEach(vm.availableVideoQualities) { quality in
                Button {
                    vm.selectVideoQuality(quality)
                    controller.bumpFade()
                } label: {
                    if vm.appliedVideoQuality == quality {
                        Label(quality.displayName, systemImage: "checkmark")
                    } else {
                        Text(quality.displayName)
                    }
                }
                .accessibilityIdentifier("player.quality.\(quality.accessibilitySuffix)")
            }
        } label: {
            Label("画質（\(vm.appliedVideoQuality.displayName)）", systemImage: "slider.horizontal.3")
        }
        .accessibilityIdentifier("player.qualityMenu")
    }

    /// 再生中の動画をオフライン保存するメニュー項目。状態に応じて出し分ける。
    @ViewBuilder
    private var downloadMenuItem: some View {
        if let video = vm.currentVideoItem {
            let record = DownloadManager.record(for: video.videoId, in: modelContext)
            if let record, DownloadManager.isPlayableOffline(record) {
                Label("ダウンロード済み", systemImage: "arrow.down.circle.fill")
            } else if DownloadManager.shared.isDownloading(video.videoId) || record?.state == .downloading {
                Label("ダウンロード中…", systemImage: "arrow.down.circle.dotted")
            } else {
                Button {
                    DownloadManager.shared.startDownload(video: video, modelContext: modelContext)
                    controller.bumpFade()
                } label: {
                    Label("ダウンロード", systemImage: "arrow.down.circle")
                }
            }
        }
    }

    // MARK: - ViewModel バインディング

    private var loopingBinding: Binding<Bool> {
        Binding(
            get: { vm.isLooping },
            set: { _ in
                vm.toggleLoop()
                controller.bumpFade()
            }
        )
    }

    private var autoPlayNextBinding: Binding<Bool> {
        Binding(
            get: { vm.autoPlayNext },
            set: { _ in
                vm.toggleAutoPlayNext()
                controller.bumpFade()
            }
        )
    }

    private var autoPiPBinding: Binding<Bool> {
        Binding(
            get: { pipManager.isAutoPiPEnabled },
            set: {
                pipManager.isAutoPiPEnabled = $0
                controller.bumpFade()
            }
        )
    }

    private var audioOnlyBinding: Binding<Bool> {
        Binding(
            get: { vm.isAudioOnly },
            set: { _ in
                vm.toggleAudioOnly()
                controller.bumpFade()
            }
        )
    }

    // MARK: - ヘルパー

    /// 時刻表示に使う値（スクラブ中はプレビュー位置）
    private var displayedTime: Double {
        scrubPreviewTime ?? currentTime
    }

    private func togglePlay() {
        guard let player else { return }
        if player.rate > 0 {
            player.pause()
        } else {
            player.play()
        }
    }

    // MARK: - ライフサイクル

    private func setup() {
        pipManager.isAudioOnly = vm.isAudioOnly
        rebindObservers()
    }

    private func teardown() {
        removeObservers()
        // 画面ごと消えるので待たずに外す。外れる前に隠しておく
        volumeHostUnmountID = nil
        volumeController.hideForSystemHUD()
        isVolumeHostMounted = false
    }

    /// 動画切替時や初回表示時に observer を貼り直す
    private func rebindObservers() {
        removeObservers()
        guard let player else { return }

        // 再生位置監視（0.25 秒間隔）
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            Task { @MainActor in
                // スクラブ中は currentTime を更新しない（つまみのちらつき防止）
                guard !controller.isScrubbing else { return }
                if time.isNumeric {
                    currentTime = time.seconds
                }
                if let d = player.currentItem?.duration, d.isNumeric, d.seconds > 0 {
                    duration = d.seconds
                }
                isPlaying = player.rate > 0
            }
        }

        // rate 変更で isPlaying を即時更新
        rateObserverToken = NotificationCenter.default.addObserver(
            forName: AVPlayer.rateDidChangeNotification,
            object: player,
            queue: .main
        ) { _ in
            Task { @MainActor in
                isPlaying = player.rate > 0
            }
        }

        // バッファリング状態を KVO で監視
        if let item = player.currentItem {
            itemBufferObservation = item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { item, _ in
                Task { @MainActor in
                    // 再生中かつ「追いつけない」時のみバッファ表示
                    isBuffering = !item.isPlaybackLikelyToKeepUp && (vm.player?.rate ?? 0) > 0
                }
            }
        }

        // 初期値
        isPlaying = player.rate > 0
        if let d = player.currentItem?.duration, d.isNumeric {
            duration = d.seconds
        }
        currentTime = player.currentTime().seconds
    }

    private func removeObservers() {
        if let token = timeObserverToken, let player {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
        if let token = rateObserverToken {
            NotificationCenter.default.removeObserver(token)
        }
        rateObserverToken = nil
        itemBufferObservation?.invalidate()
        itemBufferObservation = nil
    }
}
