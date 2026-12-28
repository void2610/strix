//
//  StrixApp.swift
//  Strix
//
//  Created by Shuya Izumi on 2026/04/07.
//

import SwiftUI
import SwiftData
import AVFoundation
#if !targetEnvironment(macCatalyst)
import ActivityKit
#endif

@main
struct StrixApp: App {
    init() {
        // 消音モードでも音声を再生する（音楽・動画アプリ標準の設定）
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        // Keychain に保存済みのログインクッキーを復元する
        AuthState.shared.loadFromKeychain()
        // 以前のバージョンが残したカスタム Live Activity があれば終了し、標準 Now Playing に一本化する
        #if !targetEnvironment(macCatalyst)
        Task {
            for activity in Activity<StrixActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        #endif
    }

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([WatchedVideo.self, PinnedPlaylist.self, SearchHistory.self, DownloadedVideo.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("ModelContainer の作成に失敗しました: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            RootTabView()
        }
        .modelContainer(sharedModelContainer)
    }
}
