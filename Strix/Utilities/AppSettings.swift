//
//  AppSettings.swift
//  Strix
//
//  アプリ全体の設定値を UserDefaults と同期しつつ単一ソースで管理する。
//

import Foundation
import Observation

/// 設定画面とプレイヤー UI が共通で参照する設定ストア。
/// 未保存時の既定値はすべて現行挙動と一致する。
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    enum Keys {
        static let playbackRate = "playbackRate"
        static let skipIntervalSeconds = "skipIntervalSeconds"
        static let autoPlayNext = "autoPlayNext"
        static let isAutoPiPEnabled = "isAutoPiPEnabled"
        static let resumePlayback = "resumePlayback"
        static let recordWatchHistory = "recordWatchHistory"
        static let disableRecommendations = "disableRecommendations"
        static let isAudioOnly = "isAudioOnly"
        static let defaultVideoQuality = "defaultVideoQuality"
    }

    static let playbackRateOptions: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    static let skipIntervalOptions: [Int] = [5, 10, 15, 30]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isSyncingFromDefaults = false
    @ObservationIgnored nonisolated(unsafe) private var defaultsObserver: NSObjectProtocol?

    /// 既定の再生速度（既定 1.0）
    var playbackRate: Float {
        didSet {
            guard !isSyncingFromDefaults, playbackRate != oldValue else { return }
            defaults.set(playbackRate, forKey: Keys.playbackRate)
        }
    }

    /// スキップ秒数（5 / 10 / 15 / 30、既定 10）
    var skipIntervalSeconds: Int {
        didSet {
            guard !isSyncingFromDefaults, skipIntervalSeconds != oldValue else { return }
            defaults.set(skipIntervalSeconds, forKey: Keys.skipIntervalSeconds)
        }
    }

    /// 次の動画を自動再生（既定 true）
    var autoPlayNext: Bool {
        didSet {
            guard !isSyncingFromDefaults, autoPlayNext != oldValue else { return }
            defaults.set(autoPlayNext, forKey: Keys.autoPlayNext)
        }
    }

    /// バックグラウンドで自動 PiP（既定 true）
    var isAutoPiPEnabled: Bool {
        didSet {
            guard !isSyncingFromDefaults, isAutoPiPEnabled != oldValue else { return }
            defaults.set(isAutoPiPEnabled, forKey: Keys.isAutoPiPEnabled)
        }
    }

    /// 続きから再生（既定 true）
    var resumePlayback: Bool {
        didSet {
            guard !isSyncingFromDefaults, resumePlayback != oldValue else { return }
            defaults.set(resumePlayback, forKey: Keys.resumePlayback)
        }
    }

    /// YouTube の視聴履歴に記録（既定 true）
    var recordWatchHistory: Bool {
        didSet {
            guard !isSyncingFromDefaults, recordWatchHistory != oldValue else { return }
            defaults.set(recordWatchHistory, forKey: Keys.recordWatchHistory)
        }
    }

    /// おすすめを無効化（既定 false）
    var disableRecommendations: Bool {
        didSet {
            guard !isSyncingFromDefaults, disableRecommendations != oldValue else { return }
            defaults.set(disableRecommendations, forKey: Keys.disableRecommendations)
        }
    }

    /// 音声のみモード（既定 false）
    var isAudioOnly: Bool {
        didSet {
            guard !isSyncingFromDefaults, isAudioOnly != oldValue else { return }
            defaults.set(isAudioOnly, forKey: Keys.isAudioOnly)
        }
    }

    /// 既定の動画画質（既定 .auto）
    var defaultVideoQuality: VideoQuality {
        didSet {
            guard !isSyncingFromDefaults, defaultVideoQuality != oldValue else { return }
            defaults.set(defaultVideoQuality.rawValue, forKey: Keys.defaultVideoQuality)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedRate = defaults.float(forKey: Keys.playbackRate)
        self.playbackRate = storedRate.isZero ? 1.0 : storedRate
        let storedSkip = defaults.integer(forKey: Keys.skipIntervalSeconds)
        self.skipIntervalSeconds = Self.skipIntervalOptions.contains(storedSkip) ? storedSkip : 10
        self.autoPlayNext = defaults.object(forKey: Keys.autoPlayNext) as? Bool ?? true
        self.isAutoPiPEnabled = defaults.object(forKey: Keys.isAutoPiPEnabled) as? Bool ?? true
        self.resumePlayback = defaults.object(forKey: Keys.resumePlayback) as? Bool ?? true
        self.recordWatchHistory = defaults.object(forKey: Keys.recordWatchHistory) as? Bool ?? true
        self.disableRecommendations = defaults.bool(forKey: Keys.disableRecommendations)
        self.isAudioOnly = defaults.bool(forKey: Keys.isAudioOnly)
        let storedQuality = defaults.integer(forKey: Keys.defaultVideoQuality)
        self.defaultVideoQuality = VideoQuality(rawValue: storedQuality) ?? .auto

        // @AppStorage や外部からの UserDefaults 変更にも追従する
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: .main
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.syncFromDefaults() }
            } else {
                Task { @MainActor [weak self] in self?.syncFromDefaults() }
            }
        }
    }

    deinit {
        if let obs = defaultsObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    /// UserDefaults の現在値を読み直す。外部から直接書き換えられた場合でも単一状態を保つ。
    func syncFromDefaults() {
        isSyncingFromDefaults = true
        defer { isSyncingFromDefaults = false }

        let storedRate = defaults.float(forKey: Keys.playbackRate)
        let newRate: Float = storedRate.isZero ? 1.0 : storedRate
        if playbackRate != newRate { playbackRate = newRate }

        let storedSkip = defaults.integer(forKey: Keys.skipIntervalSeconds)
        let newSkip = Self.skipIntervalOptions.contains(storedSkip) ? storedSkip : 10
        if skipIntervalSeconds != newSkip { skipIntervalSeconds = newSkip }

        let newAutoPlayNext = defaults.object(forKey: Keys.autoPlayNext) as? Bool ?? true
        if autoPlayNext != newAutoPlayNext { autoPlayNext = newAutoPlayNext }

        let newAutoPiP = defaults.object(forKey: Keys.isAutoPiPEnabled) as? Bool ?? true
        if isAutoPiPEnabled != newAutoPiP { isAutoPiPEnabled = newAutoPiP }

        let newResume = defaults.object(forKey: Keys.resumePlayback) as? Bool ?? true
        if resumePlayback != newResume { resumePlayback = newResume }

        let newRecordHistory = defaults.object(forKey: Keys.recordWatchHistory) as? Bool ?? true
        if recordWatchHistory != newRecordHistory { recordWatchHistory = newRecordHistory }

        let newDisableRec = defaults.bool(forKey: Keys.disableRecommendations)
        if disableRecommendations != newDisableRec { disableRecommendations = newDisableRec }

        let newAudioOnly = defaults.bool(forKey: Keys.isAudioOnly)
        if isAudioOnly != newAudioOnly { isAudioOnly = newAudioOnly }

        let storedQuality = defaults.integer(forKey: Keys.defaultVideoQuality)
        let newQuality = VideoQuality(rawValue: storedQuality) ?? .auto
        if defaultVideoQuality != newQuality { defaultVideoQuality = newQuality }
    }

    /// 再生速度をコンパクトに表示する（1.0 → "1×", 2.0 → "2×", 1.5 → "1.5×", 0.75 → "0.75×"）
    static func formatPlaybackRate(_ rate: Float) -> String {
        if rate == floor(rate) {
            return "\(Int(rate))×"
        }
        let roundedTwo = (rate * 100).rounded() / 100
        if roundedTwo * 10 == floor(roundedTwo * 10) {
            return String(format: "%.1f×", roundedTwo)
        }
        return String(format: "%.2f×", roundedTwo)
    }
}
