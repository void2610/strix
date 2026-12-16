//
//  CustomPlayer+VolumeBrightness.swift
//  Strix
//
//  Created by Shuya Izumi on 2026/07/10.
//

import SwiftUI
import MediaPlayer
import AVFoundation

// MARK: - システム音量コントローラ

/// システム音量を読み書きする。AVAudioSession.outputVolume は読み取り専用のため、
/// 非表示の MPVolumeView 内の UISlider を介して音量を設定する（iOS 標準の手法）。
///
/// MPVolumeView がビュー階層にある間は、物理ボタンを押しても iOS 標準の音量 HUD が出なくなる。
/// そのため MPVolumeView（SystemVolumeHost）は右側の縦ドラッグで音量を変えている間だけ配置し、
/// それ以外のときは外して標準 HUD が出るようにする。
///
/// 外すときは、先にウィンドウ内で isHidden にしてから外す。iOS は MPVolumeView の中のスライダーを
/// 「音量表示」として登録し、ウィンドウの属するシーンで標準 HUD を止める。ウィンドウから外れた瞬間は
/// シーンを辿れないため、いきなり外すとシーンの HUD が止まったまま戻らないことがある（推測。
/// MediaPlayer の逆アセンブルから。実機では未確認）。隠してシーンが分かるうちに「画面に無い」と
/// 伝えることで、標準 HUD を確実に戻す。
@MainActor
final class SystemVolumeController {
    private weak var volumeView: MPVolumeView?

    /// スライダーが使えるようになるまで保持する、最後に要求された音量。
    /// MPVolumeView を置いた直後は UISlider がまだ subviews に無いことがあるため、
    /// ドラッグ最初の値を捨てずに、スライダーが揃った時点で反映する。
    private(set) var pendingVolume: Float?

    /// SystemVolumeHost（UIViewRepresentable）から生成された MPVolumeView を紐付ける
    func attach(_ view: MPVolumeView) {
        volumeView = view
        applyPendingVolume()
    }

    /// SystemVolumeHost がビュー階層から外れたときに紐付けを解除する
    func detach(_ view: MPVolumeView) {
        guard volumeView === view else { return }
        volumeView = nil
        pendingVolume = nil
    }

    /// 標準 HUD を戻すため、MPVolumeView をウィンドウに置いたまま隠す（外す前に呼ぶ）
    func hideForSystemHUD() {
        pendingVolume = nil
        volumeView?.isHidden = true
    }

    /// 音量ドラッグを再開するときに、隠していた MPVolumeView を戻す
    func showForDragging() {
        volumeView?.isHidden = false
    }

    private var slider: UISlider? {
        volumeView?.subviews.compactMap { $0 as? UISlider }.first
    }

    /// 現在のシステム音量（0...1）
    var currentVolume: Float {
        AVAudioSession.sharedInstance().outputVolume
    }

    /// システム音量を設定する（0...1 にクランプ）。
    /// スライダーがまだ無ければ値を保持し、揃ったときに反映する。
    func setVolume(_ value: Float) {
        pendingVolume = min(max(value, 0), 1)
        applyPendingVolume()
        guard pendingVolume != nil else { return }
        // UISlider は次の runloop で subviews に揃うことがあるため、もう一度試す
        Task { @MainActor in
            self.applyPendingVolume()
        }
    }

    /// 保持している音量を、スライダーが使える状態なら反映する。
    /// MPVolumeView がウィンドウに入る前に書くと標準 HUD を抑止できないため、ウィンドウ内にあるときだけ書く。
    func applyPendingVolume() {
        guard let value = pendingVolume,
              volumeView?.window != nil,
              let slider else { return }
        slider.value = value
        pendingVolume = nil
    }
}

/// サブビューの追加やウィンドウへの配置を SystemVolumeController に知らせる MPVolumeView。
/// UISlider が揃った時点で、保持している音量を反映するために使う。
final class ObservedVolumeView: MPVolumeView {
    var onSubviewsChange: (@MainActor () -> Void)?

    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        onSubviewsChange?()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onSubviewsChange?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        onSubviewsChange?()
    }
}

/// 音量制御用の MPVolumeView を画面外に配置する隠しビュー。
/// スライダーを操作可能にするには MPVolumeView がビュー階層に存在する必要がある。
/// ただし置いている間は物理ボタンの標準音量 HUD も出なくなるため、右側の縦ドラッグ中だけ配置する。
struct SystemVolumeHost: UIViewRepresentable {
    let controller: SystemVolumeController

    func makeUIView(context: Context) -> ObservedVolumeView {
        // 画面外に配置する。ビュー階層にある間は標準の音量 HUD が出ないため、
        // ドラッグ中はアプリ自身の HUD（AdjustHUDView）だけが表示される
        let view = ObservedVolumeView(frame: CGRect(x: -2000, y: -2000, width: 1, height: 1))
        view.alpha = 0.0001
        view.isUserInteractionEnabled = false
        view.onSubviewsChange = { [weak controller] in
            controller?.applyPendingVolume()
        }
        controller.attach(view)
        return view
    }

    func updateUIView(_ uiView: ObservedVolumeView, context: Context) {}

    /// dismantleUIView から紐付けを解除できるよう、コントローラを Coordinator として持たせる
    func makeCoordinator() -> SystemVolumeController {
        controller
    }

    static func dismantleUIView(_ uiView: ObservedVolumeView, coordinator: SystemVolumeController) {
        uiView.onSubviewsChange = nil
        // 外れる前に隠しておく（通常は hideForSystemHUD で隠し済み。画面ごと閉じた場合の保険）
        uiView.isHidden = true
        coordinator.detach(uiView)
    }
}

// MARK: - 音量/明るさ HUD モデル

enum AdjustKind {
    case volume
    case brightness
}

/// 音量・明るさ調整時に中央に表示する HUD の状態
struct AdjustHUD: Equatable {
    var kind: AdjustKind
    /// 0...1 の現在値
    var value: Double
}

/// ドラッグ中に表示する音量/明るさインジケータ
struct AdjustHUDView: View {
    let hud: AdjustHUD

    private var iconName: String {
        switch hud.kind {
        case .volume:
            if hud.value <= 0.001 { return "speaker.slash.fill" }
            if hud.value < 0.33 { return "speaker.wave.1.fill" }
            if hud.value < 0.66 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        case .brightness:
            return hud.value < 0.5 ? "sun.min.fill" : "sun.max.fill"
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(height: 26)
                // アイコン幅の変化でレイアウトが揺れないよう固定
                .frame(width: 30)

            // 縦バー
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(.white.opacity(0.25))
                    Capsule()
                        .fill(.white)
                        .frame(height: geo.size.height * CGFloat(min(max(hud.value, 0), 1)))
                }
            }
            .frame(width: 5, height: 90)
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 16)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .allowsHitTesting(false)
    }
}
