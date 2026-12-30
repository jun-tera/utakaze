#!/usr/bin/env python3
"""段階3-4：独立検算。

生成経路（build_stage1/2/3）とは別に、研究側の元台帳と成果物ファイルを
読み直して、件数・衝突・署名配置・台帳との一致を再確認する。
"""

import re
import sys
from pathlib import Path

FORMAL = Path(__file__).resolve().parent
RESEARCH = FORMAL.parent / "research"
KANA_RE = re.compile(r"^[ぁ-ゖー]+$")

fails = []


def check(name, cond, detail=""):
    print(f"[{'OK' if cond else 'NG'}] {name} {detail}")
    if not cond:
        fails.append(name)


def hira(s):
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヶ" else c for c in s)


def normalize(r):
    r = hira(r.strip())
    if r.endswith("-"):
        r = r[:-1]
    return r if r and KANA_RE.match(r) else None


def load(path, skip_comments=False):
    rows = []
    with open(path, encoding="utf-8") as f:
        lines = f.read().splitlines()
    if skip_comments:
        lines = [ln for ln in lines if not ln.startswith("#")]
    header = lines[0].split("\t")
    for ln in lines[1:]:
        if ln:
            rows.append(dict(zip(header, ln.split("\t"))))
    return rows


# --- 期待する読み集合を元台帳から再構成する ---
LEDGERS = ["step6-ledger-basic.tsv", "step6-ledger-reattest.tsv",
           "step6-ledger-jmdict-split.tsv", "step5-pool-ledger.tsv",
           "step6-ledger-step3.tsv"]
grades = {}
for name in LEDGERS:
    for r in load(RESEARCH / name):
        if r["grade"] == "名乗り":
            continue
        grades.setdefault((r["char"], r["reading"]), set()).add(r["grade"])
residual = {(ln.split("\t")[0], ln.split("\t")[1])
            for ln in (RESEARCH / "reattest-residual.tsv")
            .read_text(encoding="utf-8").splitlines()[1:] if ln}
local_pairs = set(grades) | residual
public_pairs = {p for p, gs in grades.items() if gs & {"S", "A"}}
check("期待集合の件数", len(local_pairs) == 17336 and
      len(public_pairs) == 17224,
      f"(local {len(local_pairs)}, public {len(public_pairs)})")

# --- 辞書4ファイル ---
def dict_pairs(rows):
    pairs = set()
    for r in rows:
        for rd in r["readings"].split(","):
            if rd:
                pairs.add((r["char"], rd))
    return pairs


for fname, expected, nexp_chars in (
        ("dictionary.tsv", public_pairs, 5889),
        ("dictionary-40.tsv", public_pairs, 5889),
        ("dictionary-local.tsv", local_pairs, 5890),
        ("dictionary-40-local.tsv", local_pairs, 5890)):
    rows = load(FORMAL / fname)
    chars = {r["char"] for r in rows}
    pairs = dict_pairs(rows)
    check(f"{fname} 字数", len(chars) == nexp_chars, f"({len(chars)})")
    check(f"{fname} 読み組が台帳の和集合と一致", pairs == expected,
          f"(file {len(pairs)} vs expected {len(expected)})")
    # 衝突（正規化読み × 面 × キー）
    seen = {}
    coll = 0
    for r in rows:
        for rd in r["readings"].split(","):
            n = normalize(rd) if rd else None
            if n is None:
                continue
            key = (n, r["face"], r["key"])
            if key in seen and seen[key] != r["char"]:
                coll += 1
            seen[key] = r["char"]
    check(f"{fname} 衝突0組", coll == 0, f"({coll})")
    # 署名配置
    sig = {}
    for r in rows:
        if r["char"] in ("風", "擬", "詩"):
            sig[r["char"]] = (r["face"], r["key"])
    check(f"{fname} 署名配置", sig == {"風": ("1", "f"), "擬": ("2", "f"),
                                       "詩": ("2", "f")}, f"({sig})")

# --- 属性表 ---
attr = load(FORMAL / "attributes.tsv")
local_rows = load(FORMAL / "dictionary-local.tsv")
check("attributes 行数・字集合", len(attr) == 5890 and
      {r["char"] for r in attr} == {r["char"] for r in local_rows},
      f"({len(attr)})")
old = {r["char"]: (r["radical"], r["components"])
       for r in load(RESEARCH / "step7-attributes.tsv")}
changed = [r["char"] for r in attr
           if r["char"] in old and
           old[r["char"]] != (r["radical"], r["components"])]
# 2026-12-30 是正で前提が変わった：既存行は浅い粒度（step7-attributes.tsv）
# ではなく、出荷済みの深い粒度（step7-attributes-deep.tsv）の部品集合を
# 全て含むことが正しい姿（生成器の和集合統合に対応する検算へ差し替え）。
# 浅い側との差分は是正の結果として出るのが正しいため、旧チェックは
# 参考値として数だけ出す
print(f"[info] attributes 浅い側から変わった既存行: {len(changed)}")
deep = {r["char"]: (r["radical"], set(r["components"].split()))
        for r in load(RESEARCH / "step7-attributes-deep.tsv")}
attr_map = {r["char"]: (r["radical"], set(r["components"].split()))
            for r in attr}
missing = [c for c in deep
           if c in attr_map and not deep[c][1] <= attr_map[c][1]]
check("attributes 深い側の部品を全て含む", not missing, f"({len(missing)})")
rad_mismatch = [c for c in deep
                if c in attr_map and deep[c][0] != attr_map[c][0]]
check("attributes 部首が深い側と一致", not rad_mismatch,
      f"({len(rad_mismatch)})")
check("attributes 部首が全字に付いている",
      all(r["radical"] for r in attr))

# --- 別枠2ファイル（データ行が研究成果物と同一） ---
for fname, nrows, nwords in (("nanori.tsv", 42, None),
                             ("jukujikun.tsv", 842, 477)):
    new = load(FORMAL / fname, skip_comments=True)
    orig = load(RESEARCH.parent / "provisional" / fname)
    same = [tuple(r.values()) for r in new] == \
        [tuple(r.values()) for r in orig]
    check(f"{fname} データ行が元の成果物と同一", same and len(new) == nrows,
          f"({len(new)}行)")
    if nwords:
        check(f"{fname} 語数", len({r['word'] for r in new}) == nwords,
              f"({len({r['word'] for r in new})})")

# --- 復元版台帳 ---
restored = load(FORMAL / "step6-ledger-reattest-restored.tsv")
check("復元版台帳の行数", len(restored) == 1719, f"({len(restored)})")
check("復元版台帳に未記録が残っていない",
      all("出典語は未記録" not in r["source_entry"] for r in restored))
orig_rt = load(RESEARCH / "step6-ledger-reattest.tsv")
diff_rows = [(a, b) for a, b in zip(orig_rt, restored)
             if a["source_entry"] != b["source_entry"]]
check("復元で変わった行は kaikki ruby の832行だけ",
      len(diff_rows) == 832 and
      all(a["source"] == "kaikki" for a, _ in diff_rows),
      f"({len(diff_rows)})")
check("復元版台帳は出典項目以外が元の台帳と同一",
      all(all(a[k] == b[k] for k in a if k != "source_entry")
          for a, b in zip(orig_rt, restored)))

# --- 表記統一版台帳 ---
unified = load(FORMAL / "step6-ledger-step3-unified.tsv")
orig_s3 = load(RESEARCH / "step6-ledger-step3.tsv")
check("統一版台帳の行数", len(unified) == 79, f"({len(unified)})")
pat = re.compile(r"^.+（[ぁ-ゖー・をにが]+）(［[^］]+］)?(／.*)?$")
bad = [r["source_entry"] for r in unified
       if r["source"] in ("kaikki", "JMdict", "JMnedict")
       and not pat.match(r["source_entry"])]
check("統一版の出典項目が標準形式に合う", not bad, f"({bad[:3]})")
check("統一版は出典項目以外が元の台帳と同一",
      all(all(a[k] == b[k] for k in a if k != "source_entry")
          for a, b in zip(orig_s3, unified)))

print()
print("FAILURES:", fails if fails else "なし")
sys.exit(1 if fails else 0)
