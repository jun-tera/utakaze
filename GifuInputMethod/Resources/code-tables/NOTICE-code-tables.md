# NOTICE — T-Code / TUT コード表データの出典とライセンス

このフォルダ（out/）のコード表データは、詩風 0.3 への同梱用に
tc2 パッケージの表ファイルを変換したものです。
**このフォルダのデータは GPL の成果物であり、詩風本体（MIT）の
コードツリーには含まれません。**

## 出典

* 取得元: GitHub リポジトリ kanchoku/tc（tc2 の後継管理場所）
  https://github.com/kanchoku/tc
* 取得時のコミット: 5d84e847cf34545a88dc2e1555dac3aef771b21f
* 取得日: 2026-12-24
* 変換スクリプト: ../convert_code_tables.py

## T-Code（tcode.tsv / tcode.rule / tcode.json）

* 原ファイル: tc-tbl.el（$Id: tc-tbl.el,v 1.10 2002/12/18 kitajima Exp $）
* 著作権: Copyright (C) 1989–2001 Kaoru Maeda, Yasushi Saito and KITAJIMA Akira
* ライセンス: GNU General Public License version 2 以降
  （原ファイル冒頭の表記による。ライセンス文は GPL-2.0.txt）

## TUT-Code（tut.tsv / tut.rule / tut.json）

* 原ファイル: tutc-tbl.el（$Id: tutc-tbl.el,v 1.11 2003/05/18 kitajima Exp $）
* 著作権: Copyright (C) 1997–2001 KITAJIMA Akira
* ライセンス: GNU General Public License version 2 以降
  （原ファイル冒頭の表記による。ライセンス文は GPL-2.0.txt）

## 変換にあたっての注記

* 変換はデータの形式変換のみで、打鍵列と出力文字の対応は原表のままです。
  読み解きの規則（主表の転置・空白の扱い・プレースホルダ等）は
  検証レポート verify-code-tables.md に記録しています。
* TUT 別表の「、」「。」は、原表の tcode-touten / tcode-kuten の
  既定値（句読点スタイル）で置いたものです。
* tcode.rule / tut.rule は EUC-JP で書かれています。原表で U+2014
  （EM DASH、打鍵列 kc）だった文字は、JIS X 0208 の同一字形
  U+2015（―）で置いています（TSV / JSON では原表どおり U+2014）。
