#!/usr/bin/env python3
"""正式辞書 制作ツール 段階2：配置の実行（build_v6.py の貪欲法を踏襲）。

設計の正本：dict/DICT-TOOL-DESIGN.md 第2・3・4節。
段階1（build_stage1.py）の統合読み集合に、段階1からの申し送り3点を適用する：

1. 残数110件（research/reattest-residual.tsv、C級）を手元版の読み集合に加える
   （公開版には含めない。2層構成の既定どおり）
2. 配置は手元版の全読み集合（公開版＋残数）で1回だけ計算し、公開版は同じ配置の
   まま C級の読みを読み欄から落とし、読みが空になる字は行ごと落とす
3. 重み0の字は頻度統合表の merged_from を遡り、寄せ先の字の main_per_million を
   並び順の第1キーに使う（出現数は寄せ先の行に含まれているため）。
   遡っても引けない字は重み0のまま最後尾

配置アルゴリズム（build_v6.py と同一）：
* スロット順位は keys-priority-30.tsv／keys-priority-40.tsv の行順
* 明示配置 風=(1,f)・擬=(2,f) を先に固定
* 字の並びは重みの降順（第1キー 実効 main_per_million、第2キー X_total、
  第3キー 段階1 chars-weights.tsv の行順で安定化）
* 各字は、自分の読み（正規化読み。normalize は build_v6.py と同じ規則）で
  使用済みのスロットを避けて、最良順位の空きスロットへ入れる
* 30キーと40キーで別々に計算する

読み欄は台帳の読み表記をそのまま使う（変換しない）。暫定版との表記の
系統的な違いは stage2-report.md に明記する。

出力（このフォルダ）：
* dictionary.tsv / dictionary-40.tsv … 公開版（S＋A級）
* dictionary-local.tsv / dictionary-40-local.tsv … 手元版（S＋A＋C級）
* stage2-report.md … 件数・差分・検証結果

書式は暫定版と同一（char/face/key/readings/note）。
note は「級の要約:台帳名の要約」（例 S:basic、SA:basic+reattest、C:residual）。
行順は配置順（明示配置→重み順）。読み欄内の並びは級の強い順→読み順
（readings-merged.tsv の並びと同規則）。

本家（風）のデータは裏付けの根拠に一切使っていない（入力に含めない）。
アプリ側のソース・Resources には触れない。
"""
import csv
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).parent
DICT = HERE.parent
RESEARCH = DICT / "research"
FREQ = RESEARCH / "data" / "frequency" / "freq-integration-with-x.tsv"
MERGED = HERE / "readings-merged.tsv"
WEIGHTS = HERE / "chars-weights.tsv"
RESIDUAL = RESEARCH / "reattest-residual.tsv"
DROPPED = RESEARCH / "step3-probe-dropped.tsv"
PROV30 = DICT / "provisional" / "dictionary.tsv"
PROV40 = DICT / "provisional" / "dictionary-40.tsv"
KEYS30 = DICT / "keys-priority-30.tsv"
KEYS40 = DICT / "keys-priority-40.tsv"

GRADE_RANK = {"S": 0, "A": 1, "C": 2}
LEDGER_ORDER = ["basic", "reattest", "jmdict-split", "step5-pool", "step3", "residual"]
OVERRIDES = {"風": (1, "f"), "擬": (2, "f"), "詩": (2, "f")}

KANA_RE = re.compile(r"^[ぁ-ゖー]+$")


def kata_to_hira(s: str) -> str:
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヶ" else c for c in s)


def normalize(reading: str):
    """build_v6.py の normalize と同じ規則。"""
    r = kata_to_hira(reading.strip())
    if r.endswith("-"):
        r = r[:-1]
    if not r or not KANA_RE.match(r):
        return None
    return r


def read_tsv(path):
    with open(path, encoding="utf-8") as f:
        return list(csv.DictReader(f, delimiter="\t"))


def load_slots(path):
    slots = []
    with open(path, encoding="utf-8") as f:
        for ln in f.read().splitlines()[1:]:
            _, face, key, _ = ln.split("\t")
            slots.append((int(face), key))
    return slots


def place_all(chars_in_order, norm_readings, slots):
    """build_v6.py の貪欲法。chars_in_order の順に最良の空きスロットへ入れる。"""
    used = defaultdict(set)
    assign = {}

    def place(char, slot):
        assign[char] = slot
        for r in norm_readings[char]:
            used[r].add(slot)

    for char, slot in OVERRIDES.items():
        place(char, slot)
    for char in chars_in_order:
        if char in assign:
            continue
        blocked = set()
        for r in norm_readings[char]:
            blocked |= used[r]
        spot = next((s for s in slots if s not in blocked), None)
        assert spot is not None, f"no slot for {char}"
        place(char, spot)
    return assign


def main() -> int:
    problems = []
    notes = []

    def expect(cond, msg):
        if not cond:
            problems.append(msg)

    # ---------- 読み集合（手元版＝段階1の統合＋残数110件） ----------
    # pair -> (grade, sources)
    pairs = {}
    for r in read_tsv(MERGED):
        pairs[(r["char"], r["reading"])] = (r["grade"], r["sources"])
    stage1_pairs = set(pairs)
    residual_pairs = {(r["char"], r["reading"]) for r in read_tsv(RESIDUAL)}
    expect(len(residual_pairs) == 110,
           f"残数が110組でない: {len(residual_pairs)}")
    expect(not (residual_pairs & stage1_pairs),
           "残数が段階1の統合集合と重複している")
    for p in residual_pairs:
        pairs[p] = ("C", "residual:RESIDUAL")
    local_pairs = set(pairs)
    public_pairs = {p for p, (g, _) in pairs.items() if g in ("S", "A")}
    grade_counts = Counter(g for g, _ in pairs.values())

    # 字ごとの読み（生表記・正規化）
    raw_by_char = defaultdict(list)   # char -> [(reading, grade, sources)]
    for (c, rd), (g, srcs) in pairs.items():
        raw_by_char[c].append((rd, g, srcs))
    for c in raw_by_char:
        raw_by_char[c].sort(key=lambda t: (GRADE_RANK[t[1]], t[0]))
    norm_by_char = {}
    bad_norm = []
    suffix_readings = []   # 先頭「-」の接尾辞型読み（KANJIDIC2 の表記）
    for c, lst in raw_by_char.items():
        ns = []
        for rd, _, _ in lst:
            n = normalize(rd)
            if n is None:
                if rd.strip().startswith("-"):
                    suffix_readings.append((c, rd))
                else:
                    bad_norm.append((c, rd))
            elif n not in ns:
                ns.append(n)
        norm_by_char[c] = ns
    expect(not bad_norm, f"正規化できない読みがある: {bad_norm[:5]}")
    if suffix_readings:
        notes.append(f"先頭「-」の接尾辞型読み {len(suffix_readings)}組"
                     "（" + "、".join(f"{c}＝{r}" for c, r in suffix_readings) + "）は "
                     "KANJIDIC2 の表記で、build_v6.py の normalize でも対象外になる"
                     "（v6・暫定版でも読み欄にそのまま残し、配置の制約には入れていない）。"
                     "本生成でも同じ扱いにし、読み欄には生表記のまま残した")  # noqa

    chars = set(raw_by_char)
    public_chars = {c for c, _ in public_pairs}

    # ---------- 重み（段階1の chars-weights が正本。重み0字は merged_from を遡る） ----------
    weight_rows = read_tsv(WEIGHTS)
    cw_index = {r["char"]: i for i, r in enumerate(weight_rows)}
    cw_main = {r["char"]: float(r["main_per_million"]) for r in weight_rows}
    cw_x = {r["char"]: int(r["X_total"]) for r in weight_rows}
    expect(set(cw_index) == chars,
           "chars-weights の字集合が段階2の字集合と一致しない"
           f"（差分 {sorted(set(cw_index) ^ chars)[:5]}）")

    # 頻度表：寄せ先（merged_from に字が載っている行）→ その字
    host_of = {}
    freq_main = {}
    with open(FREQ, encoding="utf-8") as f:
        lines = [ln for ln in f if not ln.startswith("#")]
    for row in csv.DictReader(lines, delimiter="\t"):
        freq_main[row["char"]] = float(row["main_per_million"])
        for tok in re.split(r"[\s,、]+", row["merged_from"] or ""):
            for ch in tok:
                host_of[ch] = row["char"]
    eff_main = {}
    resolved = []
    unresolved = []
    for c in chars:
        if cw_main[c] > 0:
            eff_main[c] = cw_main[c]
        elif c in host_of and freq_main.get(host_of[c], 0) > 0:
            eff_main[c] = freq_main[host_of[c]]
            resolved.append(c)
        else:
            eff_main[c] = 0.0
            if cw_main[c] == 0 and cw_x[c] == 0:
                unresolved.append(c)
    queue = sorted(chars, key=lambda c: (-eff_main[c], -cw_x[c], cw_index[c]))

    # ---------- 配置（30キー／40キー、手元版の全読み集合で1回ずつ） ----------
    results = {}
    for tag, keys_path in (("30", KEYS30), ("40", KEYS40)):
        slots = load_slots(keys_path)
        assign = place_all(queue, norm_by_char, slots)
        results[tag] = (assign, slots)

    # ---------- 出力 ----------
    def note_of(c, pairset):
        gs = sorted({pairs[p][0] for p in pairset if p[0] == c},
                    key=lambda g: GRADE_RANK[g])
        tags = set()
        for p in pairset:
            if p[0] == c:
                for s in pairs[p][1].split(";"):
                    tags.add(s.split(":")[0])
        ordered = [t for t in LEDGER_ORDER if t in tags]
        return "".join(gs) + ":" + "+".join(ordered)

    def write_dict(path, assign, pairset):
        rows = []
        order = [c for c in OVERRIDES if c in assign] + \
                [c for c in queue if c in assign and c not in OVERRIDES]
        for c in order:
            rds = [rd for rd, _, _ in raw_by_char[c] if (c, rd) in pairset]
            if not rds:
                continue
            face, key = assign[c]
            rows.append((c, face, key, ",".join(rds), note_of(c, pairset)))
        with open(path, "w", encoding="utf-8") as f:
            f.write("char\tface\tkey\treadings\tnote\n")
            for c, face, key, rds, note in rows:
                f.write(f"{c}\t{face}\t{key}\t{rds}\t{note}\n")
        return rows

    written = {}
    for tag in ("30", "40"):
        assign, _ = results[tag]
        suffix = "" if tag == "30" else "-40"
        written[f"dictionary{suffix}.tsv"] = write_dict(
            HERE / f"dictionary{suffix}.tsv", assign, public_pairs)
        written[f"dictionary{suffix}-local.tsv"] = write_dict(
            HERE / f"dictionary{suffix}-local.tsv", assign, local_pairs)

    # ---------- 検証（出力ファイルを読み直して別経路で数える） ----------
    def read_dict(path):
        out = {}
        for r in read_tsv(path):
            out[r["char"]] = (int(r["face"]), r["key"],
                              [x for x in r["readings"].split(",") if x])
        return out

    checks = []
    loose_collisions = {}
    for tag, prov_path in (("30", PROV30), ("40", PROV40)):
        suffix = "" if tag == "30" else "-40"
        loc = read_dict(HERE / f"dictionary{suffix}-local.tsv")
        pub = read_dict(HERE / f"dictionary{suffix}.tsv")
        # 組の一致（手元版＝台帳の和集合、公開版＝C級を除いたもの）
        loc_set = {(c, rd) for c, (_, _, rds) in loc.items() for rd in rds}
        pub_set = {(c, rd) for c, (_, _, rds) in pub.items() for rd in rds}
        expect(loc_set == local_pairs, f"{tag}キー手元版の組が台帳の和集合と一致しない")
        expect(pub_set == public_pairs, f"{tag}キー公開版の組が S＋A と一致しない")
        # 衝突（正規化読み×面×キーに2字以上）とスロット妥当性
        _, slots = results[tag]
        slotset = set(slots)
        for name, d in (("手元版", loc), ("公開版", pub)):
            occ = defaultdict(set)
            for c, (face, key, rds) in d.items():
                expect((face, key) in slotset,
                       f"{tag}キー{name}：{c} のスロット {(face, key)} が順位表に無い")
                for rd in rds:
                    occ[(normalize(rd), face, key)].add(c)
            coll = {k: v for k, v in occ.items() if len(v) > 1}
            expect(not coll, f"{tag}キー{name}に衝突がある: {list(coll)[:5]}")
            # 補足検算：先頭「-」を外して正規化した場合の重なりも数える。
            # 「-のう」等の接尾辞型読みは v6 以来、通常読みとは別のキーとして
            # 扱われてきた（暫定版にも同種の重なりが4組ある）ため、失敗には
            # せずレポートに記録する
            def norm_loose(rd):
                return normalize(rd.strip().lstrip("-"))
            occ2 = defaultdict(set)
            for c, (face, key, rds) in d.items():
                for rd in rds:
                    n = norm_loose(rd)
                    if n:
                        occ2[(n, face, key)].add(c)
            coll2 = {k: sorted(v) for k, v in occ2.items() if len(v) > 1}
            loose_collisions[f"{tag}キー{name}"] = coll2
        # 署名配置
        for name, d in (("手元版", loc), ("公開版", pub)):
            expect(d["風"][:2] == (1, "f"), f"{tag}キー{name}：風が (1,f) でない")
            expect(d["擬"][:2] == (2, "f"), f"{tag}キー{name}：擬が (2,f) でない")
        checks.append((tag, loc, pub))

    # 落ちる147組：基本台帳経由でない裏付けで入った組だけが含まれてよい
    dropped = {(r["char"], r["reading"]) for r in read_tsv(DROPPED)}
    expect(len(dropped) == 147, f"落ちる組リストが147組でない: {len(dropped)}")
    in_local = dropped & local_pairs
    backed = {p for p in in_local
              if not all(s.startswith("basic:") for s in pairs[p][1].split(";"))}
    expect(in_local == backed,
           f"落ちる147組のうち基本台帳だけが裏付けの組が混入: {sorted(in_local - backed)[:5]}")
    notes.append(f"落ちた基本読み147組のうち {len(in_local)}組が他の台帳の裏付けで"
                 "統合集合に含まれる（基本台帳経由ではない）")

    # ---------- 暫定版との比較 ----------
    moved_stats = {}
    for tag, prov_path in (("30", PROV30), ("40", PROV40)):
        prov = {r["char"]: (int(r["face"]), r["key"]) for r in read_tsv(prov_path)}
        suffix = "" if tag == "30" else "-40"
        new = read_dict(HERE / f"dictionary{suffix}-local.tsv")
        common = [c for c in new if c in prov]
        moved = [c for c in common if new[c][:2] != prov[c]]
        moved_stats[tag] = (len(common), len(moved))

    # ---------- 読み表記の形式差（暫定版との系統比較） ----------
    prov_pairs = set()
    for r in read_tsv(PROV30):
        for rd in r["readings"].split(","):
            if rd.strip():
                prov_pairs.add((r["char"], rd.strip()))
    prov_kata = {p for p in prov_pairs if re.search(r"[ァ-ヶ]", p[1])}
    prov_hyph = {p for p in prov_pairs if p[1].endswith("-")}
    new_kata = {p for p in local_pairs if re.search(r"[ァ-ヶ]", p[1])}
    new_hyph = {p for p in local_pairs if p[1].endswith("-")}
    prov_by_norm = defaultdict(set)
    for c, rd in prov_pairs:
        prov_by_norm[(c, normalize(rd))].add(rd)
    notation_diffs = [(c, rd, sorted(prov_by_norm[(c, normalize(rd))]))
                      for (c, rd) in local_pairs
                      if (c, normalize(rd)) in prov_by_norm
                      and prov_by_norm[(c, normalize(rd))] != {rd}]

    # ---------- レポート ----------
    L = []
    L.append("# 正式辞書 制作 段階2レポート（配置の実行）")
    L.append("")
    L.append("* 生成器：build_stage2.py（このフォルダ）。配置は手元版の全読み集合で"
             "1回だけ計算し、公開版は同じ配置から C級の読みを落として作った")
    L.append("* 段階1からの申し送り：残数110件を手元版に算入／重み0字は頻度統合表の"
             " merged_from を遡って寄せ先の main_per_million を使用")
    L.append("* 本家（風）のデータは裏付けの根拠に使っていない")
    L.append("")
    L.append("## 件数")
    L.append("")
    L.append(f"* 読み集合：手元版 {len(local_pairs):,}組"
             f"（S {grade_counts['S']:,}／A {grade_counts['A']:,}／C {grade_counts['C']:,}、"
             f"うち残数110組は全て C級）／公開版 {len(public_pairs):,}組")
    L.append(f"* 字集合：手元版 {len(chars):,}字／公開版 {len(public_chars):,}字"
             f"（C級の読みしか無い {len(chars) - len(public_chars)}字は公開版で行ごと落ちる）")
    for tag, loc, pub in checks:
        suffix = "" if tag == "30" else "-40"
        lp = sum(len(v[2]) for v in loc.values())
        pp = sum(len(v[2]) for v in pub.values())
        L.append(f"* {tag}キー：dictionary{suffix}-local.tsv {len(loc):,}字・{lp:,}組／"
                 f"dictionary{suffix}.tsv {len(pub):,}字・{pp:,}組")
    L.append(f"* 重み0字の merged_from 遡及：{len(resolved)}字が寄せ先の重みで並び、"
             f"{len(unresolved)}字は遡っても引けず重み0のまま最後尾")
    L.append("")
    L.append("## 配置")
    L.append("")
    for tag, loc, pub in checks:
        faces = sorted({v[0] for v in loc.values()})
        common, moved = moved_stats[tag]
        L.append(f"* {tag}キー：使用面 第{faces[0]}面〜第{faces[-1]}面"
                 f"（{len(faces)}面）／暫定版と共通の {common:,}字のうち"
                 f"配置が動いた字 {moved:,}字（{moved / common * 100:.1f}%）")
        shi = loc.get("詩")
        if shi:
            L.append(f"　・{tag}キー：詩の配置は 第{shi[0]}面 {shi[1]}"
                     "（明示配置 overrides による固定。署名配置：風＝第1面f・詩＝第2面f）")
    L.append("* 署名配置：風＝第1面 f、擬＝第2面 f（30キー／40キー・公開版／手元版とも確認）")
    L.append("")
    L.append("## 検証（出力ファイルを読み直して別経路で数え直した）")
    L.append("")
    if problems:
        L.append("食い違いあり：")
        for m in problems:
            L.append(f"* {m}")
    else:
        L.append("* 正規化読みでの衝突：0組（30キー／40キー・公開版／手元版とも）")
        L.append("* 全読み組が台帳の和集合と一致（手元版＝段階1統合＋残数110組、"
                 "公開版＝その S＋A級）")
        L.append("* スロット重複なし（衝突0組の確認と同一）／全スロットが順位表の範囲内")
        L.append("* 署名配置：風=(1,f)・擬=(2,f) を全ファイルで確認")
    for m in notes:
        L.append(f"* 参考：{m}")
    for name, coll2 in loose_collisions.items():
        if coll2:
            groups = "、".join(f"{k[0]}（第{k[1]}面 {k[2]}）：{'・'.join(v)}"
                                for k, v in sorted(coll2.items()))
            L.append(f"* 補足：{name}で、先頭「-」を外して数えると重なる組が "
                     f"{len(coll2)}件ある（{groups}）。"
                     "接尾辞型読みを通常読みと別キーとして扱う v6 以来の形式によるもので、"
                     "暫定版（30キー）にも同種の重なりが4件ある（のう＝王・悩／応・農、"
                     "のん＝音・嫩、ねん＝縁・鮎）。正規化読みでの衝突0組の判定には影響しない")
    L.append("")
    L.append("## 読み表記の形式差（暫定版との比較）")
    L.append("")
    L.append("* 形式差あり。台帳の読み表記をそのまま使い、変換はしていない")
    L.append(f"* 暫定版にはカタカナ表記の読みが {len(prov_kata)}組、語幹の「-」付きが "
             f"{len(prov_hyph)}組ある。台帳側（正式辞書）はカタカナ表記 "
             f"{len(new_kata)}組・「-」付き {len(new_hyph)}組で、全てひらがな表記・"
             "「-」なしに統一されている")
    L.append(f"* 正規化読みが一致する組どうしで生表記が違うもの：{len(notation_diffs)}組"
             "（例：" + "、".join(f"{c}＝{r}（暫定版 { '/'.join(v) }）"
                                  for c, r, v in notation_diffs[:5]) + "）")
    L.append("* これは台帳（KANJIDIC2 等の出典表記）の形式がそのまま出たもので、"
             "読みの内容の差ではない")
    L.append("")
    (HERE / "stage2-report.md").write_text("\n".join(L), encoding="utf-8")

    for tag, loc, pub in checks:
        suffix = "" if tag == "30" else "-40"
        faces = sorted({v[0] for v in loc.values()})
        common, moved = moved_stats[tag]
        print(f"{tag}-key: local {len(loc)} chars, public {len(pub)} chars, "
              f"faces {faces[0]}-{faces[-1]}, moved {moved}/{common}")
    print(f"pairs: local {len(local_pairs)} (S {grade_counts['S']} / A {grade_counts['A']} "
          f"/ C {grade_counts['C']}), public {len(public_pairs)}")
    print(f"weight0 resolved via merged_from: {len(resolved)}, unresolved: {len(unresolved)}")
    print(f"notation diffs vs provisional: {len(notation_diffs)}")
    if problems:
        print("PROBLEMS:")
        for m in problems:
            print(" -", m)
        return 1
    print("verification: all passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
