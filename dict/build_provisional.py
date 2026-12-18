#!/usr/bin/env python3
"""暫定版辞書の生成（2026-12-13、本人の制作開始合図を受けて ◆擬風で実施）。

構成の正本は dict/research/provisional-edition-assessment.md と
dict/research/handover.md（2026-12-10 引き渡し目録）。確定済みの構成：

* 基本読み＝v5 基本読みと KANJIDIC2 の交差集合（14,578組。
  step3-probe-dropped.tsv の147件を除く）。形は v6 の格納形を維持する
* 追加読み＝再裏付け台帳（reattest-ledger.tsv）の一般枠 1,020件
  （うち辞書本体側 860件＋半濁化補遺側 160件）。名乗り枠12件は別枠ファイルへ。
  残数110件は含めない
* 補遺（extra-readings.tsv）は現行製品と同じ2ファイル構成を維持し、
  裏付け済みの半濁化＋戴＝だい＋泥＝に だけを残す（日＝に は外す）
* JMdict 分割収穫プール（jmdict-split-readings.tsv、1,423組）は A級として
  機械処理する：字が辞書の字集合にあり、既存と重ならず、面・キーの衝突を
  起こさない組だけを収録し、残りは pool-held.tsv に理由つきで残す
* 熟字訓は語レベルの別枠ファイル（jukujikun.tsv）に分ける
* 頻度層は現行（v5 由来の tier）を note 列にそのまま引き継ぐ

オプション（既定は全てオフ＝確定済み構成どおり）：
* --include-triage：手順3の振り分け（step3-triage.tsv）で A級・S級になった
  47件を基本読みへ復帰させ、名乗り枠30件を別枠へ足す。当初は assessment の
  件数見込み（基本14,578）に合わせて既定オフで制作したが、2026-12-13 の
  本人決定で「含める」構成が最終形になった。暫定版の再生成は
  `python3 build_provisional.py --include-triage` で行うこと
* --include-step5-pool：手順5の独立プール（step5-pool-ledger.tsv、1,571組、
  全件 A級）も収穫プールと同じ機械処理で加える

2026-12-18 の作り変え：署名配置を 風=(1,f)・詩=(2,f) とする本人の決定により、
スロットの読み込み元を dictionary-v6.tsv から dictionary-v6-utakaze.tsv
（build_v6_utakaze.py の生成物）へ差し替えた。読みの選別・裏付けの手順は不変。
再生成は従来どおり `python3 build_provisional.py --include-triage` で行う。

本家（風）のデータは裏付けの根拠に一切使っていない（入力に含めない）。
"""
import argparse
import csv
import re
import sys
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).parent
GIFU = HERE.parent.parent
DICT = GIFU / "dict"
RES = GIFU / "ime" / "GifuInputMethod" / "Resources"
RESEARCH = DICT / "research"

KANA_RE = re.compile(r"^[ぁ-ゖー]+$")


def kata_to_hira(s: str) -> str:
    return "".join(chr(ord(c) - 0x60) if 0x30A1 <= ord(c) <= 0x30F6 else c for c in s)


def norm(reading: str) -> str:
    """ペア同一性の正規化（手順3プローブと同一：カタカナ→ひらがな、末尾「-」除去）。"""
    r = kata_to_hira(reading)
    return r[:-1] if r.endswith("-") else r


def maker_norm(reading: str):
    """辞書メーカー（build_v6）の衝突判定用の正規化。かなのみ読みだけが対象。"""
    n = norm(reading)
    return n if n and KANA_RE.match(n) else None


def read_tsv(path):
    with open(path, encoding="utf-8") as f:
        return list(csv.DictReader(f, delimiter="\t"))


def load_dictionary(path):
    rows = read_tsv(path)
    d = {}
    for row in rows:
        d[row["char"]] = row
    return rows, d


def pair_set(d):
    return {(c, norm(r)) for c, row in d.items() for r in row["readings"].split(",") if r}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--include-triage", action="store_true")
    ap.add_argument("--include-step5-pool", action="store_true")
    args = ap.parse_args()

    problems = []

    def check(cond, msg):
        if not cond:
            problems.append(msg)

    # ---------- 入力 ----------
    v5_rows, v5 = load_dictionary(DICT / "dictionary-v5.tsv")
    v6_rows, v6 = load_dictionary(DICT / "dictionary-v6.tsv")
    check(len(v6) == 5256 and set(v5) == set(v6), "v5/v6 の字集合が 5,256字で一致しない")
    p5, p6 = pair_set(v5), pair_set(v6)
    check(len(p5) == 14725, f"v5 基本読みペア数が見込みと違う: {len(p5)}")
    check(len(p6) == 15699, f"v6 ペア数が見込みと違う: {len(p6)}")
    v6_extras = p6 - p5
    check(len(v6_extras) == 974, f"v6 追加読みが 974件でない: {len(v6_extras)}")

    dropped = {(r["char"], r["reading"]) for r in read_tsv(RESEARCH / "step3-probe-dropped.tsv")}
    check(len(dropped) == 147 and dropped <= p5, "落ちる147件が v5 基本読みに含まれない")
    basic_kept = p5 - dropped
    check(len(basic_kept) == 14578, f"交差集合が 14,578組でない: {len(basic_kept)}")

    ledger = {}
    for r in read_tsv(RESEARCH / "reattest-ledger.tsv"):
        ledger[(r["char"], r["reading"])] = r
    check(len(ledger) == 1142, f"台帳が 1,142件でない: {len(ledger)}")
    attested = {p for p, r in ledger.items() if r["status"] == "attested"}
    residual = {p for p, r in ledger.items() if r["status"] == "RESIDUAL"}
    nanori = {p for p, r in ledger.items()
              if r["status"] == "attested" and r["names_type"] in ("given", "fem")}
    general = attested - nanori
    check(len(attested) == 1032 and len(residual) == 110, "台帳の裏付け済み／残数が見込みと違う")
    check(len(nanori) == 12 and len(general) == 1020, "台帳の一般枠／名乗り枠が見込みと違う")
    residual_file = {(r["char"], r["reading"]) for r in read_tsv(RESEARCH / "reattest-residual.tsv")}
    check(residual_file == residual, "reattest-residual.tsv と台帳の RESIDUAL 行が一致しない")

    extra_rows = read_tsv(RES / "extra-readings.tsv")
    check(len(extra_rows) == 171, f"補遺が 171件でない: {len(extra_rows)}")
    handaku_rows = [r for r in extra_rows if r["rule"] == "handaku"]
    handaku_pairs = {(r["char"], norm(r["reading"])) for r in handaku_rows}
    check(len(handaku_pairs) == 168, "半濁化が 168件でない")
    check(set(ledger) == v6_extras | handaku_pairs, "台帳の対象が v6追加読み＋半濁化と一致しない")

    # ---------- 辞書本体の読みの決定 ----------
    # スロットは詩風の署名配置（風=(1,f)・詩=(2,f)）で作り直した割当から取る
    # （2026-12-18 の作り変え。読みの母体と選別手順は v6 のまま）
    _, slot_src = load_dictionary(DICT / "dictionary-v6-utakaze.tsv")
    check(set(slot_src) == set(v6), "新割当（dictionary-v6-utakaze.tsv）の字集合が v6 と一致しない")
    slot_of = {c: (int(row["face"]), row["key"]) for c, row in slot_src.items()}

    dict_readings = {}   # char -> [格納形の読み（出力用）]
    dict_pairs = set()   # (char, norm読み)
    for row in v6_rows:
        c = row["char"]
        base_raw = v5[c]["readings"].split(",") if v5[c]["readings"] else []
        v6_raw = row["readings"].split(",") if row["readings"] else []
        check(v6_raw[:len(base_raw)] == base_raw, f"{c}: v6 の読み欄が v5 の接頭辞になっていない")
        extras_raw = v6_raw[len(base_raw):]
        kept = []
        for r in base_raw:
            if r and (c, norm(r)) not in dropped:
                kept.append(r)
        for r in extras_raw:
            if (c, norm(r)) in general:
                kept.append(r)
        dict_readings[c] = kept
        for r in kept:
            if r:
                dict_pairs.add((c, norm(r)))
    check(len(dict_pairs & basic_kept) == 14578, "基本読みの収録数が 14,578組でない")
    check(len(dict_pairs - basic_kept) == len(general & v6_extras) == 860,
          "辞書本体側の追加読み（一般枠）が 860件でない")

    # ---------- 補遺（extra-readings.tsv）の決定 ----------
    # 半濁化は台帳の一般枠で裏付け済みの分だけ残す（自スロット配置）。
    # 戴＝だい（manual）は JMdict 分割で裏付け済みのため残す（自スロット配置の新規ペア）。
    # 泥＝に（move）は本体の基本読み（KANJIDIC2 交差に残る S級）で、補遺の move 行は
    # そのペアの配置を第1面 f へ付け替えるもの。新規ペアではない。
    # 日＝に（manual）は裏付けが取れていないため外す（move は現行配置のまま残す）。
    extra_out = []       # 出力する補遺行（現行ファイルの行をそのまま使う）
    extra_added = set()  # 補遺が新規に追加するペア（半濁化＋戴）
    move_override = {}   # 本体ペアの配置付け替え (char, norm読み) -> スロット
    for r in handaku_rows:
        p = (r["char"], norm(r["reading"]))
        if p in general:
            extra_out.append(r)
            extra_added.add(p)
    check(len(extra_added) == len(general & handaku_pairs) == 160,
          "半濁化の収録（一般枠）が 160件でない")
    check(not (extra_added & dict_pairs), "半濁化の収録分が本体と重複している（実行時に足されない行になる）")
    special = {r["char"]: r for r in extra_rows if r["rule"] in ("move", "manual")}
    for ch in ("泥", "戴"):
        r = special[ch]
        p = (ch, norm(r["reading"]))
        extra_out.append(r)
        if r["rule"] == "move":
            check(p in dict_pairs, f"{ch} の move 対象ペアが本体に無い")
            move_override[p] = (int(r["face"]), r["key"])
        else:
            extra_added.add(p)
    check(("日", "に") not in extra_added and ("日", "に") not in dict_pairs, "日＝に が成果物に残っている")

    # 実効配置（ペア -> スロット）とスロット占有。衝突判定は全てこの実効配置で見る
    placements = {p: slot_of[p[0]] for p in dict_pairs}
    placements.update(move_override)
    for p in extra_added:
        placements[p] = slot_of[p[0]]
    occupancy = {}
    for (c, rd), slot in placements.items():
        n = maker_norm(rd)
        if n:
            occupancy.setdefault((n, slot), set()).add(c)

    # ---------- 手順3 振り分け（オプション） ----------
    triage_restored = []
    triage_nanori = []
    if args.include_triage:
        for r in read_tsv(RESEARCH / "step3-triage.tsv"):
            p = (r["char"], r["reading"])
            if r["verdict"] in ("A", "S"):
                if p not in dict_pairs:
                    dict_readings[r["char"]].append(r["reading"])
                    dict_pairs.add(p)
                    placements[p] = slot_of[r["char"]]
                    n = maker_norm(r["reading"])
                    if n:
                        occupancy.setdefault((n, slot_of[r["char"]]), set()).add(r["char"])
                    triage_restored.append(p)
            elif r["verdict"] == "nanori":
                triage_nanori.append(p)

    # ---------- 収穫プールの機械処理 ----------
    pool_rows = read_tsv(DICT / "jmdict-split-readings.tsv")
    pool_pairs = [(r["char"], norm(r["reading"])) for r in pool_rows]
    check(len(pool_pairs) == 1423 and len(set(pool_pairs)) == 1423, "収穫プールが 1,423組でない")
    check(not (set(pool_pairs) & dropped), "収穫プールに落ちた基本読みが混ざっている")
    check(not (set(pool_pairs) & residual), "収穫プールに残数110件が混ざっている")
    check(not (set(pool_pairs) & nanori), "収穫プールに名乗り枠が混ざっている")

    pool_added, pool_held = [], []

    def process_pool(pairs, origin):
        for c, rd in pairs:
            p = (c, rd)
            if p in dict_pairs:
                pool_added.append((c, rd, origin, "already-dict"))
                continue
            if p in extra_added:
                pool_added.append((c, rd, origin, "already-extra"))
                continue
            if c not in slot_of:
                pool_held.append((c, rd, origin, "no-slot", ""))
                continue
            n = maker_norm(rd)
            rivals = occupancy.get((n, slot_of[c]), set()) if n else set()
            if rivals:
                pool_held.append((c, rd, origin, "collision", "・".join(sorted(rivals))))
                continue
            dict_readings[c].append(rd)
            dict_pairs.add(p)
            placements[p] = slot_of[c]
            if n:
                occupancy.setdefault((n, slot_of[c]), set()).add(c)
            pool_added.append((c, rd, origin, "added"))

    process_pool(pool_pairs, "jmdict-split")
    step5_pairs = []
    if args.include_step5_pool:
        step5_pairs = [(r["char"], norm(r["reading"]))
                       for r in read_tsv(RESEARCH / "step5-pool-ledger.tsv")]
        check(len(step5_pairs) == 1571, "手順5プールが 1,571組でない")
        process_pool(step5_pairs, "step5-pool")

    pool_added_new = [a for a in pool_added if a[3] == "added" and a[2] == "jmdict-split"]
    pool_already = [a for a in pool_added if a[3].startswith("already") and a[2] == "jmdict-split"]
    pool_already_extra = [a for a in pool_already if a[3] == "already-extra"]
    pool_held_collision = [h for h in pool_held if h[3] == "collision" and h[2] == "jmdict-split"]
    pool_held_noslot = [h for h in pool_held if h[3] == "no-slot" and h[2] == "jmdict-split"]

    # ---------- 検証 ----------
    added_pairs = {(a[0], a[1]) for a in pool_added if a[3] == "added"}
    all_pairs = dict_pairs | extra_added
    check(not (all_pairs & residual), "残数110件が成果物に混入している")
    check(not (all_pairs & nanori), "名乗り枠12件が本体・補遺に混入している")
    check(not (dict_pairs & extra_added), "辞書本体と補遺の新規分で同じ（字，読み）が重複している")
    check(not ((dict_pairs - added_pairs - set(triage_restored)) & dropped),
          "落ちた基本読みが辞書本体に残っている")
    check(("戴", "だい") in set(pool_pairs), "戴＝だい の裏付け（JMdict 分割プール）が確認できない")
    check(("泥", "に") in basic_kept, "泥＝に が基本読みの交差集合に無い")
    # 衝突ゼロ（メーカー規則：実効配置すべて。move の付け替えも反映）
    final_occ = defaultdict(set)
    for (c, rd), slot in placements.items():
        n = maker_norm(rd)
        if n:
            final_occ[(n, slot)].add(c)
    collisions = {k: v for k, v in final_occ.items() if len(v) > 1}
    check(not collisions, f"面・キーの衝突が残っている: {list(collisions)[:5]}")
    check(len(placements) == len(all_pairs), "実効配置のペア数が全体と一致しない")
    check(slot_of["風"] == (1, "f") and slot_of["詩"] == (2, "f"), "風・詩の署名配置が変わっている")
    # 出所の内訳が全体と一致すること（基本＋追加＋プール新規＋振り分け復帰）
    accounted = basic_kept | (general & v6_extras) | added_pairs | set(triage_restored)
    check(dict_pairs == accounted, "辞書本体の読みの出所内訳が全体と一致しない")

    if problems:
        print("検証で問題が見つかりました:")
        for m in problems:
            print(" -", m)
        return 1

    # ---------- 出力 ----------
    with open(HERE / "dictionary.tsv", "w", encoding="utf-8") as f:
        f.write("char\tface\tkey\treadings\tnote\n")
        for row in v6_rows:
            c = row["char"]
            note = row["note"].split(";")[0]  # tier（頻度層）は引き継ぎ、;extra の出所印は落とす
            face, key = slot_of[c]
            f.write(f"{c}\t{face}\t{key}\t{','.join(dict_readings[c])}\t{note}\n")

    with open(HERE / "extra-readings.tsv", "w", encoding="utf-8") as f:
        f.write("char\treading\trule\tface\tkey\n")
        for r in extra_out:
            f.write(f"{r['char']}\t{r['reading']}\t{r['rule']}\t{r['face']}\t{r['key']}\n")

    nanori_all = sorted(nanori) + sorted(triage_nanori)
    with open(HERE / "nanori.tsv", "w", encoding="utf-8") as f:
        f.write("char\treading\tsource\tsource_word\tsource_reading\tnames_type\n")
        for p in nanori_all:
            r = ledger.get(p)
            if r is not None:
                f.write(f"{p[0]}\t{p[1]}\tJMnedict\t{r['names_word']}\t{r['names_reading']}\t{r['names_type']}\n")
            else:
                f.write(f"{p[0]}\t{p[1]}\tstep3-triage\t\t\t\n")

    jukuji_rows = []
    seen = set()
    for path, source in ((RESEARCH / "jukujikun-inventory.tsv", "JMdict"),
                         (RESEARCH / "jukujikun-fuhyo-added.tsv", "常用漢字表付表")):
        for r in read_tsv(path):
            key = (r["word"], r["reading"], r["class"], source)
            if key not in seen:
                seen.add(key)
                jukuji_rows.append((r["word"], r["reading"], r["class"], source))
    with open(HERE / "jukujikun.tsv", "w", encoding="utf-8") as f:
        f.write("word\treading\tclass\tsource\n")
        for w, rd, cl, src in jukuji_rows:
            f.write(f"{w}\t{rd}\t{cl}\t{src}\n")
    jukuji_words = {w for w, _, _, _ in jukuji_rows}

    with open(HERE / "pool-held.tsv", "w", encoding="utf-8") as f:
        f.write("char\treading\torigin\treason\tdetail\n")
        for c, rd, origin, reason, detail in pool_held:
            f.write(f"{c}\t{rd}\t{origin}\t{reason}\t{detail}\n")

    # ---------- レポート ----------
    n_dict = len(dict_pairs)
    n_extra = len(extra_added)
    step5_note = ""
    if args.include_step5_pool:
        s5_added = len([a for a in pool_added if a[3] == "added" and a[2] == "step5-pool"])
        s5_held = len([h for h in pool_held if h[2] == "step5-pool"])
        step5_note = f"\n* 手順5プール（オプション有効）：新規収録 {s5_added}組、保留 {s5_held}組"
    triage_note = ""
    nanori_desc = "台帳の12件。出典 JMnedict を明示"
    nanori_check = "名乗り枠 12件"
    nanori_sep = "名乗り枠12件は本体・補遺に混ぜず別枠ファイルへ分離"
    accounted = "基本＋追加＋プール新規"
    triage_choice = "既定では含めなかった。handover.md は A級43件・S級4件の基本読みへの復帰と名乗り枠30件の別枠化を示すが、assessment と制作指示の基本読み件数（14,578組）に合わせた。生成器の --include-triage で切り替えられる"
    remaining_open = "手順3振り分け47件＋名乗り30件と、手順5プール1,571組の採否（上の「選択」参照。どちらも生成器のオプションで即時に切り替え可能）"
    if args.include_triage:
        triage_note = f"\n* 手順3振り分け（2026-12-13 本人決定で含める構成）：A級・S級 {len(triage_restored)}件を基本読みへ復帰、名乗り枠 {len(triage_nanori)}件を別枠へ追加"
        nanori_desc = "台帳の12件＋手順3振り分けの30件。台帳分は出典 JMnedict を明示し、振り分け分は source 列に step3-triage と記録"
        nanori_check = "名乗り枠 42件（台帳12件＋振り分け30件）"
        nanori_sep = "名乗り枠42件（台帳12件＋振り分け30件）は本体・補遺に混ぜず別枠ファイルへ分離"
        accounted = "基本＋追加＋プール新規＋振り分け復帰"
        triage_choice = "含めた（2026-12-13 本人決定。当初は assessment の基本読み件数に合わせて既定オフで制作し、同日に含める構成で作り直した）。handover.md の処分どおり A級43件・S級4件を基本読みへ復帰させ、名乗り枠30件を別枠へ足した。C級2件（炬＝かがり・亻＝にんべん）は手元版行きのため公開版には入れず、落とす7件は公開版・別枠のどちらにも入れていない。再生成は build_provisional.py --include-triage で行う"
        remaining_open = "手順5プール1,571組の採否（上の「選択」参照。生成器のオプションで即時に切り替え可能）"
    report = f"""# 暫定版辞書 制作レポート（2026-12-13）

* 生成器：build_provisional.py（このフォルダ。再実行で同じ成果物が得られる）
* 構成の正本：dict/research/provisional-edition-assessment.md、dict/research/handover.md
* 本家（風）のデータは裏付けの根拠に使っていない

## 成果物と件数

* dictionary.tsv：5,256字（字集合は v6 のまま、面・キーは dictionary-v6-utakaze.tsv の割当）、読み {n_dict:,}組
  * 基本読み（v5 基本読みと KANJIDIC2 の交差集合）：14,578組（v5 の 14,725組から step3-probe-dropped.tsv の147件を除外）
  * 追加読み（再裏付け台帳の一般枠のうち辞書本体側）：860件
  * JMdict 分割収穫プールからの新規収録：{len(pool_added_new)}組{triage_note}
* extra-readings.tsv：{len(extra_out)}行（裏付け済みの半濁化 160件＋戴＝だい＋泥＝に の move 行）。うち新規ペアは {n_extra}件（泥＝に は本体の基本読みで、move 行はその配置を第1面 f へ付け替えるもの）
* 本体＋補遺の合計：{n_dict + n_extra:,}組（重複なし）
* nanori.tsv（別枠）：名乗り枠 {len(nanori_all)}件（{nanori_desc}）
* jukujikun.tsv（別枠）：熟字訓 {len(jukuji_rows)}組・{len(jukuji_words)}語（JMdict の gikun フラグ分＋常用漢字表付表の補充分。単字読みには混ぜていない）
* pool-held.tsv（保留の記録）：収穫プールで今回収録しなかった {len(pool_held)}組

## 収穫プール（1,423組）の機械処理の内訳

* 既に収録済みだった組：{len(pool_already)}組（本体の基本読み {len(pool_already) - len(pool_already_extra)}組＝白＝しら・立＝たて・酒＝さか、補遺で収録済み {len(pool_already_extra)}組＝戴＝だい）
* 新規収録：{len(pool_added_new)}組
* 保留・衝突：{len(pool_held_collision)}組（同じ面・キーに同じ正規化読みの字が既にある。配置を組み直さない限りメーカーの「衝突0組」の要件と両立しない）
* 保留・字集合外：{len(pool_held_noslot)}組（字が辞書の5,256字に無く、面・キーの割当が無い。割当の設計が要る）{step5_note}

## 検証結果（全て合格）

* 件数の突き合わせ：v5 基本読み 14,725組／交差集合 14,578組／台帳 一般枠 1,020件（本体860＋半濁化160）／{nanori_check}／残数 110件——研究側の見込みと全て一致
* 残数110件の混入なし（辞書本体・補遺の全組を機械照合）
* {nanori_sep}
* （字，正規化読み）の重複なし（辞書本体と補遺の間でも重複なし）
* 面・キーの衝突 0組（辞書メーカー build_v6 と同じ正規化・同じ規則で、補遺の実効配置を含む全読みで検証）
* 署名配置は 風＝第1面 f、詩＝第2面 f（詩風の署名配置。2026-12-18 に 擬＝第2面 f から作り変え、スロットは dictionary-v6-utakaze.tsv から取得）。読みの出所内訳（{accounted}）が全体と一致

## 制作時に採った選択（判断が要った分岐）

* 頻度層：現行の頻度層（v5 由来の tier）を note 列にそのまま引き継いだ（assessment が制作側の選択とした件。頻度なしで出す案は採らなかった。引き継いだため、公開時は scriptin/kanji-frequency（CC BY 4.0）の帰属表示が NOTICE に要る）
* note 列の「;extra」印：落とした。v6 の生成由来を示す印で、暫定版の構成（残数の除外やプール収録）とは対応しないため。tier 部分は保持した（IME 本体は note 列を機能的に使っていないことを Dictionary.swift で確認済み）
* 補遺の2ファイル構成：現行製品と同じく extra-readings.tsv を分けた。泥＝に の move（第1面 f への明示移動）は、日＝に を外した後も現行の配置のまま残した
* 手順3の振り分け（交差で落ちた素の読み86件の救済）：{triage_choice}
* 手順5の独立プール（1,571組）：既定では含めなかった。制作指示で指定された収穫プールは11月分（1,423組）のため。生成器の --include-step5-pool で切り替えられる

## 残課題（制作の範囲外・引き継ぎ事項）

* EDRDG ライセンス第4節（定期更新手続き）の扱いは 2026-12-13 に本人の判断で確定した（同じフォルダの edrdg-section4-settlement.md）。残るのは公開時の実装（生成スクリプトの公開＝この生成器が暫定版の指定スクリプト、再生成手順 REGENERATE.md の作成、NOTICE への明記）で、公開組み立て側の作業。NOTICE の清書は NOTICE-draft.md が下書き
* 保留にした収穫プール {len(pool_held)}組の扱いは正式版での検討事項（衝突分は配置の組み直し、字集合外は割当設計と一体）
* {remaining_open}
"""
    (HERE / "build-report.md").write_text(report, encoding="utf-8")

    print(f"dictionary.tsv: {n_dict} pairs / extra-readings.tsv: {n_extra} / total {n_dict + n_extra}")
    print(f"pool: added {len(pool_added_new)}, already {len(pool_already)}, "
          f"held collision {len(pool_held_collision)}, held no-slot {len(pool_held_noslot)}")
    print("verification: all passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
