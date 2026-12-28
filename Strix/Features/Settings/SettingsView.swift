//
//  SettingsView.swift
//  Strix
//
//  ログイン有無にかかわらず開ける独立した設定画面。
//

import SwiftUI

struct SettingsView: View {
    @State private var settings: AppSettings

    init(settings: AppSettings = .shared) {
        _settings = State(initialValue: settings)
    }

    var body: some View {
        @Bindable var settings = settings

        List {
            Section("再生") {
                Picker("既定の画質", selection: $settings.defaultVideoQuality) {
                    ForEach([VideoQuality.auto] + VideoQuality.fixedQualities) { quality in
                        Text(quality.displayName).tag(quality)
                    }
                }
                .accessibilityIdentifier("settings.defaultVideoQuality")

                Picker("既定の再生速度", selection: $settings.playbackRate) {
                    ForEach(AppSettings.playbackRateOptions, id: \.self) { rate in
                        Text(Self.pickerRateLabel(rate)).tag(rate)
                    }
                }
                .accessibilityIdentifier("settings.playbackRate")

                Picker("スキップ秒数", selection: $settings.skipIntervalSeconds) {
                    ForEach(AppSettings.skipIntervalOptions, id: \.self) { seconds in
                        Text("\(seconds)秒").tag(seconds)
                    }
                }
                .accessibilityIdentifier("settings.skipInterval")

                Toggle("次の動画を自動再生", isOn: $settings.autoPlayNext)
                    .accessibilityIdentifier("settings.autoPlayNext")

                Toggle("続きから再生", isOn: $settings.resumePlayback)
                    .accessibilityIdentifier("settings.resumePlayback")

                Toggle("バックグラウンドで自動 PiP", isOn: $settings.isAutoPiPEnabled)
                    .accessibilityIdentifier("settings.autoPiP")
            }

            Section("表示・フィード") {
                Toggle("おすすめを無効化", isOn: $settings.disableRecommendations)
                    .accessibilityIdentifier("settings.disableRecommendations")
            }

            Section("プライバシー・履歴") {
                Toggle("YouTube の視聴履歴に記録", isOn: $settings.recordWatchHistory)
                    .accessibilityIdentifier("settings.recordWatchHistory")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("設定")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func pickerRateLabel(_ rate: Float) -> String {
        if rate == 1.0 { return "1.0×" }
        if rate == 2.0 { return "2.0×" }
        return AppSettings.formatPlaybackRate(rate)
    }
}
