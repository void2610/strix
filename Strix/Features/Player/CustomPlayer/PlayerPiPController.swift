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

    /// バックグラウンドで PiP が始まった（自動 PiP）場合も、戻ったときに止める。
    /// アプリ内で手動開始した場合は止めない。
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
/// バックグラウンド移行時の自動 PiP と、手動ボタンからの開始/停止に対応する。
/// PiP 中にアプリへ戻ってきたら PiP を終了し、アプリ内のプレイヤーで再生を続ける。
@MainActor
@Observable
final class PlayerPiPController: NSObject, AVPictureInPictureControllerDelegate {
    private(set) var isSupported = AVPictureInPictureController.isPictureInPictureSupported()
    /// PiP 実行中か（ボタンのアイコン切替に使う）
    private(set) var isActive = false
    /// PiP を実際に開始できる状態か（映像トラック・layer 準備が整っているか）
    private(set) var isPossible = false

    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var possibleObservation: NSKeyValueObservation?
    @ObservationIgnored private var returnStopPolicy = PiPReturnStopPolicy()
    @ObservationIgnored nonisolated(unsafe) private var notificationTokens: [NSObjectProtocol] = []

    override init() {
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
        ]
    }

    deinit {
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }

    /// AVPlayerLayer 生成後に PiP コントローラを構築する。同一 layer に対しては再構築しない。
    func configure(with layer: AVPlayerLayer) {
        guard isSupported, controller?.playerLayer !== layer else { return }
        guard let pipController = AVPictureInPictureController(playerLayer: layer) else { return }
        pipController.delegate = self
        // アプリがバックグラウンドへ移行した際に自動で PiP を開始する
        pipController.canStartPictureInPictureAutomaticallyFromInline = true
        possibleObservation = pipController.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] observed, _ in
            let possible = observed.isPictureInPicturePossible
            Task { @MainActor in self?.isPossible = possible }
        }
        controller = pipController
    }

    /// 手動 PiP ボタンから呼ぶ。実行中なら停止、そうでなければ開始する。
    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else {
            controller.startPictureInPicture()
        }
    }

    // MARK: - AVPictureInPictureControllerDelegate

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isActive = true
            self.returnStopPolicy.piPDidStart(appInBackground: UIApplication.shared.applicationState == .background)
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isActive = false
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
