//
//  NowPlayingManagerTests.swift
//  StrixTests
//

import AVFoundation
import MediaPlayer
import Testing
import UIKit
@testable import Strix

// MARK: - NowPlayingManager ユニットテスト (#47)

@MainActor
struct NowPlayingManagerTests {

    private func makeTestImage(width: Int, height: Int, color: UIColor = .red) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        return renderer.image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func makeNoopBackgroundTask() -> @MainActor (String) -> BackgroundTaskToken {
        { name in
            BackgroundTaskToken(
                name: name,
                begin: { _, _ in .invalid },
                end: { _ in }
            )
        }
    }

    @Test func delayedArtworkFromPreviousTrackDoesNotOverwriteNextTrack() async {
        var published: [[String: Any]?] = []
        let imageA = makeTestImage(width: 10, height: 10, color: .red)
        let imageB = makeTestImage(width: 20, height: 20, color: .blue)
        var trackAContinuation: CheckedContinuation<UIImage, Error>?

        let manager = NowPlayingManager(
            registerSystemObservers: false,
            nowPlayingInfoSink: { published.append($0) },
            cachedArtworkProvider: { _ in nil },
            artworkFetcher: { url in
                if url.absoluteString.contains("trackA") {
                    return try await withCheckedThrowingContinuation { cont in
                        trackAContinuation = cont
                    }
                }
                return imageB
            },
            artworkRetryDelay: .zero,
            positionUpdateInterval: .seconds(60),
            makeBackgroundTask: makeNoopBackgroundTask()
        )
        defer { manager.stop() }

        let playerA = AVPlayer()
        let playerB = AVPlayer()

        manager.start(player: playerA, title: "曲A", artist: "チャンネルA", thumbnailURL: "https://example.com/trackA.jpg")
        // 曲Aの取得タスクが suspend するまで譲る
        await Task.yield()

        // 曲Aの画像が返る前に曲Bへ切り替える
        manager.start(player: playerB, title: "曲B", artist: "チャンネルB", thumbnailURL: "https://example.com/trackB.jpg")
        try? await Task.sleep(for: .milliseconds(30))

        // 遅延して曲Aの応答が返ってきても無視されること
        trackAContinuation?.resume(returning: imageA)
        try? await Task.sleep(for: .milliseconds(30))

        let latest = published.last.flatMap { $0 }
        #expect(latest?[MPMediaItemPropertyTitle] as? String == "曲B")
        #expect(latest?[MPMediaItemPropertyArtist] as? String == "チャンネルB")
        let artwork = latest?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork
        #expect(artwork?.bounds.size == CGSize(width: 20, height: 20))
    }

    @Test func positionUpdatePreservesTitleArtistAndArtwork() {
        var published: [[String: Any]?] = []
        let cached = makeTestImage(width: 30, height: 30, color: .green)

        let manager = NowPlayingManager(
            registerSystemObservers: false,
            nowPlayingInfoSink: { published.append($0) },
            cachedArtworkProvider: { _ in cached },
            artworkFetcher: { _ in Issue.record("キャッシュ済みなので取得不要"); return cached },
            artworkRetryDelay: .zero,
            positionUpdateInterval: .seconds(60),
            makeBackgroundTask: makeNoopBackgroundTask()
        )
        defer { manager.stop() }

        let player = AVPlayer(playerItem: AVPlayerItem(url: URL(string: "https://example.com/video.m3u8")!))
        manager.start(player: player, title: "テスト曲", artist: "テストチャンネル", thumbnailURL: "https://example.com/thumb.jpg")
        #expect(published.count == 1)

        manager.refreshPlaybackPosition()
        #expect(published.count == 2)

        let latest = published.last.flatMap { $0 }
        #expect(latest?[MPMediaItemPropertyTitle] as? String == "テスト曲")
        #expect(latest?[MPMediaItemPropertyArtist] as? String == "テストチャンネル")
        let artwork = latest?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork
        #expect(artwork?.bounds.size == CGSize(width: 30, height: 30))
        #expect(latest?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 0)
        #expect(latest?[MPNowPlayingInfoPropertyPlaybackRate] != nil)
    }

    @Test func firstTrackPublishesImmediatelyAndSubsequentTrackWaitsAtomicallyWithoutMixingPosition() async {
        var published: [[String: Any]?] = []
        let imageA = makeTestImage(width: 12, height: 12, color: .red)
        let imageB = makeTestImage(width: 24, height: 24, color: .blue)
        var trackBContinuation: CheckedContinuation<UIImage, Error>?

        let manager = NowPlayingManager(
            registerSystemObservers: false,
            nowPlayingInfoSink: { published.append($0) },
            cachedArtworkProvider: { url in
                url.absoluteString.contains("trackA") ? imageA : nil
            },
            artworkFetcher: { _ in
                try await withCheckedThrowingContinuation { cont in
                    trackBContinuation = cont
                }
            },
            artworkRetryDelay: .zero,
            artworkTransitionTimeout: .seconds(1),
            positionUpdateInterval: .seconds(60),
            makeBackgroundTask: makeNoopBackgroundTask()
        )
        defer { manager.stop() }

        // 最初の 1 曲はすぐ出す
        manager.start(player: AVPlayer(), title: "曲A", artist: "ChA", thumbnailURL: "https://example.com/trackA.jpg")
        #expect(published.count == 1)
        #expect(published.last.flatMap { $0 }?[MPMediaItemPropertyTitle] as? String == "曲A")
        #expect((published.last.flatMap { $0 }?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)?.bounds.size == CGSize(width: 12, height: 12))

        // 前の曲の表示がある状態で曲Bへ切り替え: 待機中は前の表示を保ち、位置更新も混ぜない
        let playerB = AVPlayer(playerItem: AVPlayerItem(url: URL(string: "https://example.com/b.m3u8")!))
        manager.start(player: playerB, title: "曲B", artist: "ChB", thumbnailURL: "https://example.com/trackB.jpg")
        #expect(published.count == 1)
        #expect(manager.currentInfo[MPMediaItemPropertyTitle] as? String == "曲A")
        #expect((manager.currentInfo[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)?.bounds.size == CGSize(width: 12, height: 12))

        // 待機中に位置更新が走っても前の表示を書き換えない
        manager.refreshPlaybackPosition()
        #expect(published.count == 1)
        #expect(manager.currentInfo[MPMediaItemPropertyTitle] as? String == "曲A")

        // 1 秒以内に画像が届くと、題名・チャンネル名・ジャケットが同時に差し替わる（ジャケット無しの瞬間がない）
        await Task.yield()
        trackBContinuation?.resume(returning: imageB)
        try? await Task.sleep(for: .milliseconds(30))

        #expect(published.count == 2)
        let resolvedB = published.last.flatMap { $0 }
        #expect(resolvedB?[MPMediaItemPropertyTitle] as? String == "曲B")
        #expect(resolvedB?[MPMediaItemPropertyArtist] as? String == "ChB")
        #expect((resolvedB?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)?.bounds.size == CGSize(width: 24, height: 24))
    }

    @Test func subsequentTrackPublishesTitleAfterTimeoutThenAppendsArtwork() async {
        var published: [[String: Any]?] = []
        let imageA = makeTestImage(width: 12, height: 12, color: .red)
        let imageB = makeTestImage(width: 28, height: 28, color: .green)
        var trackBContinuation: CheckedContinuation<UIImage, Error>?

        let manager = NowPlayingManager(
            registerSystemObservers: false,
            nowPlayingInfoSink: { published.append($0) },
            cachedArtworkProvider: { url in
                url.absoluteString.contains("trackA") ? imageA : nil
            },
            artworkFetcher: { _ in
                try await withCheckedThrowingContinuation { cont in
                    trackBContinuation = cont
                }
            },
            artworkRetryDelay: .zero,
            artworkTransitionTimeout: .milliseconds(50),
            positionUpdateInterval: .seconds(60),
            makeBackgroundTask: makeNoopBackgroundTask()
        )
        defer { manager.stop() }

        manager.start(player: AVPlayer(), title: "曲A", artist: "ChA", thumbnailURL: "https://example.com/trackA.jpg")
        manager.start(player: AVPlayer(), title: "曲B", artist: "ChB", thumbnailURL: "https://example.com/trackB.jpg")

        // タイムアウト経過 → 前のジャケットを混ぜずに題名・チャンネル名を先に出す
        try? await Task.sleep(for: .milliseconds(100))
        let timedOutB = published.last.flatMap { $0 }
        #expect(timedOutB?[MPMediaItemPropertyTitle] as? String == "曲B")
        #expect(timedOutB?[MPMediaItemPropertyArtist] as? String == "ChB")
        #expect(timedOutB?[MPMediaItemPropertyArtwork] == nil)

        // あとから画像が届いたら追加で反映される
        trackBContinuation?.resume(returning: imageB)
        try? await Task.sleep(for: .milliseconds(30))
        let withArtworkB = published.last.flatMap { $0 }
        #expect(withArtworkB?[MPMediaItemPropertyTitle] as? String == "曲B")
        #expect((withArtworkB?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)?.bounds.size == CGSize(width: 28, height: 28))
    }

    @Test func artworkFetchRetriesExactlyOnceOnFailure() async {
        var published: [[String: Any]?] = []
        var attempts = 0
        let image = makeTestImage(width: 16, height: 16, color: .purple)

        let manager = NowPlayingManager(
            registerSystemObservers: false,
            nowPlayingInfoSink: { published.append($0) },
            cachedArtworkProvider: { _ in nil },
            artworkFetcher: { _ in
                attempts += 1
                if attempts == 1 { throw URLError(.timedOut) }
                return image
            },
            artworkRetryDelay: .zero,
            positionUpdateInterval: .seconds(60),
            makeBackgroundTask: makeNoopBackgroundTask()
        )
        defer { manager.stop() }

        manager.start(player: AVPlayer(), title: "リトライ曲", artist: "Ch", thumbnailURL: "https://example.com/retry.jpg")
        try? await Task.sleep(for: .milliseconds(50))

        #expect(attempts == 2)
        let artwork = published.last.flatMap { $0 }?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork
        #expect(artwork?.bounds.size == CGSize(width: 16, height: 16))

        // 2 回連続失敗しても 3 回目は試みない
        var alwaysFailAttempts = 0
        let failManager = NowPlayingManager(
            registerSystemObservers: false,
            nowPlayingInfoSink: { _ in },
            cachedArtworkProvider: { _ in nil },
            artworkFetcher: { _ in
                alwaysFailAttempts += 1
                throw URLError(.cannotConnectToHost)
            },
            artworkRetryDelay: .zero,
            positionUpdateInterval: .seconds(60),
            makeBackgroundTask: makeNoopBackgroundTask()
        )
        defer { failManager.stop() }

        failManager.start(player: AVPlayer(), title: "失敗曲", artist: nil, thumbnailURL: "https://example.com/fail.jpg")
        try? await Task.sleep(for: .milliseconds(50))
        #expect(alwaysFailAttempts == 2)
        #expect(failManager.currentInfo[MPMediaItemPropertyArtwork] == nil)
    }

    @Test func backgroundTaskIsBegunAndEndedAroundArtworkFetchAndOnExpiration() async {
        var beganNames: [String] = []
        var endedIds: [UIBackgroundTaskIdentifier] = []
        var nextId = 1

        let manager = NowPlayingManager(
            registerSystemObservers: false,
            nowPlayingInfoSink: { _ in },
            cachedArtworkProvider: { _ in nil },
            artworkFetcher: { _ in self.makeTestImage(width: 8, height: 8) },
            artworkRetryDelay: .zero,
            positionUpdateInterval: .seconds(60),
            makeBackgroundTask: { name in
                BackgroundTaskToken(
                    name: name,
                    begin: { n, _ in
                        beganNames.append(n)
                        let id = UIBackgroundTaskIdentifier(rawValue: nextId)
                        nextId += 1
                        return id
                    },
                    end: { id in endedIds.append(id) }
                )
            }
        )
        defer { manager.stop() }

        manager.start(player: AVPlayer(), title: "BG保護曲", artist: "Ch", thumbnailURL: "https://example.com/bg.jpg")
        try? await Task.sleep(for: .milliseconds(50))

        #expect(beganNames == ["Strix.NowPlayingArtwork"])
        #expect(endedIds.count == 1)

        // 期限切れハンドラが先に発火しても 1 回だけ endBackgroundTask が呼ばれること
        var expireEnded = 0
        var savedExpiration: (@MainActor () -> Void)?
        let token = BackgroundTaskToken(
            name: "ExpireTest",
            begin: { _, expiration in
                savedExpiration = expiration
                return UIBackgroundTaskIdentifier(rawValue: 99)
            },
            end: { _ in expireEnded += 1 }
        )
        savedExpiration?()
        token.end()
        #expect(expireEnded == 1)
    }
}
