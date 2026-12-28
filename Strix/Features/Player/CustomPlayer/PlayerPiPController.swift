//
//  PlayerPiPController.swift
//  Strix
//
//  Created by Shuya Izumi on 2026/07/11.
//

import Foundation
import AVKit
import UIKit

/// PiP 中にアプリへ戻ってきたら PiP を止めるかどうかの判定。
/// 通知センター等の開閉（inactive ⇄ active）では止めず、
/// バックグラウンドへ移ってから戻ったときだけ止める。
struct PiPReturnStopPolicy {
    private(set) var shouldStopOnReturn = false

    /// バックグラウンドへ移った時点で PiP 中なら、戻ったときに止める。
    mutating func appDidEnterBackground(isPiPActive: Bool) {
        if isPiPActive {
            shouldStopOnReturn = true
        }
    }

    /// バックグラウンドへ移った後に自動 PiP が始まった場合も、戻ったときに止める。
    mutating func piPDidStart(appInBackground: Bool) {
        if appInBackground {
            shouldStopOnReturn = true
        }
    }

    /// 前面へ戻って active になったときに PiP を止めるべきかを返し、判定を消費する。
    mutating func appDidBecomeActive() -> Bool {
        defer { shouldStopOnReturn = false }
        return shouldStopOnReturn
    }

    /// PiP が終わったら（閉じるボタン等）判定を捨てる。
    mutating func piPDidStop() {
        shouldStopOnReturn = false
    }
}

/// AVPlayerLayer に紐づく Picture in Picture を管理する。
/// バックグラウンド移行時の自動 PiP のオンオフ設定を持つ。
/// PiP 中にアプリへ戻ってきたら PiP を終了し、アプリ内のプレイヤーで再生を続ける。
@MainActor
@Observable
final class PlayerPiPController: NSObject, AVPictureInPictureControllerDelegate {
    /// 他のアプリやホーム画面へ移ったときに自動で PiP を開始するか（AppSettings / UserDefaults と共有）。
    /// 未保存の初期値はオンで、従来の自動 PiP と同じ動きにする。
    var isAutoPiPEnabled: Bool {
        get { settings.isAutoPiPEnabled }
        set {
            settings.isAutoPiPEnabled = newValue
            // 再生中の切り替えもその場で効かせる
            updateController()
        }
    }

    /// 音声のみモード中は映像トラックが無いため PiP を無効化する
    var isAudioOnly: Bool = false {
        didSet {
            guard isAudioOnly != oldValue else { return }
            updateController()
        }
    }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private weak var playerLayer: AVPlayerLayer?
    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var returnStopPolicy = PiPReturnStopPolicy()
    @ObservationIgnored nonisolated(unsafe) private var notificationTokens: [NSObjectProtocol] = []

    init(settings: AppSettings = .shared) {
        self.settings = settings
        settings.syncFromDefaults()
        super.init()
        let center = NotificationCenter.default
        notificationTokens = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.returnStopPolicy.appDidEnterBackground(isPiPActive: self.controller?.isPictureInPictureActive == true)
                }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    // 同じプレイヤーのまま PiP だけ止めるので、再生/一時停止の状態はそのまま続く
                    // willEnterForeground の時点では stopPictureInPicture が効かないため active 化で止める
                    if self.returnStopPolicy.appDidBecomeActive() {
                        self.controller?.stopPictureInPicture()
                    }
                }
            },
            // 再生中に設定画面で isAutoPiPEnabled が変更された場合も即座に PiP コントローラへ反映する
            center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.settings.syncFromDefaults()
                    self.updateController()
                }
            },
        ]
    }

    deinit {
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }

    /// AVPlayerLayer 生成後に PiP コントローラを構築する。同一 layer に対しては再構築しない。
    func configure(with layer: AVPlayerLayer) {
        guard playerLayer !== layer else { return }
        playerLayer = layer
        controller = nil
        updateController()
    }

    /// 設定に応じて PiP コントローラの有無を合わせる。
    /// オフではコントローラを持たない（canStartPictureInPictureAutomaticallyFromInline を
    /// false にしても audiovisualBackgroundPlaybackPolicy により PiP が始まるため）。
    func syncControllerWithSettings() {
        updateController()
    }

    private func updateController() {
        guard isAutoPiPEnabled, !isAudioOnly else {
            if controller?.isPictureInPictureActive == true {
                controller?.stopPictureInPicture()
            }
            controller = nil
            return
        }
        guard controller == nil, let playerLayer,
              let pipController = AVPictureInPictureController(playerLayer: playerLayer) else { return }
        pipController.delegate = self
        // アプリがバックグラウンドへ移行した際に自動で PiP を開始する
        pipController.canStartPictureInPictureAutomaticallyFromInline = true
        controller = pipController
    }

    // MARK: - AVPictureInPictureControllerDelegate

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.returnStopPolicy.piPDidStart(appInBackground: UIApplication.shared.applicationState == .background)
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.returnStopPolicy.piPDidStop()
        }
    }

    /// PiP から元の再生画面へ復帰する。UI は常設のため即座に完了扱いにする。
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        Task { @MainActor in self.returnStopPolicy.piPDidStop() }
        completionHandler(true)
    }
}
