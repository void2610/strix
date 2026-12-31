//
//  PlayerSettingsMenuButton.swift
//  Strix
//

import UIKit
import SwiftUI

/// ⋯ メニューの表示内容。変わったときだけ UIMenu を作り直すための比較用。
struct PlayerSettingsMenuState: Equatable {
    enum DownloadState: Equatable {
        /// ダウンロード項目を出さない
        case hidden
        case downloadable
        case downloading
        case downloaded
    }

    var canSelectVideoQuality: Bool
    var appliedVideoQuality: VideoQuality
    var availableVideoQualities: [VideoQuality]
    var isLooping: Bool
    var autoPlayNext: Bool
    var isAudioOnly: Bool
    var isAutoPiPEnabled: Bool
    var downloadState: DownloadState
    var shareURL: URL?
}

/// ⋯ メニューの各項目を選んだときの処理。
struct PlayerSettingsMenuActions {
    var selectVideoQuality: (VideoQuality) -> Void
    var toggleLoop: () -> Void
    var toggleAutoPlayNext: () -> Void
    var toggleAudioOnly: () -> Void
    var toggleAutoPiP: () -> Void
    var download: () -> Void
}

/// プレイヤー右上の ⋯ ボタンとそのメニュー。
///
/// SwiftUI の Menu ではなく UIButton + UIMenu を使う理由:
/// - SwiftUI Menu は親ビューの再描画で中身が作り直され、開いている間の
///   項目タップが取り消されて効かなくなることがある。UIMenu は表示内容が
///   変わったときだけ、しかも閉じている間にだけ差し替える。
/// - 開閉を willDisplayMenuFor / willEndFor で正確に知れるため、開いている間
///   オーバーレイの自動フェードを止め、閉じたら通常のフェードに戻せる。
///   SwiftUI Menu には開閉フックが無く、推測で検知すると外側タップで閉じた
///   場合などに表示が残り続ける。
struct PlayerSettingsMenuButton: UIViewRepresentable {
    var state: PlayerSettingsMenuState
    var actions: PlayerSettingsMenuActions
    var onMenuOpened: () -> Void
    var onMenuClosed: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onMenuOpened: onMenuOpened, onMenuClosed: onMenuClosed)
    }

    func makeUIView(context: Context) -> SettingsMenuUIButton {
        let button = SettingsMenuUIButton(type: .system)
        button.setImage(
            UIImage(
                systemName: "ellipsis",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
            ),
            for: .normal
        )
        button.tintColor = .white
        button.showsMenuAsPrimaryAction = true
        button.accessibilityIdentifier = "player.settingsMenu"
        button.coordinator = context.coordinator
        context.coordinator.button = button
        context.coordinator.update(state: state, actions: actions)
        return button
    }

    func updateUIView(_ button: SettingsMenuUIButton, context: Context) {
        context.coordinator.onMenuOpened = onMenuOpened
        context.coordinator.onMenuClosed = onMenuClosed
        context.coordinator.update(state: state, actions: actions)
    }

    @MainActor
    final class Coordinator {
        weak var button: SettingsMenuUIButton?
        var onMenuOpened: () -> Void
        var onMenuClosed: () -> Void
        private var appliedState: PlayerSettingsMenuState?
        private var pendingState: PlayerSettingsMenuState?
        private var actions: PlayerSettingsMenuActions?
        private(set) var isMenuPresented = false
        /// メニューが閉じ切ってから出す共有シートの URL（閉じる最中に出すと表示されない）
        private var pendingShareURL: URL?
        private var dismissalAnimator: UIContextMenuInteractionAnimating?

        init(onMenuOpened: @escaping () -> Void, onMenuClosed: @escaping () -> Void) {
            self.onMenuOpened = onMenuOpened
            self.onMenuClosed = onMenuClosed
        }

        func update(state: PlayerSettingsMenuState, actions: PlayerSettingsMenuActions) {
            self.actions = actions
            guard state != appliedState else {
                pendingState = nil
                return
            }
            // 開いている間に差し替えると項目タップが取り消されるため、閉じてから反映する
            if isMenuPresented {
                pendingState = state
            } else {
                apply(state)
            }
        }

        func menuWillDisplay() {
            isMenuPresented = true
            onMenuOpened()
        }

        func menuWillEnd(animator: UIContextMenuInteractionAnimating? = nil) {
            isMenuPresented = false
            if let pendingState {
                self.pendingState = nil
                apply(pendingState)
            }
            onMenuClosed()
            dismissalAnimator = animator
            if let animator {
                animator.addCompletion { [weak self] in
                    self?.dismissalAnimator = nil
                    self?.presentPendingShare()
                }
            } else {
                presentPendingShare()
            }
        }

        /// 共有シートはメニューが閉じ切ってから出す
        func requestShare(url: URL) {
            pendingShareURL = url
            if !isMenuPresented, dismissalAnimator == nil {
                presentPendingShare()
            }
        }

        private func presentPendingShare() {
            guard let url = pendingShareURL, let button else { return }
            pendingShareURL = nil
            Self.presentShareSheet(url: url, from: button)
        }

        private func apply(_ state: PlayerSettingsMenuState) {
            guard let button else { return }
            appliedState = state
            button.menu = makeMenu(state: state, button: button)
        }

        private func makeMenu(
            state: PlayerSettingsMenuState,
            button: UIButton
        ) -> UIMenu {
            var children: [UIMenuElement] = []

            // 画質（音声のみ・保存済み・非 HLS では非表示）
            if state.canSelectVideoQuality {
                children.append(qualityMenu(state: state))
            }

            children.append(toggleAction(
                title: "ループ再生",
                systemImage: "repeat",
                isOn: state.isLooping,
                handler: { $0.toggleLoop() }
            ))
            children.append(toggleAction(
                title: "自動再生",
                systemImage: "forward.end.fill",
                isOn: state.autoPlayNext,
                handler: { $0.toggleAutoPlayNext() }
            ))
            let audioOnly = toggleAction(
                title: "音声のみ",
                systemImage: state.isAudioOnly ? "speaker.wave.2.fill" : "video.fill",
                isOn: state.isAudioOnly,
                handler: { $0.toggleAudioOnly() }
            )
            audioOnly.accessibilityIdentifier = "player.audioOnlyToggle"
            children.append(audioOnly)

            // 自動 PiP（音声のみモードでは非表示）
            if !state.isAudioOnly {
                children.append(toggleAction(
                    title: "自動 PiP",
                    systemImage: "pip.enter",
                    isOn: state.isAutoPiPEnabled,
                    handler: { $0.toggleAutoPiP() }
                ))
            }

            // ダウンロードと共有は区切り線の下に置く
            var bottomChildren: [UIMenuElement] = []
            switch state.downloadState {
            case .hidden:
                break
            case .downloaded:
                bottomChildren.append(disabledAction(title: "ダウンロード済み", systemImage: "arrow.down.circle.fill"))
            case .downloading:
                bottomChildren.append(disabledAction(title: "ダウンロード中…", systemImage: "arrow.down.circle.dotted"))
            case .downloadable:
                bottomChildren.append(UIAction(
                    title: "ダウンロード",
                    image: UIImage(systemName: "arrow.down.circle")
                ) { [weak self] _ in
                    self?.actions?.download()
                })
            }
            if let shareURL = state.shareURL {
                bottomChildren.append(UIAction(
                    title: "共有",
                    image: UIImage(systemName: "square.and.arrow.up")
                ) { [weak self] _ in
                    guard let self else { return }
                    // 表示後に共有先が変わっていたら最新の URL を使う
                    let url = self.pendingState?.shareURL ?? self.appliedState?.shareURL ?? shareURL
                    self.requestShare(url: url)
                })
            }
            if !bottomChildren.isEmpty {
                children.append(UIMenu(options: .displayInline, children: bottomChildren))
            }

            return UIMenu(children: children)
        }

        /// 画質を切り替えるサブメニュー（選んだ画質は設定の既定画質にも保存され、次の動画にも効く）。
        private func qualityMenu(
            state: PlayerSettingsMenuState
        ) -> UIMenu {
            var children: [UIMenuElement] = []
            let auto = UIAction(
                title: VideoQuality.auto.displayName,
                state: state.appliedVideoQuality == .auto ? .on : .off
            ) { [weak self] _ in
                self?.actions?.selectVideoQuality(.auto)
            }
            auto.accessibilityIdentifier = "player.quality.auto"
            children.append(auto)
            for quality in state.availableVideoQualities {
                let action = UIAction(
                    title: quality.displayName,
                    state: state.appliedVideoQuality == quality ? .on : .off
                ) { [weak self] _ in
                    self?.actions?.selectVideoQuality(quality)
                }
                action.accessibilityIdentifier = "player.quality.\(quality.accessibilitySuffix)"
                children.append(action)
            }
            let menu = UIMenu(
                title: "画質（\(state.appliedVideoQuality.displayName)）",
                image: UIImage(systemName: "slider.horizontal.3"),
                children: children
            )
            menu.accessibilityIdentifier = "player.qualityMenu"
            return menu
        }

        /// 項目の処理はメニューを作った時点ではなく、押した時点の最新の actions を使う。
        /// 表示内容が同じまま actions だけ差し替わるとメニューは作り直されないため。
        private func toggleAction(
            title: String,
            systemImage: String,
            isOn: Bool,
            handler: @escaping (PlayerSettingsMenuActions) -> Void
        ) -> UIAction {
            UIAction(
                title: title,
                image: UIImage(systemName: systemImage),
                state: isOn ? .on : .off
            ) { [weak self] _ in
                guard let actions = self?.actions else { return }
                handler(actions)
            }
        }

        private func disabledAction(title: String, systemImage: String) -> UIAction {
            UIAction(
                title: title,
                image: UIImage(systemName: systemImage),
                attributes: .disabled
            ) { _ in }
        }

        private static func presentShareSheet(url: URL, from button: UIButton) {
            let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            // iPad では吹き出しの起点が要る
            activity.popoverPresentationController?.sourceView = button
            activity.popoverPresentationController?.sourceRect = button.bounds
            var presenter = button.window?.rootViewController
            while let presented = presenter?.presentedViewController {
                presenter = presented
            }
            presenter?.present(activity, animated: true)
        }
    }
}

/// メニューの開閉を Coordinator へ知らせる UIButton。
final class SettingsMenuUIButton: UIButton {
    weak var coordinator: PlayerSettingsMenuButton.Coordinator?

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: UIContextMenuInteractionAnimating?
    ) {
        // UIControl の同メソッドは NS_REQUIRES_SUPER（呼ばないと開閉が不安定になりうる）
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        coordinator?.menuWillDisplay()
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: UIContextMenuInteractionAnimating?
    ) {
        coordinator?.menuWillEnd(animator: animator)
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
    }
}
