# ビルド・デプロイ

## 方針

- 無料 Apple ID + ローカルビルド（Apple Developer Program 不使用）
- 署名に埋め込むプロファイルが 7 日で失効 → 常時起動の Mac（m1server）が毎晩ビルドして入れ直す（nix-config の `strix-nightly-install-server.nix`）
  - ビルド前に main を取り込む
  - Xcode は期限内のプロファイルを使い回し、入れ直すだけでは期限が延びないため、期限まで 2 日を切ったプロファイルは消して作り直させる

## 署名（開発用証明書の共有）

無料 Apple ID は有効な開発用証明書を 1 枚しか持てない。別の Mac の Xcode が証明書を新しく作ると、それまでの証明書は失効する。

- 失効した証明書で署名したアプリは、iPhone が失効を検知した時点（数時間〜1 日ほど後）から起動を拒否される。開いた瞬間に閉じ、クラッシュログは残らない
- そのため署名する Mac（手元の Mac と m1server）には同じ証明書を入れる。nix-config が sops で配り、専用キーチェーン `~/Library/Keychains/apple-development.keychain-db` に取り込む（`apple-development-signing.nix`）
- 別の Mac で実機ビルドするときは、先に nix-config でこの証明書を配る。配る前に Xcode でビルドすると新しい証明書が作られ、他の Mac で入れたアプリが起動しなくなる
- 失効は `security verify-cert -c <証明書の PEM> -p codeSign -R ocsp` で確かめる。`security find-identity` はキャッシュのため失効を見落とすことがある

## デバイス情報（iPhone 16）

| 項目 | 値 |
|---|---|
| UDID | `00008140-001C61C436A2801C` |
| CoreDevice ID | `9C6866FC-D294-573E-BB8B-4106CC0E01F6` |
| 開発チーム | `8MDSKG4HM9`（Personal Team） |

## 接続方法

iOS の CoreDevice 通信ポート（62078）は Wi-Fi インターフェースにのみバインドされるため、**Tailscale 単独では接続不可**。

| 方法 | 状態 |
|---|---|
| USB 接続 | 最も確実 |
| 同じ Wi-Fi（ペアリング済み） | OK |
| Tailscale のみ（別ネットワーク） | 不可 |

### ネットワークペアリング（初回のみ・USB 接続時）

```bash
xcrun devicectl manage pair --device 9C6866FC-D294-573E-BB8B-4106CC0E01F6
```

## ビルドコマンド

```bash
# デバイス確認
xcrun devicectl list devices --columns udid

# シミュレータビルド
xcodebuild -project Strix.xcodeproj -scheme Strix \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build \
  2>&1 | grep -E "error:|BUILD SUCCEEDED|BUILD FAILED"

# 実機ビルド
xcodebuild -project Strix.xcodeproj -scheme Strix \
  -destination "platform=iOS,id=00008140-001C61C436A2801C" \
  -configuration Debug -allowProvisioningUpdates \
  build 2>&1 | grep -E "error:|BUILD SUCCEEDED|BUILD FAILED|CodeSign"

# インストール
xcrun devicectl device install app \
  --device 9C6866FC-D294-573E-BB8B-4106CC0E01F6 \
  $(find ~/Library/Developer/Xcode/DerivedData/Strix-*/Build/Products/Debug-iphoneos -name "Strix.app" -maxdepth 1 | head -1)

# ビルド＆インストール一括
xcodebuild -project Strix.xcodeproj -scheme Strix \
  -destination "platform=iOS,id=00008140-001C61C436A2801C" \
  -configuration Debug -allowProvisioningUpdates build && \
xcrun devicectl device install app \
  --device 9C6866FC-D294-573E-BB8B-4106CC0E01F6 \
  $(find ~/Library/Developer/Xcode/DerivedData/Strix-*/Build/Products/Debug-iphoneos -name "Strix.app" -maxdepth 1 | head -1)

# シミュレータ一覧
xcodebuild -project Strix.xcodeproj -scheme Strix -showdestinations

# SPM パッケージ解決
xcodebuild -resolvePackageDependencies -project Strix.xcodeproj
```

## Mac 版（Mac Catalyst）

iOS 版と同じアプリターゲットを Mac Catalyst でビルドする（ネイティブ macOS は UIKit 依存の書き分けが多いため見送り）。

- **Sandbox**: Mac では App Sandbox が有効なため、通信には `ENABLE_OUTGOING_NETWORK_CONNECTIONS`（`com.apple.security.network.client`）が必須。iOS では効かない設定なので iOS 版だけ見ていると欠落に気付かない
- **Mac で無効な機能**: Live Activity（ActivityKit が Mac Catalyst で使えない。ウィジェット拡張は iOS のみ埋め込む）

## TestFlight 配布（CI）

- 配布は GitHub Actions の **Strix TestFlight → Run workflow → main → Upload をオン** にしたときだけ。通常の push や PR で配布しない。
- Upload がオフの場合と、このフローを変更する PR では、署名なしの Release アーカイブと本体・ウィジェットのビルド番号だけを確認する。初回配布は Apple 側の既存ビルド番号と競合しないことも確認する。
- 配布時は API キーで自動署名・プロビジョニングを許可し、内部 TestFlight 用としてアップロードする。App Store 公開や外部テスター配布は行わない。
- CI 成功は Apple へのアップロード受理まで。App Store Connect で処理完了と内部テストグループへの追加を確認して初めて配信済み。対象グループを自動配布にしておくと、後続ビルドも処理完了後に届く。
- App Store Connect で有料チームの `void2610.Strix` レコードと本人だけの内部テストグループを用意する。ウィジェット `void2610.Strix.StrixWidgetExtension` の署名も同じチームで行う。

### 必要な Actions secrets

GitHub の Settings → Environments に `testflight` を作り、デプロイ可能なブランチを `main` だけにして、以下をその環境の secrets に登録する。

| 名前 | 中身 |
|---|---|
| `ASC_KEY_ID` | この配信に使う App Store Connect API Key ID |
| `ASC_ISSUER_ID` | 対応する Issuer ID |
| `ASC_KEY_P8_BASE64` | 対応する API キーの Base64（リポジトリには置かない） |
| `APPLE_TEAM_ID` | 対応する Apple Developer Team ID |

Secrets が欠けた配信要求は失敗する。配信専用キーを利用し、他プロジェクトの秘密は流用しない。

### 配布用ビルド番号

- 配布は UTC 時刻と配布済みビルド番号の下限から採番する。現在の既定の下限は Strix 1.0 の `202612171222`。PR の署名なし検証は従来どおり GitHub の実行番号を使い、配布しない。
- 配布元は一つにする。GitHub Actions の配布は直列だが、手元の Xcode や Xcode Cloud とは連動しない。手動の代替配布をするときは CI の実行・待機がないことを確認し、同じ番号をアプリと Widget に設定する。
- 手動採番は、App Store Connect で同じバージョンの最大ビルド番号を確認してから、`TESTFLIGHT_BUILD_FLOOR=<最大番号> python3 scripts/testflight-build-number.py` を実行する。表示された番号は一回分の予約であり、失敗しても使い回さない。番号を予約した後は再度採番せず、Xcode の `CURRENT_PROJECT_VERSION` に渡す。
- GitHub 以外でより大きい番号を配布した場合は、次の CI 配布を開始する前に `testflight` 環境の変数 `TESTFLIGHT_BUILD_FLOOR` にその番号を入れる。Xcode Cloud と切り替える場合も同じバージョンに両方から配布しない。


## テスト

```bash
# ユニットテスト
xcodebuild test -project Strix.xcodeproj -scheme Strix \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:StrixTests \
  2>&1 | grep -E "passed|failed|error:"
```

### Apple のブラウザ認証が使えない場合: M5 配布ブリッジ

GitHub ホストは公開リポジトリの署名なし検証だけを行う。署名は Apple Account にサインイン済みの M5 でのみ行う。GitHub のセルフホスト Runner を登録せず、秘密鍵や Apple セッションを GitHub にコピーしない。

1. 従来の鍵付き配布と M5 経由の配布を並行して使わない。GitHub 側のブランチ保護の有無に関係なく、M5 はローカルで確認した固定 SHA が現在の main と一致するときだけ動く。
2. 検証済みの `scripts/testflight-m5-bridge.py` を M5 のユーザー専用ディレクトリに固定して置く。Apple Account にサインインした同じ GUI ユーザーで、公式 GitHub CLI のログインと Strix のコミット状態の書き込み権限を確認する。過去の依頼を処理しないよう、運用開始日時を UTC で決める。
3. `scripts/testflight-m5-launchagent.plist.example` を元に、ユーザー LaunchAgent の `ProgramArguments` に Python 3、固定したスクリプト、`--repo-dir` と Strix のローカルリポジトリ、`--approved-sha` と監査済み main の完全 SHA、`--not-before` と手順 2 の日時を設定する。`PATH` に `gh`・`git`・`python3`・`xcodebuild` を含め、`RunAtLoad` と適切な `StartInterval`（例: 60）を使う。新しい main は意図的に確認し、承認 SHA を更新するまで配布しない。
4. GitHub の **Strix TestFlight via M5 → Run workflow → main** を所有者が手動実行する。既定は `validate_only`。まず `--dry-run` で検証を確認し、その後は M5 のローカル署名・エクスポートのみを実行する。実配布は明示的な `publish` の実行だけが対象。署名を許可した後はコミットの `testflight/m5-signing` と、M5 のユーザー専用ログで結果を確認する。Xcode の CLI が端末上で使えることと、LaunchAgent の実動は別なので、初回に後者も確認する。

コミット状態の成功は Apple のアップロード受理まで。処理済み・インストール可能とは限らない。再実行は認めない。失敗や中断時は App Store Connect で同じ配布が受理されていないことを確認してから新しい手動実行を依頼する。同じ依頼を再投入してはいけない。
