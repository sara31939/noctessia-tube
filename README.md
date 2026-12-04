# Noctessia Tube

[noctessia.space](https://noctessia.space) の派生プロジェクトとして保守する、iOS 版 YouTube 向けの機能拡張です。YTLite 3.0.1 のソースを土台にしています。

- プレーヤーの画質・再生速度、画面やタブの表示を調整できます。
- コメントや投稿のテキストおよび画像をコピーできます。
- **Noctessia Tube → 一般 → SponsorBlock** をオンにすると、投稿者が動画に入れたスポンサー区間を自動でスキップします。動画 ID の SHA-256 の先頭4桁で公開データを取得します。
- 通常の視聴画面で再生コントロールを表示し、プレーヤー左側のダウンロードボタンを押すと、映像と音声を MP4 に結合して「ファイル」に保存できます。映像と音声に個別の URL がある場合と、再生中の SABR セッションが対応するトラックを配信する場合に利用できます。「Noctessia Tube → 一般 → ダウンロードした動画を写真に保存」をオンにすると「写真」に追加します。保存に必要な権限がない場合は「ファイル」の保存先を選べます。
- YouTube 16.32.6 以上、20.24.4 未満のベースアプリには、コメント返信欄の互換処理が適用されます。

## ビルド

### iPhone で IPA を作って SideStore で入れる

1. App Store から [a-Shell](https://apps.apple.com/app/a-shell/id1473805438) を入れます。
2. [GitHub Actions](https://github.com/sara31939/noctessia-tube/actions/workflows/build.yml) の成功した実行から **noctessia-tube-packages** をダウンロードし、「ファイル」で中の **NoctessiaTube-iOS-builder.zip** も展開します。
3. 手元にある組み込み前の IPA を **NoctessiaTube-iOS** フォルダにコピーし、コピーを `base.ipa` と名前を変更します。
4. a-Shell で `pickFolder` を実行して **NoctessiaTube-iOS** を選び、次のコマンドを実行します。

```sh
python3 build_ios.py base.ipa NoctessiaTube.ipa
```

作成した `NoctessiaTube.ipa` を SideStore の **My Apps → ＋** から開き、署名してインストールします。組み込み処理は iPhone 上で行います。ベース IPA は暗号化されていない arm64 版が必要で、実行ファイルのヘッダーに拡張を追加できる空きがある場合に対応します。

### Mac で IPA を作る

[Noctessia Tube Builder for Mac](https://github.com/sara31939/noctessia-tube/actions/workflows/mac-builder.yml) の成功した実行を開き、**Artifacts → Noctessia-Tube-Builder-macOS-arm64** をダウンロードします。ZIP を展開して **Noctessia Tube Builder.app** を開きます。1.1 以降は macOS 13 以上の Apple Silicon（M1 以降）向けです。

Actions 版はアドホック署名です。macOS が起動を許可しない場合は、下記のソースからのビルド手順を使えます。

1. アプリの案内に従い、初回だけ Cyan をセットアップします。Cyan が未導入の場合は Python 3.9 以降と [pipx](https://pipx.pypa.io/stable/installation/) が必要です。
2. 拡張を組み込む前のベース IPA と、ビルド成果物の `ytlite.deb` を選びます。前回 Builder が出力した IPA を再利用すると YTLite が二重にリンクされ、iPhone で起動できなくなります。
3. **IPA をビルド…** を押し、保存先を選びます。

Builder のソースを Mac でビルドする場合は、Xcode または Command Line Tools を用意し、`bash MacBuilder/build-app.sh` を実行します。アプリは `MacBuilder/dist/` に作成されます。

GitHub Actions は `macos-latest` の Apple Silicon 環境で、アプリの起動と模擬 IPA のビルドを確認します。各実行のログで実際にテストした OS バージョンを確認できます。新しい macOS が使用可能になったら、同じ検証をその環境で実行できます。

### 拡張部分をビルドする

GitHub の **Actions → Build Noctessia Tube → Run workflow** で出力形式を選べます。プッシュとプルリクエストでは、このリポジトリのソースから deb をビルドします。成果物は各実行の **Artifacts → noctessia-tube-packages** にあります。

| 形式 | 入力 |
| --- | --- |
| `deb` | 追加の入力なし |
| `cyan` | アプリ名と Bundle ID を必要に応じて指定 |
| `trollfools` | 追加の入力なし |

`integrations` には、必要に応じて `YouPiP`、`YTUHD`、`YouQuality`、`ReturnYouTubeDislikes`、`YTABConfig`、`DontEatMyContent` をカンマ区切りで指定できます。各統合はそれぞれの提供元からビルドします。

GitHub Releases にビルド済みファイルは添付しません。拡張部分の Actions 成果物には拡張とライセンス文書が入ります。ターミナルから IPA を作る場合は、手元のベース IPA と `ytlite.deb` を使って Cyan を実行できます。

```bash
cyan -i base.ipa -o NoctessiaTube.ipa -uwef ytlite.deb
```

## 出典とライセンス

Noctessia Tube の組み合わせたソースとビルドは [GPL-3.0-or-later](LICENSE) の条件で配布します。各構成部分の著作権表示とライセンスも同梱しています。

- dayanch96 と各コントリビューターの [YTLite 3.0.1 のソース](https://github.com/dayanch96/YTLite/tree/d68f3866981c735d2ed6dcd7c95ca8a16b7ba585) を使用しています。当時の MIT ライセンスを [LICENSE.YTLite](LICENSE.YTLite) に収録しています。
- [YTNativeShare.x](YTNativeShare.x) の表示は GPL-3.0-or-later です。[ライセンス本文](LICENSE)
- [返信欄の互換処理](CommentReplies/CommentReplies.x) は [YouTubeLegacy の修正](https://github.com/PoomSmart/YouTubeLegacy/commit/1889df22df27fc7ab34230fb240e5d688e81ce54) を元にしています。[MIT ライセンス](CommentReplies/LICENSE)
- 一部の広告フィルターは [YouTube-X](https://github.com/PoomSmart/YouTube-X) の実装を元にしています。[MIT ライセンス](LICENSE.YouTube-X)
- Reachability の著作権表示と利用条件を [LICENSE.Reachability](LICENSE.Reachability) に収録しています。
- iPhone 用ビルダー ZIP には、[Cyan に同梱されている ElleKit の CydiaSubstrate 互換ランタイム](https://github.com/asdfzxcvbn/pyzule-rw/tree/740d3716dcd98c20c000f12cdb88f1f0b2a533a4/cyan/extras/CydiaSubstrate.framework) とその BSD ライセンスを収録しています。
