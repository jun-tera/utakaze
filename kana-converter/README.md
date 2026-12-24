# tbl2json — .tbl → 詩風かな配列 JSON コンバータ

漢直WS／漢織媛のテーブルファイル（.tbl）を、詩風のかな配列 JSON 形式
（`utakaze.kana-layout` version 1、設計の正本は
`~/workspace/gifu/ime/LAYOUT-JSON-DESIGN.md`）へ変換する。

## 使い方

```
python3 tbl2json.py input.tbl [-o output.json] [--id 配列ID] [--report report.md]
python3 validate_layout.py output.json   # JsonLayoutEngine の検証規則での照合
```

## 変換範囲（付録B の線引きどおり「かな配列＋漢直の範囲」）

* 対応: グリッドブロック（| 区切り／カンマ区切り）、入れ子ブロック（面のネスト）、
  #store／#load、#include の展開、#define／#alias（矢印記法のキー名）、
  前置キー＋ブロック（-N> の後にブロック）、矢印記法の打鍵列（-a>-b>"出力"）、
  #shift／#noShift／#shiftA〜F、-P1>〜-P7> の面指定
* 前置面は、複数キーが同一内容の面を開く場合は engine の shiftKeys／shiftFace
  （共有シフト面）へ寄せ、キーごとに違う面はキー単位の面＋基本面の shift 動作にする
* セルの ゛／゜ は dakuten／handakuten の action へ
* 漢字を含む出力は確定出力（`{"out": …, "commit": true}`）へ
  （.tbl の出力は本来その場で確定する文字で、かな面では読みに足し、
  漢直セルでは commit と解釈する、という付録B の整理に基づくヒューリスティクス）
* 落ちるもの（変換レポートに件数と例が出る）: #set 全般、機能文字列（!{...}／{BS} 等）、
  @標識の機能呼び出し、3項演算、#combination（同時打鍵）、#SandS、#HoldShift、
  #yomiConvert（適用せず読み捨て。変換前に元表側で適用するのが筋）、
  矢印束記法（-*>）、特殊キーを含む打鍵列

## 座標系の根拠

* .tbl の論理キーコード（0〜48）と物理位置の対応は、KanchokuWS リポジトリの
  KEYBOARD.md のキーボード図が正本。JSON の位置 ID・macOS キーコードは
  設計メモ付録A（花 JSON）と同じ割り当てにした
* グリッド（| 区切り）のセル→キーコード対応は、KanchokuWS の
  TableFileParser.cs（VBarSeparationHelper）の実装どおり:
  行 r は idx=r*10 から始まり、| で進み、idx が 10／20／30／40 に当たると
  41（-）／44（@）／46（:）／48（ろ）へ読み替える
* カンマ区切り形式はキーコードの生の連番

## 前提・未検証

* 前置シフトの scope は一律 "any" とした（.tbl 側に cross／any の区別がないため）
* 漢字→commit の判定はセルの文字列だけに基づく。かな面に漢字の注記等が
  混ざる表では誤判定がありうる
* 実機（詩風 JsonLayoutEngine）での読み込み確認は実施済み（2026-12-24、
  ◆詩風が Studio の現行開発ツリーで検証）。変換側の照合は
  validate_layout.py（エンジンの KanaLayout.parse の規則の写し）

## 検証実績（2026-12-24）

* 月配列 2-263（tuki-2-263.tbl）: 全セルが元表と一致（D／K は共有シフト面）
* 薙刀式 v17（naginata17.tbl）: 単打面 36 セルが一致。#combination 5件・
  #SandS 1件・機能文字列 3件は変換範囲外として報告
* TUTR（tutr.tbl）: 入れ子面と確定出力（82セル）が変換できた
* 漢直WS リリース同梱 .tbl 全99件: クラッシュなし、全件が検証を通過
* 実機確認（2026-12-24、◆詩風）: tuki-2-263.json は読み込み・エンジン駆動・
  パネル表示の63件すべて合格、元表グリッド全88セルとの機械照合も全件一致
  （数字段11セル目の Minus 位置は元表でも空欄で、JSON 側は位置自体を
  持たないという形式差のみ）。naginata17.json／tutr.json も読み込み OK
