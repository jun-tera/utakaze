#!/usr/bin/env python3
"""Stage 2: 汎用テキスト形式 → 詩風形式（dictionary-40.tsv と同じ列構成）。

入力 : out/kaze230-generic.tsv（Stage 1 の出力）
出力 : out/utakaze-dictionary-from-kaze230.tsv  … 本体（char/face/key/readings/note）
       out/pending-number-row.tsv               … 数字段キー未特定のため保留した字
       out/symbols-from-kaze230.tsv             … 特殊読み（記号グループ）側の字
       out/verify-report.md                     … 検証レポート

使い方: generic_to_utakaze.py [汎用形式TSV] [出力接頭辞]
  引数を省略すると上記の風 2.30 用の入出力になる。接頭辞（例 sms-）を
  渡すと、出力は out/<接頭辞>utakaze-dictionary.tsv 等に変わる。
  note の出所表記は入力の source 列から取る。

詰め替え規則（正本は ~/workspace/gifu/dict-converter-plan.md）:
  * 1字 = 1スロット。読みごとにスロットが割れる字は、出現多数決で決め、
    同数なら面が小さい方、次に keys-priority-40 の順位が早いキー。
  * 特殊読み（記号グループ）の読みは漢字辞書の読みに入れず、別表へ分離する。
  * 解読不能文字は出力しない（レポートに残す）。
  * 数字段の未特定キー（?NN）の字は本体に入れず pending へ回す。
  * （読み, 面, キー）の衝突は、読みの少ない字を空きスロットへ逃がして解消する。
"""
import csv
import sys
from collections import Counter, defaultdict
from pathlib import Path

# Windows の標準出力（cp1252 等）は日本語を出せず print で落ちるため、
# 標準出力・標準エラーを UTF-8 に切り替える（Python 3.7+）。
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

BASE = Path.home() / "workspace/gifu"
HERE = Path(__file__).parent
GENERIC = Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / "out/kaze230-generic.tsv"
PREFIX = sys.argv[2] if len(sys.argv) > 2 else None
PRIORITY = BASE / "dict/keys-priority-40.tsv"
if PREFIX:
    OUT_MAIN = HERE / f"out/{PREFIX}utakaze-dictionary.tsv"
    OUT_PENDING = HERE / f"out/{PREFIX}pending-number-row.tsv"
    OUT_SYMBOLS = HERE / f"out/{PREFIX}symbols.tsv"
    OUT_REPORT = HERE / f"out/{PREFIX}verify-report.md"
else:
    OUT_MAIN = HERE / "out/utakaze-dictionary-from-kaze230.tsv"
    OUT_PENDING = HERE / "out/pending-number-row.tsv"
    OUT_SYMBOLS = HERE / "out/symbols-from-kaze230.tsv"
    OUT_REPORT = HERE / "out/verify-report.md"
MAX_FACE = 20  # keys-priority-40.tsv の面数


def load_key_order():
    """keys-priority-40.tsv から (face, key) の順位表と、面内のキー順を作る。"""
    rank = {}
    key_order_in_face = []
    rows = list(csv.DictReader(PRIORITY.open(encoding="utf-8"), delimiter="\t"))
    for r in rows:
        rank[(int(r["face"]), r["key"])] = int(r["rank"])
        if int(r["face"]) == 1:
            key_order_in_face.append(r["key"])
    return rank, key_order_in_face


def main() -> int:
    rank, key_order = load_key_order()
    rows = list(csv.DictReader(GENERIC.open(encoding="utf-8"), delimiter="\t"))
    sources = {r["source"] for r in rows if r.get("source")}
    source_tag = sources.pop() if len(sources) == 1 else "mixed"
    label = "風 2.30" if PREFIX is None else source_tag

    undecoded = [r for r in rows if "undecoded-char" in r["note"]]
    rows = [r for r in rows if "undecoded-char" not in r["note"]]
    symbol_rows = [r for r in rows if "special-reading" in r["note"]]
    normal_rows = [r for r in rows if "special-reading" not in r["note"]]

    # ---- 字ごとに集約 ----
    readings_by_char: dict[str, list[str]] = {}
    slots_by_char: dict[str, Counter] = defaultdict(Counter)
    for r in normal_rows:
        c = r["char"]
        if c not in readings_by_char:
            readings_by_char[c] = []
        if r["reading"] not in readings_by_char[c]:
            readings_by_char[c].append(r["reading"])
        slots_by_char[c][(int(r["face"]), r["key"])] += 1

    slot: dict[str, tuple[int, str]] = {}
    multi_slot_chars = []
    pending = {}
    for c, counter in slots_by_char.items():
        if len(counter) > 1:
            multi_slot_chars.append(c)
        # 多数決 → 面が小さい方 → 優先順位が早い方
        best = sorted(
            counter.items(),
            key=lambda kv: (-kv[1], kv[0][0], rank.get((kv[0][0], kv[0][1]), 10**9)),
        )[0][0]
        if best[1].startswith("?"):
            pending[c] = best
        else:
            slot[c] = best

    # ---- 衝突検出と解消 ----
    def occupancy(exclude=None):
        occ = {}
        for c, (f, k) in slot.items():
            if c == exclude:
                continue
            for rd in readings_by_char[c]:
                occ[(rd, f, k)] = c
        return occ

    relocated = {}
    for _ in range(50):
        occ = occupancy()
        collisions = defaultdict(list)
        for c, (f, k) in slot.items():
            for rd in readings_by_char[c]:
                owner = occ.get((rd, f, k))
                if owner is not None and owner != c:
                    collisions[(rd, f, k)].append(c)
        if not collisions:
            break
        # 衝突している字のうち「読みが少ない方」を逃がす
        victims = set()
        for (rd, f, k), chars in collisions.items():
            chars_all = chars + [occ[(rd, f, k)]]
            chars_all.sort(key=lambda c: (len(readings_by_char[c]), c))
            victims.add(chars_all[0])
        moved = 0
        for c in sorted(victims):
            occ = occupancy(exclude=c)
            cur_face, _ = slot[c]
            placed = None
            for f in list(range(cur_face, MAX_FACE + 1)) + list(range(1, cur_face)):
                for k in key_order:
                    if all((rd, f, k) not in occ for rd in readings_by_char[c]):
                        placed = (f, k)
                        break
                if placed:
                    break
            if placed and placed != slot[c]:
                relocated[c] = (slot[c], placed)
                slot[c] = placed
                moved += 1
        if moved == 0:
            break

    occ = occupancy()
    leftover = [(rd, f, k) for c, (f, k) in slot.items()
                for rd in readings_by_char[c] if occ.get((rd, f, k)) not in (None, c)]

    # ---- 出力 ----
    with OUT_MAIN.open("w", encoding="utf-8") as fh:
        fh.write("char\tface\tkey\treadings\tnote\n")
        for c in sorted(slot, key=lambda c: (slot[c][0], rank.get(slot[c], 10**9), c)):
            notes = [f"from:{source_tag}"]
            if c in multi_slot_chars:
                others = [f"{f}{k}" for (f, k) in slots_by_char[c] if (f, k) != slot[c]]
                notes.append("multi-slot:他=" + ",".join(others))
            if c in relocated:
                (of, ok), (nf, nk) = relocated[c]
                notes.append(f"relocated:{of}{ok}->{nf}{nk}")
            fh.write(f"{c}\t{slot[c][0]}\t{slot[c][1]}\t"
                     f"{','.join(readings_by_char[c])}\t{';'.join(notes)}\n")

    with OUT_PENDING.open("w", encoding="utf-8") as fh:
        fh.write("char\tface\tkeypos\treadings\tnote\n")
        for c, (f, k) in sorted(pending.items()):
            fh.write(f"{c}\t{f}\t{k[1:]}\t{','.join(readings_by_char[c])}\t"
                     f"from:{source_tag};数字段キー未特定\n")

    sym_seen = set()
    with OUT_SYMBOLS.open("w", encoding="utf-8") as fh:
        fh.write("char\treading\tface\tkey\tnote\n")
        for r in symbol_rows:
            tup = (r["char"], r["reading"], r["face"], r["key"])
            if tup in sym_seen:
                continue
            sym_seen.add(tup)
            fh.write("\t".join(tup) + f"\tfrom:{source_tag};特殊読みグループ\n")

    # ---- 検証 ----
    total_pairs = sum(len(v) for v in readings_by_char.values())
    kept_pairs = sum(len(readings_by_char[c]) for c in slot)
    preserved = 0
    for r in normal_rows:
        c = r["char"]
        if c in slot and not r["key"].startswith("?"):
            if slot[c] == (int(r["face"]), r["key"]):
                preserved += 1
    valid_keys = set(key_order)
    bad_keys = [c for c, (f, k) in slot.items() if k not in valid_keys]

    report = f"""# 詩風形式への詰め替え 検証レポート（{label} → 詩風）

* 汎用形式の入力行数: {len(rows) + len(undecoded)}（うち解読不能文字 {len(undecoded)} 行は除外）
* 特殊読み（記号グループ）行: {len(symbol_rows)} → {OUT_SYMBOLS.name} へ分離
* 通常読みの (字, 読み) 組: {total_pairs}
* 本体へ収録した字: {len(slot)} 字 / 読み {kept_pairs} 組
* 数字段キー未特定で保留した字: {len(pending)} 字（{OUT_PENDING.name}）
* 読みでスロットが割れていた字: {len(multi_slot_chars)} 字（多数決で1つに決定、note に記録）
* 衝突回避でスロットを移した字: {len(relocated)} 字（note に記録）
* 解消しきれなかった衝突: {len(leftover)} 件
* キーが詩風40キーの集合に無い字: {len(bad_keys)} 字
* 位置の保存率: 元の (字, 読み) 行 {sum(1 for r in normal_rows if not r['key'].startswith('?'))} 件中、
  詰め替え後も同じ (面, キー) にあるもの {preserved} 件
"""
    OUT_REPORT.write_text(report, encoding="utf-8")
    print(report)
    return 0 if not leftover and not bad_keys else 1


if __name__ == "__main__":
    sys.exit(main())
