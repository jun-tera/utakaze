# 辞書の再生成手順（REGENERATE.md）

このフォルダの辞書データは、生成スクリプト `build_provisional.py` で素材から機械的に生成したものです。この文書は、素材を取り直して辞書を作り直すための手順と、更新のルールをまとめたものです。

* 実行には Python 3 が必要です
* `build_provisional.py` は、開発作業場のフォルダ構成（辞書本体・台帳類が所定の相対位置にある状態）を前提にしています。再生成は開発作業場側で行い、公開フォルダの `dict/build_provisional.py` はその複写です（作業場の正本は `dict/provisional/build_provisional.py`）

## 更新ルール

* 位置づけ：EDRDG ライセンス第4節の更新義務については、2026年12月に EDRDG から詩風への適用免除を受けており、継続的な更新は不要とされている。以下のルールは義務ではなく、辞書の鮮度と再現性を保つための運用方針である
* 詩風の版を上げる時は、その時点で利用可能な最新版の素材（KANJIDIC2・JMdict 等）を取得し直し、辞書は最新版の素材から再生成する。古い素材で生成した辞書を新しい版に流用しない
* 再生成のたびに、NOTICE の素材一覧（版・取得日）をそのリリースの内容に更新する

## 入力の一覧

### 素材（外部から取得するもの）

| 素材 | 入手先 | 作業場での配置 |
|---|---|---|
| KANJIDIC2（kanjidic2.xml.gz） | EDRDG（https://www.edrdg.org/） | `materials/kanjidic2.xml.gz` |
| JMdict（JMdict_e.gz） | EDRDG（https://www.edrdg.org/） | `/tmp/JMdict_e.gz`（研究スクリプトの入力。保管は `dict/research/data/JMdict_e.gz`） |
| JMnedict（JMnedict.xml.gz） | EDRDG（https://www.edrdg.org/） | `dict/research/data/JMnedict.xml.gz` |
| kaikki.org の日本語辞書データ（英語版 Wiktionary 抽出） | kaikki.org | `dict/research/data/kaikki-japanese.jsonl` |
| UniDic（CWJ 版） | 国立国語研究所 | `dict/research/data/unidic-cwj-<版>` |
| scriptin/kanji-frequency | GitHub（scriptin/kanji-frequency） | 頻度層（辞書メーカー側）の入力 |

取得したら、取得日を控えておくこと（NOTICE の素材一覧に転記する）。

### 派生入力（素材から作る中間の表。生成スクリプトが直接読むもの）

| 派生入力 | 置き場所 | 作り直すスクリプト |
|---|---|---|
| 辞書 v5・v6 本体（dictionary-v5.tsv／dictionary-v6.tsv） | `dict/` | 辞書メーカー（`dict/build_v6.py` 等） |
| 現行補遺（extra-readings.tsv） | `ime/GifuInputMethod/Resources/` | 辞書メーカー側 |
| 再裏付け台帳（reattest-ledger.tsv）と残数表（reattest-residual.tsv） | `dict/research/` | `dict/research/build_reattest.py` |
| 交差で落ちる読みの一覧（step3-probe-dropped.tsv） | `dict/research/` | `dict/research/build_step3_probe.py` |
| 手順3の振り分け表（step3-triage.tsv） | `dict/research/` | `dict/research/build_step3_triage.py` |
| JMdict 分割収穫プール（jmdict-split-readings.tsv） | `dict/` | `dict/build_jmdict_split_readings.py` |
| 熟字訓の元表（jukujikun-inventory.tsv／jukujikun-fuhyo-added.tsv） | `dict/research/` | 研究側の手順3（熟字訓）のスクリプト |

## 手順

1. 素材を取り直す：上の表の入手先から最新版を取得し、配置先へ置く。取得日を控える
2. 派生入力を作り直す：取り直した素材に関係する派生入力を、対応するスクリプトで作り直す（例：KANJIDIC2 を取り直したら台帳・落ちる読み一覧・振り分け表、JMdict を取り直したら台帳・分割収穫プール・熟字訓の元表）
3. 生成する：作業場の `dict/provisional/` で次を実行する

   ```
   python3 build_provisional.py --include-triage
   ```

   * `--include-triage` は暫定版の確定構成（手順3の振り分け分を含む形）です。付け忘れると振り分け分が入らない別構成になるので注意
   * `--include-step5-pool` は既定オフのままにすること（手順5プールは暫定版の構成に含めない）
4. 検証を通す：検証は生成スクリプトに内蔵されており、件数の突き合わせ・（字，正規化読み）の重複検査・面／キーの衝突検査・残数（裏付け未了分）の混入検査をすべて通らないと、成果物は出力されず終了コード 1 で止まります。「検証で問題が見つかりました」と出たら、その内容を解消してから再実行すること
5. 出来た成果物（dictionary.tsv／extra-readings.tsv／nanori.tsv／jukujikun.tsv／pool-held.tsv）を確認し、公開フォルダの `dict/` へ移す。移した後は md5 で移入元と同一であることを確認する
6. NOTICE の素材一覧（版・取得日）を、この再生成で使った素材の内容に更新する
