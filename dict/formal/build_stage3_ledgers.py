#!/usr/bin/env python3
"""段階3-3：台帳の残債解消（出典語の復元と出典項目の表記統一）。

出力1: step6-ledger-reattest-restored.tsv
  再裏付け台帳の複写。kaikki 経路で「ruby割当て（出典語は未記録）」だった
  行の出典項目を、kaikki-restoration.tsv の復元結果で
  「出典語（語の読み）」形式（step6-ledger-format.md 第4節）に置き換える。

出力2: step6-ledger-step3-unified.tsv
  手順3台帳の複写。出典項目を同形式に統一する。
  * kaikki：「出典語（語の読み）」。語の読みは step3-kaikki-readings.tsv。
    pos=name の行は種別を［ ］で付す（given／surname／place／unknown）。
    triage の補足注記（／以降）は情報を落とさないため後ろに残す
  * JMdict：「出典語（語の読み）」（元の「語 読み」形式と
    「（単字見出し）」注記を形式どおりに直す。単字見出しの別は級 S に残る）
  * JMnedict：「出典語（語の読み）［種別］」。種別は JMnedict 実物で確認した
    names_type（因＝ちなみ は1つの trans に fem と surname の両方が付くため
    ［fem／surname］と併記）
  * 本人指示・固有名詞（社名由来）：辞書資料でない出典（形式仕様第3節の
    例外2値）のため、原文のまま残す
"""

import re
from pathlib import Path

FORMAL = Path(__file__).resolve().parent
RESEARCH = FORMAL.parent / "research"


def load_tsv(path):
    with open(path, encoding="utf-8") as f:
        header = f.readline().rstrip("\n").split("\t")
        rows = [dict(zip(header, line.rstrip("\n").split("\t")))
                for line in f if line.strip()]
    return header, rows


def write_tsv(path, header, rows):
    with open(path, "w", encoding="utf-8") as f:
        f.write("\t".join(header) + "\n")
        for r in rows:
            f.write("\t".join(r[h] for h in header) + "\n")


def main():
    # --- 出力1：再裏付け台帳の復元版 ---
    header, reattest = load_tsv(RESEARCH / "step6-ledger-reattest.tsv")
    _, restoration = load_tsv(FORMAL / "kaikki-restoration.tsv")
    rest = {(r["char"], r["reading"]): r for r in restoration
            if r["status"] == "復元"}
    n_replaced = 0
    for r in reattest:
        if r["source"] == "kaikki" and \
                r["source_entry"] == "ruby割当て（出典語は未記録）":
            hit = rest.get((r["char"], r["reading"]))
            assert hit, f"未復元: {r['char']} {r['reading']}"
            r["source_entry"] = \
                f"{hit['source_word']}（{hit['word_reading']}）"
            n_replaced += 1
    write_tsv(FORMAL / "step6-ledger-reattest-restored.tsv", header, reattest)
    print(f"reattest restored entries: {n_replaced}")

    # --- 出力2：手順3台帳の表記統一版 ---
    header, step3 = load_tsv(RESEARCH / "step6-ledger-step3.tsv")
    _, s3readings = load_tsv(FORMAL / "step3-kaikki-readings.tsv")
    s3map = {(r["char"], r["reading"]): r["word_reading"]
             for r in s3readings}

    jmn_types = {
        ("因", "ちなみ"): "fem／surname",
        ("彩", "いろどり"): "fem",
        ("慈", "うつみ"): "surname",
        ("昌", "まさし"): "given",
        ("等", "ひとし"): "person",
    }
    counts = {"kaikki": 0, "JMdict": 0, "JMnedict": 0, "kept": 0}
    for r in step3:
        src, entry = r["source"], r["source_entry"]
        if src == "kaikki":
            m = re.match(r"^(.*?)(?:（kaikki, pos=([a-z, ]+?)）|�+kaikki, pos=([a-z, ]+?)）)(.*)$",
                         entry)
            word = m.group(1)
            pos = (m.group(2) or m.group(3) or "").replace(" ", "")
            rest_note = m.group(4) or ""
            wr = s3map.get((r["char"], r["reading"]))
            assert wr, f"語の読みなし: {r['char']} {r['reading']} {word}"
            new = f"{word}（{wr}）"
            if pos.startswith("name,"):
                new += f"［{pos.split(',', 1)[1]}］"
            new += rest_note
            r["source_entry"] = new
            counts["kaikki"] += 1
        elif src == "JMdict":
            m = re.match(r"^(.*?) ([ぁ-ゖー]+)(?:（単字見出し）)?$", entry)
            r["source_entry"] = f"{m.group(1)}（{m.group(2)}）"
            counts["JMdict"] += 1
        elif src == "JMnedict":
            m = re.match(r"^(.*?) ([ぁ-ゖー]+)(?:（単字見出し）)?$", entry)
            word, wr = m.group(1), m.group(2)
            t = jmn_types[(r["char"], r["reading"])]
            r["source_entry"] = f"{word}（{wr}）［{t}］"
            counts["JMnedict"] += 1
        else:
            counts["kept"] += 1
    write_tsv(FORMAL / "step6-ledger-step3-unified.tsv", header, step3)
    print(f"step3 unified: {counts}")


if __name__ == "__main__":
    main()
