# 詩風・窓の殻（TSF テキストサービス）

詩風の Windows 版の殻。共通部（UtakazeCore、Swift）とは C の口
（`UtakazeTSF/include/utakaze_core.h`。正本は
`../UtakazeCore/Sources/UtakazeCoreC/include/utakaze_core.h`）越しに
つながる。設計は `../PORTING-DESIGN.md`、経緯は `../README.md`
（ime/README.md）スタック36。

## 構成

* `UtakazeTSF.sln`／`UtakazeTSF/UtakazeTSF.vcxproj` — VS2022（v143）の
  DLL プロジェクト。Release／Debug × x64（Win32 構成はファイルに
  残置するが、2026-12-31 の決定で廃止・保守対象外。下記参照）
* `UtakazeTSF/dllmain.cpp` — DllMain、クラスファクトリ、登録
  （CLSID・言語プロファイル・キーボードカテゴリ）
* `UtakazeTSF/TextService.*` — ITfTextInputProcessor／
  ITfKeyEventSink／ITfThreadMgrEventSink／ITfCompositionSink の実装。
  キーを受けて共通部へ渡し、指示（挿入・合成キー・ビープ）と
  未確定文字列（コンポジション）を文脈へ反映する
* `UtakazeTSF/KeyMap.*` — スキャンコード→論理位置（W3C code 値）と
  ToUnicodeEx による文字の取得・正規化
* `UtakazeTSF/HostCallbacks.*` — host コールバックの実装。設定は
  HKCU\Software\Utakaze、資源は DLL と同じフォルダの Resources と
  %APPDATA%\Utakaze
* `UtakazeTSF/UtakazeCoreStub.c` — リンク確認専用のスタブ。
  本物の共通部をリンクしない構成（殻だけの確認）でのみ使う
* `../UtakazeCore/` — 共通部（Swift パッケージ）。Windows では
  product を dynamic に固定し、UtakazeCore.dll として組む
* `tests-capi/`（このフォルダ配下ではなく `../tests-capi/`）— C の口の
  駆動テスト。Windows 対応済みで、CI でも実行する

## 共通部のリンク方式

* vcxproj に `/p:UtakazeCoreLibDir=<UtakazeCore.lib のあるフォルダ>`
  を渡すと、スタブが外れて本物の import ライブラリがリンクされる。
  UtakazeCore.dll 本体は実行時に DLL の隣に置く
* CI（.github/workflows/windows-build.yml）では、x64 構成がこの方式で
  本物をリンクする。あわせて共通部単体の `swift build` と
  tests-capi の実行も x64 で行う
* **32ビット（Win32）は廃止（2026-12-31 本人決定）**：Swift の
  Windows ツールチェーンは x86_64 と arm64 のみで、32ビット x86
  向けが無い（swift.org の公式配布で確認）ため、Win32 版 DLL へは
  本物の共通部を組み込めない。対応方式は PORTING-DESIGN.md 第6節
  の判断事項5で「選択肢 (a) 64ビットのみ提供」と決定した。
  詩風・窓は64ビット版のみを配布し、64ビット版 Windows 上の
  32ビットアプリでは使えない。vcxproj の Win32 構成はファイルに
  残置するが保守対象外とし、CI（windows-build.yml）のジョブからも
  外した。ファイルの削除はしない

## 固定した識別子

* CLSID：{EF9B63BC-F5D0-4A4D-91DC-0F2DEA86E88E}
* プロファイル GUID：{1553237B-2603-4790-A11E-6CF666423B3E}
* 言語プロファイル：日本語（0x0411）、表示名「詩風」

## 判断事項への既定（第4段）

* 変換キー＝カタカナ確定、無変換キー＝ひらがな確定（macOS の
  かな／英数の写し）。殻の対応表で、変換（VK_CONVERT）は論理位置
  "KanaMode"、無変換（VK_NONCONVERT）は "NonConvert" として渡す
* postKeyEvent（DK 動作マス）は SendInput で送る。モデルが出すのは
  Enter／Backspace／Tab の3位置だけで、その範囲は実装済み。
  編集セッションの中では送らず、セッションの後に送る
* 設定の置き場所はレジストリ HKCU\Software\Utakaze

## まだ無いもの（残る論点）

* **本物の共通部の組み込み**：x64 は CI で本物リンクまで完了
  （スタック37）。残るのは Swift ランタイム DLL 群の同梱・配置の
  決め（配布形態）と、実機での読み込み確認（第3段）。Win32 は
  上記のとおり 2026-12-31 の決定で廃止した
* **実機での登録・有効化・打鍵の確認**（第3段。本人の指示で後回し）
* **面（仮想鍵盤）の表示**：読み取り口は共通部側に用意済みだが、
  殻のウィンドウはまだ無い。macOS の FaceWindow に相当する表示を
  次の段で作る
* OnTestKeyDown の消費判定は近似（状態を変えずに判定するため）。
  OnKeyDown の結果との食い違いが出うる
* アプリ側からコンポジションを畳まれた時、エンジン側の未確定との
  ずれの吸収は未実装（次のキーで marked を読み直すため表示は追いつく）
* Escape の取り消し等、「未確定が挿入なしに消える」遷移の扱いは
  暫定（表示していた文字列を確定として畳む）
