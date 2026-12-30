# 辞書の再生成手順（REGENERATE.md）

詩風 1.0 の辞書は正式辞書です。生成経路は `dict/formal/` の生成スクリプト群（段階1→段階2→段階3＋独立検算）で、研究側の確定台帳を入力に、機械的に生成しました。この文書は、素材を取り直して辞書を作り直すための手順と、更新のルールをまとめたものです。

* 実行には Python 3 が必要です
* 生成スクリプトは、開発作業場のフォルダ構成（研究側の確定台帳・暫定辞書・頻度統合表などが所定の相対位置にある状態）を前提にしています。再生成は開発作業場側で行い、公開フォルダの `dict/formal/` はその複写です（暫定版の生成器 `build_provisional.py` と同じ作法）
* 公開版は S級＋A級の読みで構成し、C級（裏付けの弱い残数）は公開版に入れません（2026-12-02 決定の二層構成。C級入りは開発側の手元版だけです）

## 更新ルール

* 位置づけ：EDRDG ライセンス第4節の更新義務については、2026年12月に EDRDG から詩風への適用免除を受けており、継続的な更新は不要とされている。以下のルールは義務ではなく、辞書の鮮度と再現性を保つための運用方針である
* 詩風の版を上げる時は、その時点で利用可能な最新版の素材（KANJIDIC2・JMdict 等）を取得し直し、辞書は最新版の素材から再生成する。古い素材で生成した辞書を新しい版に流用しない
* 再生成のたびに、NOTICE の素材一覧（版・取得日）をそのリリースの内容に更新する

## 生成の段階

| 段階 | スクリプト | 役割 |
|---|---|---|
| 段階1 | `formal/build_stage1.py` | 読み台帳5件の統合（読み集合の確定）、字集合と頻度重みの確定。出力：`readings-merged.tsv`／`chars-weights.tsv`／`stage1-report.md` |
| 段階2 | `formal/build_stage2.py` | 重み順の配置（30キー／40キー）。署名配置（風＝第1面f、擬＝第2面f、詩＝第2面f）は明示配置で固定。出力：`dictionary.tsv`／`dictionary-40.tsv`（公開版）と手元版、配置レポート |
| 段階3 | `formal/build_stage3_kaikki.py` | kaikki 経路の出典語の復元（生データの再走査で、再裏付け台帳832組と手順3台帳の kaikki 行の出典語を復元） |
| 段階3 | `formal/build_stage3_ledgers.py` | 復元結果を台帳へ反映し、出典項目の表記を統一形式へ揃える |
| 段階3 | `formal/build_stage3_attributes.py` | 属性表（部首・部品）の生成。深い粒度の属性表との和集合統合と、両ソース共通部品の追加（`formal/attributes-additions.tsv`）を含む |
| 検算 | `formal/verify_stage3.py` | 生成とは独立の経路で件数・衝突・署名配置・属性表を照合する |

名乗り（nanori.tsv）と熟字訓（jukujikun.tsv）は別枠の同梱データで、辞書本体とは別に版の帰属を付けて配置します。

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
| 読み台帳5件（step6-ledger-basic／step6-ledger-reattest／step6-ledger-jmdict-split／step6-ledger-step3／step5-pool-ledger） | `dict/research/` | 研究側の手順3〜6のスクリプト |
| 頻度統合表（freq-integration-with-x.tsv） | `dict/research/data/frequency/` | 頻度調査の統合スクリプト |
| 暫定辞書（dictionary.tsv／dictionary-40.tsv） | `dict/provisional/` | `dict/provisional/build_provisional.py`（字集合の参照用） |
| キー優先順位表（keys-priority-30.tsv／keys-priority-40.tsv） | `dict/`（公開フォルダにも同梱） | 辞書メーカー側 |
| 属性表の素材（step7-attributes-deep.tsv／glyphwiki-components.tsv） | `dict/research/` | 研究側の手順7のスクリプト |
| 部品追加の素材（attributes-additions.tsv） | `dict/formal/`（公開フォルダにも同梱） | KanjiVG と cjk-decomp の突き合わせ（attributes-crosscheck-report） |

## 手順

1. 素材を取り直す：上の表の入手先から最新版を取得し、配置先へ置く。取得日を控える
2. 派生入力を作り直す：取り直した素材に関係する派生入力を、対応するスクリプトで作り直す
3. 生成する：作業場の `dict/formal/` で段階の順に実行する

   ```
   python3 build_stage1.py
   python3 build_stage2.py
   python3 build_stage3_kaikki.py
   python3 build_stage3_ledgers.py
   python3 build_stage3_attributes.py
   ```

4. 検算を通す：`python3 verify_stage3.py` を実行し、辞書の件数・台帳との一致・（字，正規化読み）の衝突0件・署名配置・属性表の全項目が合格することを確認する。不合格のまま成果物を出荷しない
5. 出来た成果物（dictionary.tsv／dictionary-40.tsv／attributes.tsv／nanori.tsv／jukujikun.tsv）を確認し、公開フォルダの `dict/` とアプリの Resources へ移す。移した後は md5 で移入元と同一であることを確認する
6. NOTICE の素材一覧（版・取得日）を、この再生成で使った素材の内容に更新する

## build_provisional.py について

`dict/build_provisional.py` は、詩風 0.1〜0.3 に同梱した暫定辞書の生成器です。当時の辞書を再現するために残してあります。1.0 以降の同梱辞書はこのスクリプトでは生成しません（正式辞書の生成は上の `dict/formal/` の経路です）。暫定版の生成手順は、旧版のこの文書（Git の履歴）に残っています。
