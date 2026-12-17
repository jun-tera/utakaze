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

## プログラム本体

* ソースコードは開発者（寺井淳）の自作で、第三者のコードは含まない
* コードのライセンスは MIT License（著作権者名義：juntera）。全文は同梱の LICENSE ファイルを参照
