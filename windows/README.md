# 詩風・窓の殻（TSF テキストサービス）

詩風の Windows 版の殻。共通部（UtakazeCore、Swift）とは C の口
（`UtakazeTSF/include/utakaze_core.h`。正本は
`../UtakazeCore/Sources/UtakazeCoreC/include/utakaze_core.h`）越しに
つながる。設計は `../PORTING-DESIGN.md`、経緯は `../README.md`
（ime/README.md）スタック36。

## 構成

* `UtakazeTSF.sln`／`UtakazeTSF/UtakazeTSF.vcxproj` — VS2022（v143）の
  DLL プロジェクト。Release／Debug × x64／Win32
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
* `UtakazeTSF/UtakazeCoreStub.c` — **CI のリンク確認専用のスタブ**。
  本物の共通部はまだ組み込んでいない（下記）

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

* **本物の共通部の組み込み**：いまはスタブでリンクしているだけ。
  Swift ランタイム同梱 DLL が TSF に読み込めるかの実証（第3段）が
  済んだら、スタブを外して本物へ差し替える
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
