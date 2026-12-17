# Xcode Cloud で Strix を内部 TestFlight に配信する

Xcode Cloud は Apple 側で署名と配信を行う。GitHub に App Store Connect API キーや署名の秘密鍵を登録する必要はない。GitHub Actions の手動配信とは別の経路なので、通常運用では両方を同時に有効にしない。

1. App Store Connect の既存の Strix で、配信先の内部テスターグループを確認する。
2. Xcode で `Strix.xcodeproj` を開き、Report ナビゲータの Cloud > Get Started を選ぶ。既存の Strix を選び、公式の Xcode Cloud GitHub App に `void2610/strix` だけを許可する。
3. 共有スキーム `Strix`、対象 iOS、Archive アクションを指定する。最初は手動で起動し、成功後に必要なら `main` の変更だけを開始条件にする。配信方式は内部 TestFlight 専用とし、配信先は手順 1 のグループを指定する。外部テスターや App Store への公開は設定しない。
4. 初回実行のコミット・ビルド番号と Archive/配信の結果を確認する。App Store Connect の TestFlight で同じビルドが処理を終え、指定グループからインストール可能になってから完了とする。

- [Apple: 初回ワークフローの設定](https://developer.apple.com/documentation/xcode/configuring-your-first-xcode-cloud-workflow)
- [Apple: GitHub 接続](https://developer.apple.com/documentation/xcode/connecting-xcode-cloud-to-github)
- [Apple: TestFlight 配信](https://developer.apple.com/documentation/xcode/distributing-your-xcode-cloud-builds-through-testflight)
