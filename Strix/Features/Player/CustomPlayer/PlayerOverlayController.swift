//
//  PlayerOverlayController.swift
//  Strix
//
//  Created by Shuya Izumi on 2026/04/22.
//

import Foundation

/// プレイヤーのオーバーレイ表示状態とフェードタイマーを管理する。
/// シークバー操作中・設定メニュー展開中は自動フェードを抑制する。
@MainActor
@Observable
final class PlayerOverlayController {
    /// オーバーレイ（上部バー・中央ボタン・下部シークバー）が見えているか
    var isVisible: Bool = true
    /// シークバー操作中（scrubbing）はフェードを抑制
    var isScrubbing: Bool = false
    /// ⋯ メニュー展開中はフェードを抑制
    var isSettingsOpen: Bool = false

    private var fadeTask: Task<Void, Never>?
    /// 自動フェードまでの時間（テストで短くできる）
    private let fadeDuration: Duration

    init(fadeDuration: Duration = .seconds(3)) {
        self.fadeDuration = fadeDuration
        scheduleFade()
    }

    /// プレイヤー領域がタップされた時の挙動: 表示 ↔ 非表示をトグル
    func tapped() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    /// オーバーレイを表示してフェードタイマーを仕込む
    func show() {
        isVisible = true
        scheduleFade()
    }

    /// オーバーレイを即座に非表示にする
    func hide() {
        isVisible = false
        fadeTask?.cancel()
        fadeTask = nil
    }

    /// ⋯ メニューが開いた。閉じるまで自動フェードを止める
    func settingsMenuOpened() {
        isSettingsOpen = true
        isVisible = true
        fadeTask?.cancel()
        fadeTask = nil
    }

    /// ⋯ メニューが閉じた（項目選択・外側タップ・取り消しのいずれでも呼ばれる）。
    /// 閉じた時点から通常の 3 秒フェードに戻す
    func settingsMenuClosed() {
        isSettingsOpen = false
        if isVisible {
            scheduleFade()
        }
    }

    /// タイマー再セット（操作のたびに呼んで非表示までの 3 秒をリセット）
    func bumpFade() {
        guard isVisible else { return }
        scheduleFade()
    }

    private func scheduleFade() {
        fadeTask?.cancel()
        let duration = fadeDuration
        fadeTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard let self, !Task.isCancelled else { return }
            // スクラブ中・設定展開中はフェードを保留
            if self.isScrubbing || self.isSettingsOpen {
                self.scheduleFade()
                return
            }
            self.isVisible = false
        }
    }
}

/// 再生位置など、再生中に 0.25 秒ごとに変わる状態の置き場所。
/// CustomPlayerView 本体ではなく、時刻・シークバー・再生/停止アイコン・
/// バッファ表示の子ビューだけが読む。本体で読むと更新のたびに body 全体が
/// 作り直され、開いている ⋯ メニューも作り直されて項目タップが効かなくなる。
@MainActor
@Observable
final class PlayerPlaybackClock {
    /// 現在の再生位置（秒）
    var currentTime: Double = 0
    /// 動画の長さ（秒）
    var duration: Double = 0
    /// 再生中かどうか
    var isPlaying: Bool = false
    /// バッファリング中かどうか
    var isBuffering: Bool = false
    /// スクラブ中にユーザーが触っている位置（時刻表示用、nil なら currentTime を表示）
    var scrubPreviewTime: Double? = nil

    /// 時刻表示に使う値（スクラブ中はプレビュー位置）
    var displayedTime: Double {
        scrubPreviewTime ?? currentTime
    }
}
