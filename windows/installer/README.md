# 詩風・窓のインストーラ（MSI）

WiX Toolset v3（windows-latest に同梱の 3.14）で作る配布パッケージ。
開発側の正本はこのフォルダで、CI（windows-build.yml の package
ジョブ）がステージング repo 側の写しからビルドする。

## 中身

* `Utakaze.wxs` — パッケージの定義。本体4ファイル
  （UtakazeTSF.dll／UtakazeCore.dll／UtakazeSettings.exe／
  UtakazeRegister.exe）、登録のカスタムアクション、前提条件、
  スタートメニューのショートカット（詩風の設定）
* `Generate-StagedFiles.ps1` — 可変分（Swift ランタイム DLL 群と
  Resources 配下）の一覧 `StagedFiles.wxi` をステージング
  フォルダから生成する。Utakaze.wxs が include する

## 前提条件と案内

* 64ビット版 Windows 専用：LaunchCondition（VersionNT64）で
  32ビット版には入らない。案内文には「64ビット版 Windows でも
  32ビットアプリの中では使えない」旨も含めた
  （2026-12-31 の本人決定。PORTING-DESIGN.md 第6節の判断事項5、
  ime/README.md スタック38の論点 (ii) への対応）

## 登録と解除

* インストール時：ファイルを置いた後、deferred のカスタム
  アクションで同梱の `UtakazeRegister.exe register
  UtakazeTSF.dll` を呼び、DllRegisterServer を実行する。
  失敗したらロールバックで解除側を呼ぶ
* アンインストール時：ファイルを消す前に
  `UtakazeRegister.exe unregister`（DllUnregisterServer）を呼ぶ
* **regsvr32 を使わない理由（2026-12-31、CI で実測）**：
  UtakazeTSF.dll が依存する Swift 製 UtakazeCore.dll は、
  FreeLibrary で解放するとデタッチ処理が返ってこない
  （ロードのみ→FreeLibrary でも60秒タイムアウトで再現）。
  regsvr32 は登録後に必ず FreeLibrary するため、登録自体は
  完了してもプロセスが終了せずインストールが止まった。
  UtakazeRegister.exe は登録関数を呼んだら FreeLibrary せず
  ExitProcess で終わる（プロセス終了時のデタッチは止まらない
  ことを実測済み）。切り分けの詳細は ime/README.md スタック39

## CI での検証（package ジョブ）

1. 本体と共通部と資源をステージングし、Swift ランタイム DLL の
   依存の閉包（dumpbin /dependents の再帰）を集める
2. candle／light で MSI を作る
3. ランナー上で実際にインストール→登録とファイルの確認→
   アンインストール→登録が外れたことの確認まで行う
   （ランナーは使い捨てのため。実機での確認は第3段の範囲）

## 残る点

* 版番号は暫定（1.0.0）。配布の段取りが決まった時に見直す
* StagedFiles.wxi のコンポーネント GUID は生成ごとに新規。
  恒常的な配布（上書きアップグレードを支える形）では GUID の
  固定化が要る
* コードサイニングはしていない（配布前に要検討）
* UI は持たない（ダブルクリックで既定のインストール画面になる）
