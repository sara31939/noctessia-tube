# Noctessia Tube

[noctessia.space](https://noctessia.space) の派生プロジェクトとして保守する、iOS 版 YouTube 向けの機能拡張です。YTLite 3.0.1 のソースを土台にしています。

- プレーヤーの画質・再生速度、画面やタブの表示を調整できます。
- コメントや投稿のテキストおよび画像をコピーできます。
- YouTube 16.32.6 以上、20.24.4 未満のベースアプリには、コメント返信欄の互換処理が適用されます。

## ビルド

GitHub の **Actions → Build Noctessia Tube → Run workflow** で出力形式を選べます。プッシュとプルリクエストでは、このリポジトリのソースから deb をビルドします。成果物は各実行の **Artifacts → noctessia-tube-packages** にあります。

| 形式 | 入力 |
| --- | --- |
| `deb` | 追加の入力なし |
| `cyan` | アプリ名と Bundle ID を必要に応じて指定 |
| `trollfools` | 追加の入力なし |

`integrations` には、必要に応じて `YouPiP`、`YTUHD`、`YouQuality`、`ReturnYouTubeDislikes`、`YTABConfig`、`DontEatMyContent` をカンマ区切りで指定できます。各統合はそれぞれの提供元からビルドします。

GitHub Releases にビルド済みファイルは添付しません。Actions の成果物は拡張部分とライセンス文書です。IPA が必要な場合は、手元のベース IPA とビルド成果物の `ytlite.deb` を使い、ローカルで Cyan を実行します。

```bash
cyan -i base.ipa -o NoctessiaTube.ipa -uwef ytlite.deb
```

## 出典とライセンス

Noctessia Tube の組み合わせたソースとビルドは [GPL-3.0-or-later](LICENSE) の条件で配布します。各構成部分の著作権表示とライセンスも同梱しています。

- dayanch96 と各コントリビューターの [YTLite 3.0.1 のソース](https://github.com/dayanch96/YTLite/tree/d68f3866981c735d2ed6dcd7c95ca8a16b7ba585) を使用しています。当時の MIT ライセンスを [LICENSE.YTLite](LICENSE.YTLite) に収録しています。
- [YTNativeShare.x](YTNativeShare.x) の表示は GPL-3.0-or-later です。[ライセンス本文](LICENSE)
- [返信欄の互換処理](CommentReplies/CommentReplies.x) は [YouTubeLegacy の修正](https://github.com/PoomSmart/YouTubeLegacy/commit/1889df22df27fc7ab34230fb240e5d688e81ce54) を元にしています。[MIT ライセンス](CommentReplies/LICENSE)
- Reachability の著作権表示と利用条件を [LICENSE.Reachability](LICENSE.Reachability) に収録しています。
