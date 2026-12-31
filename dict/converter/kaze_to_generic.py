#!/usr/bin/env python3
"""Stage 1（風 2.30）: 解読済み TSV → 汎用テキスト形式。

入力 : artifacts/wind230/decoded/kaze-dictionary.tsv, key-table.tsv
出力 : out/kaze230-generic.tsv

汎用形式の定義は ~/workspace/gifu/dict-converter-plan.md を参照。
列: char / reading / face / key / source / note
  * reading は正規化済み（カタカナ→ひらがな、末尾「-」除去）。
    かな文字列として成立しない読み（記号グループ・特殊読み）は
    note=special-reading を付けてそのまま保持する。
  * key は詩風のキー名（小文字・数字・記号）。未特定の数字段キーは
    "?<keypos>"（例 ?32）とし、面と keypos は確定値を保持する。
  * 解読できなかった文字（元 TSV で [xxxx] 表記）は note=undecoded-char。
"""
import csv
import re
import sys
from pathlib import Path

# Windows の標準出力（cp1252 等）は日本語を出せず print で落ちるため、
# 標準出力・標準エラーを UTF-8 に切り替える（Python 3.7+）。
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

BASE = Path.home() / "workspace/gifu"
SRC = BASE / "artifacts/wind230/decoded/kaze-dictionary.tsv"
OUT = Path(__file__).parent / "out/kaze230-generic.tsv"

KANA_RE = re.compile(r"^[ぁ-ゖー]+$")


def kata_to_hira(s: str) -> str:
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヶ" else c for c in s)


def normalize_reading(raw: str):
    """辞書メーカー要件の正規化。かな読みとして成立しなければ None。"""
    r = kata_to_hira(raw.strip())
    if r.endswith("-"):
        r = r[:-1]
    if not r or not KANA_RE.match(r):
        return None
    return r


def main() -> int:
    rows = list(csv.DictReader(SRC.open(encoding="utf-8"), delimiter="\t"))
    seen = set()
    out_rows = []
    n_special = n_undecoded = 0
    for r in rows:
        char = r["char"]
        notes = []
        if char.startswith("["):
            notes.append("undecoded-char")
            n_undecoded += 1
        reading = normalize_reading(r["yomi_hiragana"])
        if reading is None:
            reading = r["yomi_hiragana"]
            notes.append("special-reading")
            n_special += 1
        key = r["key"]
        key = f"?{r['keypos']}" if key == "?" else key.lower()
        tup = (char, reading, r["face"], key)
        if tup in seen:
            continue
        seen.add(tup)
        out_rows.append((char, reading, r["face"], key, "kaze230", ";".join(notes)))
    OUT.parent.mkdir(parents=True, exist_ok=True)
    with OUT.open("w", encoding="utf-8") as f:
        f.write("char\treading\tface\tkey\tsource\tnote\n")
        for row in out_rows:
            f.write("\t".join(row) + "\n")
    print(f"generic rows: {len(out_rows)} (special-reading rows: {n_special}, "
          f"undecoded-char rows: {n_undecoded}) -> {OUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
