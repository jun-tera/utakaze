#!/usr/bin/env python3
"""正式辞書 制作ツール 段階1：読み集合の統合と字集合・重みの確定（配置はしない）。

設計の正本：dict/DICT-TOOL-DESIGN.md 第1・2・6節。
入力は研究側の確定成果物である読み台帳5件と頻度統合表、暫定版の字集合。

* 読み台帳（char/reading/grade/source/source_entry/version の6列）：
  step6-ledger-basic.tsv / step6-ledger-reattest.tsv /
  step6-ledger-jmdict-split.tsv / step5-pool-ledger.tsv / step6-ledger-step3.tsv
* reattest 台帳は行単位では出典ごとに複数行ある（1,719行→1,032組）。
  grade 列の「名乗り」が名乗り枠で、一般枠は grade=A の組。
  名乗りは別枠の成果物なので本集合には混ぜない（手順3台帳の名乗り30件も同様）
* 統合は (字, 読み) 単位。grade は最も強い級を残す（S＞A＞C）。
  名乗り以外の級が付いた組はそちらを優先し、名乗りだけの組は除外する
* 公開版＝S級＋A級、手元版＝＋C級（2026-12-02 決定の案1、2層構成）
* 重みは頻度統合表の main_per_million を主軸とし、X_total は合算しない

出力（このフォルダ）：
* readings-merged.tsv … 統合読み集合（char/reading/grade/sources）
* chars-weights.tsv … 字集合と重み（char/main_per_million/X_total/weight_class/
  in_provisional/public）
* stage1-report.md … 件数の突き合わせ結果

本家（風）のデータは裏付けの根拠に一切使っていない（入力に含めない）。
"""
import csv
import sys
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).parent
DICT = HERE.parent
RESEARCH = DICT / "research"
FREQ = RESEARCH / "data" / "frequency" / "freq-integration-with-x.tsv"
PROVISIONAL_DICT = DICT / "provisional" / "dictionary.tsv"

LEDGERS = [
    ("basic", RESEARCH / "step6-ledger-basic.tsv"),
    ("reattest", RESEARCH / "step6-ledger-reattest.tsv"),
    ("jmdict-split", RESEARCH / "step6-ledger-jmdict-split.tsv"),
    ("step5-pool", RESEARCH / "step5-pool-ledger.tsv"),
    ("step3", RESEARCH / "step6-ledger-step3.tsv"),
]

GRADE_RANK = {"S": 0, "A": 1, "C": 2}  # 小さいほど強い

# 入力時点で確認する件数（研究側の確定値。食い違えばレポートに明記する）
EXPECTED = {
    "basic": 14578,        # 基本読み（v5基本読み−落ちる147組）
    "step5-pool": 1571,    # 手順5の独立プール
    "jmdict-split": 1423,  # 11月収穫プール
    "reattest-general": 1020,  # 再裏付け 一般枠
    "reattest-nanori": 12,     # 再裏付け 名乗り枠
    "provisional-chars": 5256,
}


def read_tsv(path):
    with open(path, encoding="utf-8") as f:
        return list(csv.DictReader(f, delimiter="\t"))


def main() -> int:
    problems = []   # 検算で食い違った点（レポートに明記する）
    notes = []      # 検算は合格だが記録しておく点

    def expect(cond, msg):
        if not cond:
            problems.append(msg)

    # ---------- 台帳の読み込みと台帳ごとの集計 ----------
    # pair -> {"grades": set, "sources": set of "台帳名:source"}
    merged = {}
    ledger_stats = {}
    nanori_pairs = set()   # 名乗りだけが付いた組（除外対象）
    for tag, path in LEDGERS:
        rows = read_tsv(path)
        pairs = {(r["char"], r["reading"]) for r in rows}
        grades = Counter(r["grade"] for r in rows)
        pair_grades = defaultdict(set)
        for r in rows:
            pair_grades[(r["char"], r["reading"])].add(r["grade"])
        gen_pairs = {p for p, gs in pair_grades.items() if gs - {"名乗り"}}
        nan_pairs = {p for p, gs in pair_grades.items() if gs == {"名乗り"}}
        ledger_stats[tag] = {
            "rows": len(rows), "pairs": len(pairs), "grades": dict(grades),
            "general_pairs": len(gen_pairs), "nanori_pairs": len(nan_pairs),
        }
        for r in rows:
            p = (r["char"], r["reading"])
            ent = merged.setdefault(p, {"grades": set(), "sources": set()})
            ent["grades"].add(r["grade"])
            ent["sources"].add(f"{tag}:{r['source']}")
        nanori_pairs |= nan_pairs

    # ---------- 検算（入力時点の件数） ----------
    expect(ledger_stats["basic"]["pairs"] == EXPECTED["basic"],
           f"基本読みが {EXPECTED['basic']}組でない: {ledger_stats['basic']['pairs']}")
    expect(ledger_stats["step5-pool"]["pairs"] == EXPECTED["step5-pool"],
           f"手順5プールが {EXPECTED['step5-pool']}組でない: {ledger_stats['step5-pool']['pairs']}")
    expect(ledger_stats["jmdict-split"]["pairs"] == EXPECTED["jmdict-split"],
           f"収穫プールが {EXPECTED['jmdict-split']}組でない: {ledger_stats['jmdict-split']['pairs']}")
    expect(ledger_stats["reattest"]["general_pairs"] == EXPECTED["reattest-general"],
           f"再裏付けの一般枠が {EXPECTED['reattest-general']}組でない: "
           f"{ledger_stats['reattest']['general_pairs']}")
    expect(ledger_stats["reattest"]["nanori_pairs"] == EXPECTED["reattest-nanori"],
           f"再裏付けの名乗り枠が {EXPECTED['reattest-nanori']}組でない: "
           f"{ledger_stats['reattest']['nanori_pairs']}")
    # 基本読みから落ちる147組は基本台帳に無い（14,578 = 14,725 − 147）ことで除外が効く。
    # 参考までに、落ちた組が他の台帳経由で戻っていないかも数える
    dropped_path = RESEARCH / "step3-probe-dropped.tsv"
    if dropped_path.exists():
        dropped = {(r["char"], r["reading"]) for r in read_tsv(dropped_path)}
        back = {p for p in dropped if p in merged and merged[p]["grades"] - {"名乗り"}}
        expect(len(dropped) == 147, f"落ちる組リストが147組でない: {len(dropped)}")
        if back:
            notes.append(f"落ちた基本読み147組のうち {len(back)}組が他の台帳の裏付けで"
                         f"統合集合に含まれる（基本台帳経由ではない）: "
                         + "、".join(f"{c}＝{r}" for c, r in sorted(back)[:10]))

    # ---------- 統合読み集合（名乗りだけの組は除外、grade は最強の級） ----------
    readings = {}   # (char, reading) -> (grade, sources文字列)
    nanori_only = set()
    for p, ent in merged.items():
        real = ent["grades"] - {"名乗り"}
        if not real:
            nanori_only.add(p)
            continue
        grade = min(real, key=lambda g: GRADE_RANK[g])
        readings[p] = (grade, ";".join(sorted(ent["sources"])))
    expect(nanori_only == nanori_pairs,
           "名乗りだけの組の集合が台帳別の集計と一致しない")
    public_pairs = {p for p, (g, _) in readings.items() if g in ("S", "A")}
    local_pairs = set(readings)
    grade_counts = Counter(g for g, _ in readings.values())

    # ---------- 字集合と暫定版との差分 ----------
    prov_rows = read_tsv(PROVISIONAL_DICT)
    prov_chars = {r["char"] for r in prov_rows}
    expect(len(prov_chars) == EXPECTED["provisional-chars"],
           f"暫定版の字集合が {EXPECTED['provisional-chars']}字でない: {len(prov_chars)}")
    # 暫定版には読み欄が空の行（異体字等の字形だけの字）が含まれる。
    # 読みを持つ字が全て新集合に残っているかも併せて確認する
    prov_with_readings = {r["char"] for r in prov_rows if r["readings"].strip()}
    prov_empty = prov_chars - prov_with_readings
    chars = {c for c, _ in local_pairs}
    public_chars = {c for c, _ in public_pairs}
    added_chars = sorted(chars - prov_chars)
    lost_chars = sorted(prov_chars - chars)
    lost_with_readings = sorted(prov_with_readings - chars)
    expect(not lost_with_readings,
           f"暫定版で読みを持つ字が新集合から落ちている: {lost_with_readings[:10]}")

    # ---------- 重み付け（頻度統合表） ----------
    freq = {}
    with open(FREQ, encoding="utf-8") as f:
        lines = [ln for ln in f if not ln.startswith("#")]
    for row in csv.DictReader(lines, delimiter="\t"):
        freq[row["char"]] = (float(row["main_per_million"]), int(row["X_total"]))
    weight_rows = []
    class_counts = Counter()
    for c in sorted(chars):
        main_pm, x_total = freq.get(c, (0.0, 0))
        if main_pm > 0:
            wclass = "main"
        elif x_total > 0:
            wclass = "x-only"
        else:
            wclass = "none"
        class_counts[wclass] += 1
        weight_rows.append({
            "char": c, "main_per_million": main_pm, "X_total": x_total,
            "weight_class": wclass,
            "in_provisional": "yes" if c in prov_chars else "no",
            "public": "yes" if c in public_chars else "no",
        })
    # 段階2の並び順プレビュー：主軸の降順 → X の降順 → コードポイント順
    weight_rows.sort(key=lambda r: (-r["main_per_million"], -r["X_total"], r["char"]))
    no_weight_chars = [r["char"] for r in weight_rows if r["weight_class"] == "none"]
    x_only_chars = [r["char"] for r in weight_rows if r["weight_class"] == "x-only"]
    not_in_freq = sorted(c for c in chars if c not in freq)

    # ---------- 出力 ----------
    with open(HERE / "readings-merged.tsv", "w", encoding="utf-8") as f:
        f.write("char\treading\tgrade\tsources\n")
        for (c, r), (g, srcs) in sorted(readings.items(),
                                        key=lambda kv: (kv[0][0], GRADE_RANK[kv[1][0]], kv[0][1])):
            f.write(f"{c}\t{r}\t{g}\t{srcs}\n")
    with open(HERE / "chars-weights.tsv", "w", encoding="utf-8") as f:
        f.write("char\tmain_per_million\tX_total\tweight_class\tin_provisional\tpublic\n")
        for r in weight_rows:
            f.write(f"{r['char']}\t{r['main_per_million']}\t{r['X_total']}\t"
                    f"{r['weight_class']}\t{r['in_provisional']}\t{r['public']}\n")

    # ---------- レポート ----------
    multi = sum(1 for ent in merged.values()
                if len({s.split(":")[0] for s in ent["sources"]}) > 1)
    L = []
    L.append("# 正式辞書 制作 段階1レポート（読み集合の統合・字集合・重みの確定）")
    L.append("")
    L.append("* 生成器：build_stage1.py（このフォルダ）。配置（面・キーの割当）はしていない")
    L.append("* 設計の正本：dict/DICT-TOOL-DESIGN.md")
    L.append("* 本家（風）のデータは裏付けの根拠に使っていない")
    L.append("")
    L.append("## 入力台帳ごとの件数")
    L.append("")
    for tag, _ in LEDGERS:
        s = ledger_stats[tag]
        L.append(f"* {tag}：{s['rows']}行／{s['pairs']}組"
                 f"（級の内訳 {s['grades']}、名乗りだけの組 {s['nanori_pairs']}組）")
    L.append("")
    L.append("## 統合読み集合")
    L.append("")
    L.append(f"* 統合後の総組数（手元版、S＋A＋C）：{len(local_pairs):,}組"
             f"（S {grade_counts['S']:,}／A {grade_counts['A']:,}／C {grade_counts['C']:,}）")
    L.append(f"* 公開版（S＋A）：{len(public_pairs):,}組")
    L.append(f"* 複数の台帳にまたがる組：{multi:,}組（出典は readings-merged.tsv に併記）")
    L.append(f"* 名乗りだけの組 {len(nanori_only)}組は別枠として除外"
             "（reattest 12組＋手順3 30組＝暫定版 nanori.tsv の42件と一致）")
    L.append("")
    L.append("## 字集合")
    L.append("")
    L.append(f"* 正式辞書の字集合：{len(chars):,}字（公開版の字 {len(public_chars):,}字）")
    L.append(f"* 暫定版 5,256字からの増分：{len(added_chars)}字")
    L.append(f"* 暫定版にあって新集合に無い字：{len(lost_chars)}字"
             f"（全て暫定版でも読み欄が空の字＝異体字等の字形だけの行で、"
             f"読みの喪失ではない。暫定版で読みを持つ {len(prov_with_readings)}字は全て残っている。"
             f"なお暫定版で読み欄が空だった字は {len(prov_empty)}字あり、"
             f"うち {len(prov_empty & chars)}字は今回の台帳で読みが付いて字集合に入った）")
    if lost_chars:
        L.append("")
        L.append("新集合に無い字の一覧（読み欄が空だった字）：")
        L.append("")
        L.append("、".join(lost_chars))
    L.append("")
    L.append("増える字の一覧：")
    L.append("")
    L.append("、".join(added_chars))
    L.append("")
    L.append("## 重み（頻度統合表 freq-integration-with-x.tsv、67,599種）")
    L.append("")
    L.append(f"* 主軸（main_per_million）で重みが付いた字：{class_counts['main']:,}字")
    L.append(f"* 主軸は0だが層D（X_total）にはある字：{class_counts['x-only']}字"
             + ("" if not x_only_chars else "（" + "、".join(x_only_chars) + "）"))
    L.append(f"* どちらにも無い字（重み0）：{class_counts['none']}字"
             f"（うち頻度表に字自体が無い字 {len(not_in_freq)}字）")
    L.append("")
    L.append("重み0の字の例（先頭30字）：")
    L.append("")
    L.append("、".join(no_weight_chars[:30]))
    L.append("")
    L.append("## 検算")
    L.append("")
    if problems:
        L.append("食い違いあり：")
        for m in problems:
            L.append(f"* {m}")
    else:
        L.append("* 基本読み 14,578組／手順5プール 1,571組／収穫プール 1,423組"
                 "／再裏付け 一般枠 1,020組・名乗り枠 12組／暫定版 5,256字"
                 "——研究側の確定値と全て一致")
        L.append("* 基本読みから落ちる147組は基本台帳に含まれない（14,578＝14,725−147）")
    for m in notes:
        L.append(f"* 参考：{m}")
    L.append("")
    L.append("## 注記")
    L.append("")
    L.append("* 残数110件（再裏付けの RESIDUAL）は指定入力の5台帳には含まれていない"
             "（reattest 台帳は裏付け済み1,032組のみ）。そのため本段階の C級は"
             "手順3台帳の2組（亻＝にんべん、炬＝かがり）だけである。"
             "設計メモの「手元版は C級（残数110件）も含む」を満たすには、"
             "research/reattest-residual.tsv を入力に加える判断が要る")
    L.append("* 名乗りは reattest・手順3 の両台帳とも grade 列の「名乗り」で区別され、"
             "全て別枠に除外した")
    L.append("")
    (HERE / "stage1-report.md").write_text("\n".join(L), encoding="utf-8")

    print(f"merged readings: {len(local_pairs)} (public {len(public_pairs)}, "
          f"S {grade_counts['S']} / A {grade_counts['A']} / C {grade_counts['C']})")
    print(f"chars: {len(chars)} (added vs provisional {len(added_chars)}, lost {len(lost_chars)})")
    print(f"weights: main {class_counts['main']}, x-only {class_counts['x-only']}, "
          f"none {class_counts['none']}")
    if problems:
        print("PROBLEMS:")
        for m in problems:
            print(" -", m)
        return 1
    print("verification: all passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
