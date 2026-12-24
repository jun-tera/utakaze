# NOTICE（素材の帰属表示）

このフォルダの成果物に含まれる、第三者の素材とそのライセンス。

## variants.txt（旧字体・異体字の一覧）

* 出典：kanji-db.com の ime-old-forms.txt
* ライセンス：CC BY-SA 4.0（表示・継承）
* 擬風（詩風）側では、対象文字の一覧として整形して収録している

## 辞書データ（dict/ フォルダ）

辞書は下記の素材から、生成スクリプト（dict/build_provisional.py）で機械的に生成している。本辞書のデータは CC BY-SA 4.0 で公開する。別枠の nanori.tsv（名乗り読み）と jukujikun.tsv（熟字訓）も同じ素材から生成しており、jukujikun.tsv には常用漢字表の付表による補分を含む。

| 素材 | 出典 | ライセンス | 版・取得日 |
|---|---|---|---|
| KANJIDIC2 | EDRDG（https://www.edrdg.org/） | CC BY-SA 4.0 | database_version 2026-330（2026-11-26） |
| JMdict | EDRDG（https://www.edrdg.org/） | CC BY-SA 4.0 | 版番号なし（取得日 2026-12-02） |
| JMnedict | EDRDG（https://www.edrdg.org/） | CC BY-SA 4.0 | 版番号なし（取得日 2026-12-02） |
| 英語版 Wiktionary の抽出データ | kaikki.org | CC BY-SA 4.0（GFDL とのデュアルライセンスから選択） | 基データのダンプ 2026-10-01／抽出 2026-10-30 |
| UniDic（CWJ） | 国立国語研究所 | 修正BSDライセンス（GPL v2／LGPL v2.1／修正BSD のトリプルライセンスから選択） | 202512版 |
| 漢字頻度データ | scriptin/kanji-frequency | CC BY 4.0 | 2023年版（取得日 2026-11-27） |
| 旧字体・異体字の一覧 | kanji-db.com | CC BY-SA 4.0 | variants.txt の節を参照 |

※ JMdict・JMnedict は版番号を持たない継続更新の素材のため、取得日を版の代わりとして示す。KANJIDIC2 はファイル内の database_version を示す。

EDRDG ライセンス第4節（素材の定期更新）については、詩風のような入力方式のソフトウェアでは継続的な更新は不要であるとして、2026年12月に EDRDG から適用の免除を受けている。なお、辞書はいつでも最新版の素材から再生成できる状態を保つ方針であり、生成スクリプトと再生成手順は dict/ フォルダに同梱して公開している。詩風の版を上げる時は、その時点の最新版の素材から再生成する（手順は dict/REGENERATE.md を参照）。

## 儘風モデルのルール（基本表と AZIK）

詩風 0.3 から組み込んでいる儘風モデル（SKK 風の確定モデル）のルールについて。

* AZIK は木村清氏の著作物である。AZIK総合解説書には「ＡＺＩＫオリジナルの著作権は開発者が有していますが、改変、配布についての制限はしていません」と明記されており、詩風ではこれに基づいて、同梱の azik.rule（AZIK の拡張規則）を作成・配布している
* 儘風モデルの基本表（ローマ字かな対応表）は、SKK／ddskk／AquaSKK（いずれも GPL ライセンス）のファイルを取り込んだものではなく、対応関係を自前で書き起こしたものである

## コード表データ（T-Code／TUT）

* 詩風 0.3 に同梱する T-Code と TUT-Code のコード表データは、tc2 パッケージ（Emacs 用 T-Code 入力環境）由来の表を変換したもので、GPL v2 以降の条件で別枠同梱している（詩風本体のコードの MIT ライセンスとは別扱い）
* 表データの出典・変換の内容・ライセンス文は、アプリに同梱の code-tables フォルダ内の NOTICE-code-tables.md と GPL-2.0.txt を参照

## TK-Code

* TK-Code は tken氏（@fsktakahasi）の考案したコード表である。詩風への搭載は本人の許可を得ており、同梱の tk-code.json は、本人が X で公開した面のグラフィックから転記して作成した

## プログラム本体

* ソースコードは開発者（寺井淳）の自作で、第三者のコードは含まない
* コードのライセンスは MIT License（著作権者名義：juntera）。全文は同梱の LICENSE ファイルを参照
