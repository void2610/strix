//
//  PlayerPiPController.swift
//  Strix
//
//  Created by Shuya Izumi on 2026/07/11.
//

import Foundation
import AVKit

/// AVPlayerLayer に紐づく Picture in Picture を管理する。
/// バックグラウンド移行時の自動 PiP のオンオフ設定を持つ。
@MainActor
@Observable
final class PlayerPiPController: NSObject, AVPictureInPictureControllerDelegate {
    /// 他のアプリやホーム画面へ移ったときに自動で PiP を開始するか（UserDefaults に永続化）。
    /// 未保存の初期値はオンで、従来の自動 PiP と同じ動きにする。
    var isAutoPiPEnabled: Bool = UserDefaults.standard.object(forKey: "isAutoPiPEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isAutoPiPEnabled, forKey: "isAutoPiPEnabled")
            // 再生中の切り替えもその場で効かせる
            updateController()
        }
    }

    @ObservationIgnored private weak var playerLayer: AVPlayerLayer?
    @ObservationIgnored private var controller: AVPictureInPictureController?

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
    private func updateController() {
        guard isAutoPiPEnabled else {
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

    /// PiP から元の再生画面へ復帰する。UI は常設のため即座に完了扱いにする。
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }
}
