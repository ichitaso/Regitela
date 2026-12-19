<p align="center">
  <img src="Regitela/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="128" alt="Regitela アイコン">
</p>

<h1 align="center">Regitela</h1>

<p align="center">
  <a href="README.md">English</a> | <b>日本語</b>
</p>

<p align="center">
  <a href="https://github.com/forcequitOS/worse_query">worse_query</a> のサンドボックス脱出を利用した、iOS 向けのファイルエクスプローラー兼 Tweak ツールです。
</p>

iOS 17.0 - 18.7.1、26.0 - 26.7.2、27.0 - 27.2.1 に対応。iOS 17/18 と 26.0.x はカーネルの Unlock が必要です（A18、M4、脱獄済みの端末は非対応）。

## インストール

> [!IMPORTANT]
> **IPA は [iLoader](https://github.com/nab138/iloader) か [AltStore Classic](https://altstore.io) でインストールしてください。Sideloadly でインストールすると Regitela は動作しません。**
>
> Regitela が worse_query を使うには App Group の entitlement が必要です。Sideloadly はこれを外して署名するため、「no accessible app group」や「Couldn't get access to the container」のエラーで全機能が動きません。iLoader と AltStore Classic は App Group を残したまま署名します。

1. [Releases](../../releases) ページから `Regitela_<version>.ipa` をダウンロードします。
2. [iLoader](https://github.com/nab138/iloader) か [AltStore Classic](https://altstore.io) でインストールします。
3. Regitela を開きます。ログタブに `app group: none` と表示された場合は、署名の際に App Group が外れています。iLoader か AltStore Classic でインストールし直してください。

## ご利用の前に

> [!WARNING]
> **Regitela の使用は自己責任でお願いします。** 通常 iOS が触らせないファイルを編集するため、誤った編集でアプリや iOS が正常に動作しなくなることがあります。**必ず事前に端末のバックアップを取ってください。** 開発者は、いかなる損害やデータの損失についても責任を負いません。

> [!CAUTION]
> すでに MDM で管理されている端末では、監視モードを有効にしないでください。

## 機能

- **監視モード**: オン・オフを切り替えます。設定アプリを終了すると反映されます。
- **地域**: MobileGestalt キャッシュの地域コードと販売地域を、一覧から選んだ地域に変更します（既定は US (LL/A)。ほかに JP、CN、HK、TW、KR、GB、DE、FR、CA、AU、SG、IN、VN、AE）。再起動で反映され、その後の再起動でも元に戻りません。元の値はバックアップされ、復元できます。
- **充電上限**: 充電上限に対応していない機種で、設定 > バッテリー > 充電 に充電上限の項目を追加します。再起動で反映されます。実際に上限で充電が止まるかは機種によります。
- **常時表示**: 設定 > 画面表示と明るさ に常時表示を追加します。再起動で反映されます。低いリフレッシュレートに下げられない画面では、バッテリーの消費が大きく増え、焼き付きのおそれもあります。
- **タップでスリープ解除**: 対応していない機種で、設定 > アクセシビリティ > タッチ にタップでスリープ解除を追加します。再起動で反映されます。
- **通話録音のお知らせ音**: 通話録音の開始・終了時に鳴るお知らせ音を、同じ長さの無音に置き換えます（サイドロードの iOS 26・27 は hotd0g 経由、または脱獄。通話録音自体は iOS 18.1 以降）。iOS 27 のサイドロードと脱獄は検証済みですが、iOS 26 のサイドロードは未検証です。無音にしたファイルはロックし、再起動で iOS に再生成されないようにします。置き換える前に元の音をバックアップし、書き込むたびに読み直して確認します。バックアップから元に戻せます。地域によっては、録音することを通話の相手全員に知らせる必要があります。認められている場合にだけ使ってください。
- **ブラウズ**: App Group とシステムのコンテナ、Media と Library のフォルダを直接開きます。ファイルは種類に合ったビューア（テキストエディタ、Hex、プロパティリストエディタ、閲覧専用の SQLite ブラウザ、Mach-O 情報、クイックルック）で開き、⋯ メニューでビューアの切り替えとファイルの情報の表示ができます。新規作成、ファイル App からの読み込み、ファイルの削除ができます。長押しで名前変更・コピー・移動・圧縮・共有、zip・tar・gz・deb などの展開ができます。アプリのフォルダにはアプリのアイコンが表示され、検索バーで一覧を絞り込めます。
- **コンテナ**: pathleak でアプリ、拡張機能、システムサービスのコンテナを探します。アプリ名またはバンドル ID で一覧表示され、どれでも開けます。
- **復元**: IconTweak（アプリのフォルダを選択）、IconTweak2（.tar）、Apps Manager（.adbk）のバックアップから、アプリのデータと App Group を復元します。LiveContainer 内のアプリにも復元できます。先に対象のアプリを終了してください。キーチェーンは復元されないため、アプリによってはログインし直しが必要です。
- **詳細**: 任意のパスに使える、オリジナルの worse_query ツールです。サンドボックス拡張の保持、パスの内容の共有、パス以下のフォルダの一覧表示ができます。
- Liquid Glass の UI、17言語に対応。

## 対応バージョン

| インストール方法 | iOS | 備考 |
|---|---|---|
| IPA（サイドロード） | 17.0 - 18.7.1 | 先に Unlock が必要。iOS 17 の A10、A18、M4、脱獄済みの端末は非対応 |
| IPA（サイドロード） | 26.0 - 26.7.2 | Tweak は Unlock 後（26.0.x のみ）。通話録音のお知らせ音と Media/Library/Containers のブラウズは hotd0g 経由で動作（iOS 26 は未検証）。SystemGroup のブラウズと復元は非対応 |
| IPA（サイドロード） | 27.0 - 27.2.1 | すべての機能が使えます |
| IPA（サイドロード） | 27.3 | 通話録音のお知らせ音と Media/Library/Containers のブラウズのみ、hotd0g 経由（未検証）。worse_query が修正され、ほかの機能は動作しません |

> [!NOTE]
> iOS 27.3 beta 2 で worse_query が修正され、Tweak、SystemGroup のブラウズ、コンテナ、復元、詳細はそこで使えなくなります。通話録音のお知らせ音と Media/Library/Containers のブラウズは hotd0g を使うため、iOS 27.3 まで引き続き動作します（未検証）。worse_query の機能を使いたい場合は 27.3 にアップデートしないでください。

## ビルド

[Theos](https://theos.dev) と Xcode 26 が必要です。

```sh
make package
```

このコマンドで、IPA と rootless 用・roothide 用の .deb が `packages/` に作成されます。

一覧にない地域を追加したい場合は、`Regitela/Region.swift` の `targetRegions` に項目（ISO 国コードと地域コード。例: 日本は `JP` と `J`）を追加してビルドしてください。販売地域（RegionInfo）は、端末にすでにあるキーだけを書き換えます。iOS 27 では存在しないキーを追加すると、次の起動時に iOS がキャッシュを作り直してしまいます。

## よくある質問

1. **何も動作せず、ログタブに「no accessible app group」と表示される。**
   App Group なしで署名されています。Sideloadly でインストールするとこうなります。[iLoader](https://github.com/nab138/iloader) か [AltStore Classic](https://altstore.io) でインストールし直してください。
2. **Xcode でビルドしたら「Couldn't get access to the container (handle -1)」と表示される。**
   Xcode で署名する際に App Group が含まれていません。Signing & Capabilities で自分のチームに登録した App Group を追加してチェックを入れ、ビルドし直してください。Regitela は entitlements からグループ名を読み取るので、名前は何でも構いません。ログタブに `app group: <グループ名>` と表示されれば正常です。
3. **iOS 26 で Tweak やブラウズが動作しない。**
   iOS 26 では、worse_query で SystemGroup のコンテナにアクセスできません。iOS 26.0.x ではカーネルアクセスを解除すると Tweak が使えます。通話録音のお知らせ音と、Media・Library・Containers のブラウズは hotd0g を使うため、iOS 26 でも Unlock なしで動作します（サイドロードの iOS 26 では未検証）。SystemGroup のブラウズには iOS 27、または解除後の iOS 17/18 が必要です。
4. **コンテナのスキャンに時間がかかる。**
   pathleak は inode を総当たりで調べるため、初回のスキャンには時間がかかります。結果はアプリを終了するまで保持されます。
5. **アプリ名ではなくバンドル ID で表示されるコンテナがある。**
   サンドボックス内のアプリには、iOS が一部のアプリの名前しか教えないためです。
6. **ログタブには何が表示される？**
   アプリが何をしているか、何かが失敗した理由が表示されます。テキストを長押しするとコピーできます。

## クレジット

- [ichitaso](https://github.com/ichitaso): Regitela
- [forcequit (Taj C)](https://github.com/forcequitOS): [worse_query](https://github.com/forcequitOS/worse_query) と pathleak。Regitela は worse_query をベースにしています。
- [Simon Münch (lostfnm)](https://github.com/lostfnm): [hotd0g](https://github.com/lostfnm/hotd0g)（GPL-3.0）。通話録音のお知らせ音に到達するためのサンドボックス脱出。
- [LinkPass888](https://github.com/LinkPass888): [AirBeep](https://github.com/LinkPass888/AirBeep)（GPL-3.0）。通話録音のお知らせ音の機能の着想、対象ファイル、書き込み後の確認、および Regitela が流用した hotd0g シム。
- [rooootdev](https://github.com/rooootdev): [blobswap](https://github.com/rooootdev/blobswap)（GPL-3.0）。sandboxed iOS で Media と Containers に到達するための Photos ファイルプロバイダ経路。
- [YiHoooong](https://github.com/YiHoooong): [AirliftSilence](https://github.com/YiHoooong/AirliftSilence)（MIT）。お知らせ音の置き換えの調査。
- [wh1te4ever](https://github.com/wh1te4ever): [darksword-kexploit-fun](https://github.com/wh1te4ever/darksword-kexploit-fun)。iOS 17、18、26.0.x で使用するカーネル読み書き経路（許可を得て使用）。
- [TheRealClarity](https://github.com/TheRealClarity): [ClearSword](https://github.com/TheRealClarity/ClearSword)。カーネル経路の修正を取り込んでいます。
- [opa334](https://github.com/opa334): XPF/ChOma、および darksword の基盤となるカーネル読み書き手法。

## ライセンス

Regitela は worse_query と同じ [GPL-3.0](LICENSE) でライセンスされています。
