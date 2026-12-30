#!/usr/bin/env python3
"""段階3-2：kaikki 経路の出典語の復元（残債2、判断事項 J4 の (a) 案）。

再裏付け台帳（step6-ledger-reattest.tsv）で出典項目が
「ruby割当て（出典語は未記録）」になっている 832組について、
kaikki の生データ（data/kaikki-japanese.jsonl）を再走査し、
ruby 割当ての出所になった語（出典語）とその読みを復元する。
あわせて手順3台帳（step6-ledger-step3.tsv）の kaikki 行 61件について、
出典語の読み（正規形の ruby 連結）を取得する（表記統一の材料）。

照合の正規化は台帳側と同じ：読みはカタカナ→ひらがな化して比べる。
出典語の優先順位：その項目の見出し語そのものの形（form の連結＝見出し語）
を優先し、同点なら先に見つけたものを採る。

出力:
  kaikki-restoration.tsv      832組の復元結果（字・読み・状態・出典語・語の読み・見出し語・pos）
  step3-kaikki-readings.tsv   手順3の kaikki 行の語の読み（字・読み・出典語・語の読み・pos照合）
"""

import json
import re
import sys
from pathlib import Path

FORMAL = Path(__file__).resolve().parent
RESEARCH = FORMAL.parent / "research"
JSONL = RESEARCH / "data" / "kaikki-japanese.jsonl"


def hira(s):
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヶ" else c for c in s)


def load_tsv(path):
    with open(path, encoding="utf-8") as f:
        header = f.readline().rstrip("\n").split("\t")
        return [dict(zip(header, line.rstrip("\n").split("\t")))
                for line in f if line.strip()]


def iter_ruby(obj):
    """JSON 値の中の "ruby" 配列（[[表記, 読み], ...]）を全て列挙する。"""
    if isinstance(obj, dict):
        rb = obj.get("ruby")
        if isinstance(rb, list) and rb and \
                all(isinstance(seg, list) and len(seg) == 2 and
                    isinstance(seg[0], str) and isinstance(seg[1], str)
                    for seg in rb):
            yield rb
        for v in obj.values():
            yield from iter_ruby(v)
    elif isinstance(obj, list):
        for v in obj:
            yield from iter_ruby(v)


def main():
    reattest = load_tsv(RESEARCH / "step6-ledger-reattest.tsv")
    targets = {}
    for r in reattest:
        if r["source"] == "kaikki" and \
                r["source_entry"] == "ruby割当て（出典語は未記録）":
            targets[(r["char"], r["reading"])] = None
    print(f"targets (reattest kaikki ruby): {len(targets)}", file=sys.stderr)

    step3 = load_tsv(RESEARCH / "step6-ledger-step3.tsv")
    s3_rows = []  # (char, reading, word, pos)
    for r in step3:
        if r["source"] != "kaikki":
            continue
        m = re.match(r"^(.*?)(?:（kaikki, pos=([a-z, ]+?)）|�)", r["source_entry"])
        word = m.group(1)
        pos = (m.group(2) or "").replace(" ", "")
        s3_rows.append((r["char"], r["reading"], word, pos))
    s3_words = {}
    for c, rd, w, pos in s3_rows:
        s3_words.setdefault(w, []).append((c, rd, pos))
    print(f"step3 kaikki rows: {len(s3_rows)}, words: {len(s3_words)}",
          file=sys.stderr)

    # 予備フィルタ：対象の字が1つも無い行は JSON 化しない
    filt_chars = set()
    for c, _ in targets:
        filt_chars.add(c)
    for w in s3_words:
        filt_chars.update(w)
    filt = re.compile("[" + re.escape("".join(sorted(filt_chars))) + "]")

    best = {}       # (char, reading) -> (score, word, reading, entry_word, pos)
    s3_cand = {}    # word -> list of (pos, reading, contains_pair_for)
    s3_fallback = {}  # word -> list of readings（sounds／head 由来）
    n_lines = 0
    with open(JSONL, encoding="utf-8") as f:
        for line in f:
            if '"ruby"' not in line or not filt.search(line):
                continue
            n_lines += 1
            d = json.loads(line)
            word = d.get("word", "")
            pos = d.get("pos", "")
            rubies = list(iter_ruby(d))
            # --- 832組の復元 ---
            for rb in rubies:
                form_text = "".join(t for t, _ in rb)
                form_reading = hira("".join(r for _, r in rb))
                for t, r in rb:
                    if len(t) != 1:
                        continue
                    key = (t, hira(r))
                    if key in targets:
                        score = 2 if form_text == word else 1
                        cur = best.get(key)
                        if cur is None or score > cur[0]:
                            best[key] = (score, form_text, form_reading,
                                         word, pos)
            # --- 手順3の語の読み（正規形） ---
            if word in s3_words:
                pairs = s3_words[word]
                for form in d.get("forms", []):
                    if "canonical" not in (form.get("tags") or []):
                        continue
                    rb = form.get("ruby")
                    if not rb or "".join(t for t, _ in rb) != word:
                        continue
                    reading = hira("".join(r for _, r in rb))
                    segs = {(t, hira(r)) for t, r in rb if len(t) == 1}
                    contains = [c for c, rd, _p in pairs if (c, rd) in segs]
                    s3_cand.setdefault(word, []).append(
                        (pos, reading, tuple(contains)))
                # 予備：自項目の sounds／head テンプレート引数からも候補を拾う
                fb = []
                for s in d.get("sounds", []):
                    other = s.get("other", "")
                    if other and all(
                            "ぁ" <= ch <= "ゖ" or "ァ" <= ch <= "ヶ"
                            or ch in "ー・" for ch in other):
                        fb.append(hira(other))
                for t in d.get("head_templates", []):
                    for v in (t.get("args") or {}).values():
                        if isinstance(v, str):
                            vv = hira(v.replace(" ", "").replace("-", ""))
                            if vv and all(
                                    "ぁ" <= ch <= "ゖ" or ch in "ー・をにが"
                                    for ch in vv):
                                fb.append(vv)
                for v in fb:
                    s3_fallback.setdefault(word, []).append(v)
    print(f"parsed lines: {n_lines}", file=sys.stderr)

    # --- 出力1：832組の復元結果 ---
    restored = 0
    with open(FORMAL / "kaikki-restoration.tsv", "w", encoding="utf-8") as f:
        f.write("char\treading\tstatus\tsource_word\tword_reading\t"
                "entry_word\tpos\n")
        for (c, rd) in sorted(targets, key=lambda p: (p[0], p[1])):
            b = best.get((c, rd))
            if b:
                restored += 1
                f.write(f"{c}\t{rd}\t復元\t{b[1]}\t{b[2]}\t{b[3]}\t{b[4]}\n")
            else:
                f.write(f"{c}\t{rd}\t未復元\t\t\t\t\n")
    print(f"restored: {restored}/{len(targets)}")

    # --- 出力2：手順3 kaikki 行の語の読み ---
    filled = 0
    with open(FORMAL / "step3-kaikki-readings.tsv", "w",
              encoding="utf-8") as f:
        f.write("char\treading\tword\tword_reading\tpos\tmatch\n")
        for c, rd, w, pos in s3_rows:
            cands = s3_cand.get(w, [])
            chosen = None
            for want in ("pair+pos", "pair", "pos", "any"):
                for cpos, creading, contains in cands:
                    ok_pair = c in contains
                    ok_pos = (cpos == pos) or \
                        (pos.startswith("name") and cpos == "name")
                    if want == "pair+pos" and ok_pair and ok_pos:
                        chosen = (creading, cpos, want)
                        break
                    if want == "pair" and ok_pair:
                        chosen = (creading, cpos, want)
                        break
                    if want == "pos" and ok_pos:
                        chosen = (creading, cpos, want)
                        break
                    if want == "any":
                        chosen = (creading, cpos, want)
                        break
                if chosen:
                    break
            if not chosen:
                # 予備候補：対象の読みを含むものを優先する
                fbs = s3_fallback.get(w, [])
                pick = next((v for v in fbs if rd in v), None) or \
                    (fbs[0] if fbs else None)
                if pick:
                    chosen = (pick, "", "fallback")
            if chosen:
                filled += 1
                f.write(f"{c}\t{rd}\t{w}\t{chosen[0]}\t{chosen[1]}\t"
                        f"{chosen[2]}\n")
            else:
                f.write(f"{c}\t{rd}\t{w}\t\t\tなし\n")
    print(f"step3 word readings: {filled}/{len(s3_rows)}")


if __name__ == "__main__":
    main()
