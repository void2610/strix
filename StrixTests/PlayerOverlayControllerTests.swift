//
//  PlayerOverlayControllerTests.swift
//  StrixTests
//

import Foundation
import Testing
import UIKit
@testable import Strix

@MainActor
struct PlayerOverlayControllerTests {

    @Test func menuOpenSuppressesFadeAndCloseResumesIt() async throws {
        let controller = PlayerOverlayController(fadeDuration: .milliseconds(100))
        controller.settingsMenuOpened()
        try await Task.sleep(for: .milliseconds(250))
        #expect(controller.isVisible)
        #expect(controller.isSettingsOpen)

        // 外側タップ・取り消しでも閉じたことが知らされ、通常のフェードに戻る
        controller.settingsMenuClosed()
        #expect(controller.isVisible)
        try await Task.sleep(for: .milliseconds(250))
        #expect(!controller.isVisible)
        #expect(!controller.isSettingsOpen)
    }

    @Test func fadeHidesOverlayWhenMenuNeverOpened() async throws {
        let controller = PlayerOverlayController(fadeDuration: .milliseconds(100))
        try await Task.sleep(for: .milliseconds(250))
        #expect(!controller.isVisible)
    }

    @Test func scrubbingPostponesFade() async throws {
        let controller = PlayerOverlayController(fadeDuration: .milliseconds(100))
        controller.isScrubbing = true
        try await Task.sleep(for: .milliseconds(250))
        #expect(controller.isVisible)
        controller.isScrubbing = false
        try await Task.sleep(for: .milliseconds(250))
        #expect(!controller.isVisible)
    }
}

@MainActor
struct PlayerPlaybackClockTests {

    @Test func displayedTimePrefersScrubPreview() {
        let clock = PlayerPlaybackClock()
        clock.currentTime = 42
        #expect(clock.displayedTime == 42)
        clock.scrubPreviewTime = 100
        #expect(clock.displayedTime == 100)
        clock.scrubPreviewTime = nil
        #expect(clock.displayedTime == 42)
    }
}

@MainActor
struct PlayerSettingsMenuButtonTests {

    private func makeState(isLooping: Bool) -> PlayerSettingsMenuState {
        PlayerSettingsMenuState(
            canSelectVideoQuality: true,
            appliedVideoQuality: .auto,
            availableVideoQualities: [.p720, .p480],
            isLooping: isLooping,
            autoPlayNext: true,
            isAudioOnly: false,
            isAutoPiPEnabled: true,
            downloadState: .downloadable,
            shareURL: URL(string: "https://youtu.be/example")
        )
    }

    private var actions: PlayerSettingsMenuActions {
        PlayerSettingsMenuActions(
            selectVideoQuality: { _ in },
            toggleLoop: {},
            toggleAutoPlayNext: {},
            toggleAudioOnly: {},
            toggleAutoPiP: {},
            download: {}
        )
    }

    private func loopAction(in menu: UIMenu?) -> UIAction? {
        menu?.children.compactMap { $0 as? UIAction }.first { $0.title == "ループ再生" }
    }

    /// 開いている間は表示内容が変わってもメニューを差し替えず、閉じてから反映する。
    /// 差し替えると開いているメニューの項目タップが取り消されて効かなくなるため。
    @Test func menuIsNotReplacedWhilePresented() {
        var openedCount = 0
        var closedCount = 0
        let coordinator = PlayerSettingsMenuButton.Coordinator(
            onMenuOpened: { openedCount += 1 },
            onMenuClosed: { closedCount += 1 }
        )
        let button = SettingsMenuUIButton(type: .system)
        coordinator.button = button
        coordinator.update(state: makeState(isLooping: false), actions: actions)
        let menuBefore = button.menu
        #expect(loopAction(in: menuBefore)?.state == .off)

        coordinator.menuWillDisplay()
        #expect(openedCount == 1)
        coordinator.update(state: makeState(isLooping: true), actions: actions)
        #expect(button.menu === menuBefore)
        #expect(loopAction(in: button.menu)?.state == .off)

        coordinator.menuWillEnd()
        #expect(closedCount == 1)
        #expect(button.menu !== menuBefore)
        #expect(loopAction(in: button.menu)?.state == .on)
    }

    @Test func menuContainsAllItems() {
        let coordinator = PlayerSettingsMenuButton.Coordinator(onMenuOpened: {}, onMenuClosed: {})
        let button = SettingsMenuUIButton(type: .system)
        coordinator.button = button
        coordinator.update(state: makeState(isLooping: false), actions: actions)
        let titles = button.menu?.children.map(\.title) ?? []
        #expect(titles.contains("画質（自動）"))
        #expect(titles.contains("ループ再生"))
        #expect(titles.contains("自動再生"))
        #expect(titles.contains("音声のみ"))
        #expect(titles.contains("自動 PiP"))
        // ダウンロードと共有は区切り線の下の inline グループに入る
        let inline = button.menu?.children.compactMap { $0 as? UIMenu }.last
        #expect(inline?.children.map(\.title) == ["ダウンロード", "共有"])
    }

    /// 表示内容が同じまま actions だけ差し替えたら、既存メニューの項目は
    /// 作った時点ではなく押した時点の最新の actions を呼ぶ。
    @Test func menuItemsUseLatestActionsAfterReplacement() {
        var oldLoopCount = 0
        var newLoopCount = 0
        var oldQualities: [VideoQuality] = []
        var newQualities: [VideoQuality] = []
        func makeActions(
            loop: @escaping () -> Void,
            quality: @escaping (VideoQuality) -> Void
        ) -> PlayerSettingsMenuActions {
            PlayerSettingsMenuActions(
                selectVideoQuality: quality,
                toggleLoop: loop,
                toggleAutoPlayNext: {},
                toggleAudioOnly: {},
                toggleAutoPiP: {},
                download: {}
            )
        }
        let coordinator = PlayerSettingsMenuButton.Coordinator(onMenuOpened: {}, onMenuClosed: {})
        let button = SettingsMenuUIButton(type: .system)
        coordinator.button = button
        let state = makeState(isLooping: false)
        coordinator.update(
            state: state,
            actions: makeActions(loop: { oldLoopCount += 1 }, quality: { oldQualities.append($0) })
        )
        let menuBefore = button.menu
        // 表示内容は同じまま actions だけ差し替える（メニューは作り直されない）
        coordinator.update(
            state: state,
            actions: makeActions(loop: { newLoopCount += 1 }, quality: { newQualities.append($0) })
        )
        #expect(button.menu === menuBefore)

        // 既存メニューの項目ハンドラを実際に発火させる
        if let loop = loopAction(in: button.menu) {
            UIButton(primaryAction: loop).sendActions(for: .primaryActionTriggered)
        }
        let qualityMenu = button.menu?.children.compactMap { $0 as? UIMenu }
            .first { $0.accessibilityIdentifier == "player.qualityMenu" }
        let p720 = qualityMenu?.children.compactMap { $0 as? UIAction }
            .first { $0.accessibilityIdentifier == "player.quality.720" }
        if let p720 {
            UIButton(primaryAction: p720).sendActions(for: .primaryActionTriggered)
        }

        #expect(oldLoopCount == 0)
        #expect(newLoopCount == 1)
        #expect(oldQualities.isEmpty)
        #expect(newQualities == [.p720])
    }
}
