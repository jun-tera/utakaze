# UtakazeCore

詩風の共通エンジン（OS 非依存側）の Swift パッケージです。

* 中身：確定モデル（純風／儘風）、かな入力部（ローマ字／調／JSON 配列）、
  辞書、コード表、記号表、設定モデル、ユーザー辞書
* 決まり：import は Foundation のみ。OS 固有の事柄は口の向こう側に
  置きます——設定は設定ストア（SettingsStore.swift）、資源の置き場所は
  リソースロケータ（ResourceLocator.swift）、キーボード種別の自動判別は
  KeyboardKind.detector、キーの表現は論理位置（KeyPosition.swift）
* 検証：`swift build` で単独ビルドできること。挙動の検証は
  ime/tests-* の6スイート（ime/run-tests.sh）が担います
* 設計の正本：ime/PORTING-DESIGN.md
