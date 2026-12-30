#!/usr/bin/env python3
"""段階3-1：属性表の拡張。

正式辞書の字集合（手元版 dictionary-local.tsv の 5,890字）について、
research/step7-attributes.tsv（5,256字）に無い字の部首・部品の行を補い、
formal/attributes.tsv を作る。既存の行はバイト単位でそのまま引き継ぐ。

方法は build_step7_glyphwiki.py と同一：
  * 部品＝GlyphWiki ダンプの type 99 参照を再帰展開した到達文字集合
    （自分自身を除く、IDC を除く、異体部品形を標準字へ寄せる、コード順）
  * 寄せ対応は step7-normalization.tsv（適用済み134組）を正とし、
    新規字の部品集合にだけ現れる異体については同じ規則
    （kaikki 採用表／NFKC／手書き表、優先順位は元の生成と同じ）で補う
  * 部首番号＝KANJIDIC2 の rad_value（rad_type="classical"）

検証として、既存字については試作 glyphwiki-components.tsv との
集合一致を全数で数え直す（生成機械が同一であることの確認）。

出力:
  attributes.tsv           正式版の属性表（字集合 5,890字、辞書の行順）
  attributes-missing.tsv   補えなかった字と理由（glyph無し／部首無し）

追補（2026-12-30 本人決定）:
  KanjiVG／cjk-decomp との突き合わせ（attributes-crosscheck-report.md）で
  「両ソースの直下分解に共通してあるが属性表に無い」とされた部品を、
  attributes-additions.tsv（付録A 460字＋付録B 238字＝698字、生の部品
  780件）を素材として属性表へ追加する。追加分は既存の部品と同じ寄せ
  （norm）を適用し、寄せた結果が既にある部品・字自身・IDC は足さない。

是正（2026-12-30、詩風1.0 第1段の移植時）:
  アプリに同梱してきた属性表は step7-attributes.tsv（浅い粒度）ではなく
  step7-attributes-deep.tsv（深い粒度。本人の方針決定 2026-12-12 で
  確定し、0.3 まで出荷）である。本生成器は当初、既存行を浅い側から
  引き継いでいたため、出荷済みの部品集合が大きく痩せる不具合があった
  （tests-filter で検出）。是正として、深い側に存在する字については
  深い側の部品集合を和集合で統合する（部首は両者で全件一致を確認済み。
  追加素材で足した部品も和集合のため失われない）。
"""

import importlib.util
import sys
import unicodedata
from pathlib import Path

FORMAL = Path(__file__).resolve().parent
RESEARCH = FORMAL.parent / "research"

spec = importlib.util.spec_from_file_location(
    "step7", RESEARCH / "build_step7_glyphwiki.py")
step7 = importlib.util.module_from_spec(spec)
spec.loader.exec_module(step7)

IDC = step7.IDC


def load_tsv_chars(path, col=0):
    chars = []
    with open(path, encoding="utf-8") as f:
        f.readline()
        for line in f:
            line = line.rstrip("\n")
            if line:
                chars.append(line.split("\t")[col])
    return chars


def main():
    # --- 既存の属性表と寄せ対応 ---
    old_rows = {}  # char -> (radical, components_str)
    with open(RESEARCH / "step7-attributes.tsv", encoding="utf-8") as f:
        f.readline()
        for line in f:
            line = line.rstrip("\n")
            if not line:
                continue
            c, rad, comps = (line.split("\t") + ["", ""])[:3]
            old_rows[c] = (rad, comps)

    base_norm = {}  # variant -> standard（適用済み・連鎖解決済み）
    with open(RESEARCH / "step7-normalization.tsv", encoding="utf-8") as f:
        f.readline()
        for line in f:
            line = line.rstrip("\n")
            if not line:
                continue
            v, s, _src = line.split("\t")
            base_norm[v] = s

    # --- 追加素材（両ソース共通の不足部品、レポート付録が正本） ---
    additions = {}  # char -> [raw component, ...]
    with open(FORMAL / "attributes-additions.tsv", encoding="utf-8") as f:
        f.readline()
        for line in f:
            line = line.rstrip("\n")
            if not line:
                continue
            c, comps, _origin = (line.split("\t") + ["", "", ""])[:3]
            additions[c] = comps.split(" ") if comps else []

    # --- 対象字集合（手元版の行順、重複は先行を残して一意化） ---
    # 注：dictionary-local.tsv は明示配置の3字（風・擬・詩）が同一内容で
    # 2行ずつ現れる（段階2生成器の出力どおり）。属性表は字ごとに1行にする
    seen = set()
    target = []
    for c in load_tsv_chars(FORMAL / "dictionary-local.tsv"):
        if c not in seen:
            seen.add(c)
            target.append(c)
    target_set = set(target)
    new_chars = [c for c in target if c not in old_rows]
    common = [c for c in target if c in old_rows]
    print(f"target: {len(target)}, common: {len(common)}, new: {len(new_chars)}",
          file=sys.stderr)

    # --- GlyphWiki 展開 ---
    glyphs = step7.parse_dump_refs()
    print(f"glyph names: {len(glyphs)}", file=sys.stderr)

    def base_name(c):
        return "u" + format(ord(c), "x")

    # 検証：既存字の生部品集合が試作 glyphwiki-components.tsv と一致するか
    proto = {}
    with open(RESEARCH / "glyphwiki-components.tsv", encoding="utf-8") as f:
        f.readline()
        for line in f:
            line = line.rstrip("\n")
            if not line:
                continue
            ch, _, comps = line.partition("\t")
            proto[ch] = set(comps.split(" ")) if comps else set()
    mismatch = 0
    for c in common:
        s = step7.expand(base_name(c), glyphs)
        s.discard(c)
        if s != proto.get(c, set()):
            mismatch += 1
    print(f"[verify] raw component sets vs prototype: "
          f"{len(common) - mismatch}/{len(common)} match", file=sys.stderr)
    assert mismatch == 0, "raw component reproduction mismatch"

    # 新規字の生部品集合
    raw_new = {}
    no_glyph = []
    for c in new_chars:
        if base_name(c) not in glyphs:
            no_glyph.append(c)
            raw_new[c] = set()
            continue
        s = step7.expand(base_name(c), glyphs)
        s.discard(c)
        raw_new[c] = s

    # --- 寄せ対応の拡張（新規字の部品集合にだけ現れる異体） ---
    # 追加素材にだけ現れる異体も同じ規則で寄せるため棚卸しに含める。
    # 既存の生成（raw_new 側）には影響しない（そちらに現れる異体は元々対象）
    inventory_new = set()
    for s in raw_new.values():
        inventory_new |= s
    for comps in additions.values():
        inventory_new.update(comps)
    raw_extra = {}  # variant -> (standard, source)
    for src, dst in step7.KAIKKI_MAP.items():
        if src in inventory_new and src not in base_norm:
            raw_extra[src] = (dst, "kaikki")
    for c in inventory_new:
        if c in base_norm:
            continue
        o = ord(c)
        if 0xF900 <= o <= 0xFAFF or 0x2E80 <= o <= 0x2FDF:
            n = unicodedata.normalize("NFKC", c)
            if len(n) == 1 and n != c:
                raw_extra[c] = (n, "NFKC")
    for src, dst in step7.HAND_MAP.items():
        if src in inventory_new and src not in base_norm:
            raw_extra[src] = (dst, "hand")

    combined = dict(base_norm)
    for k, (v, _s) in raw_extra.items():
        combined[k] = v
    extra_resolved = {}
    for src in raw_extra:
        dst = combined[src]
        seen = {src}
        while dst in combined and dst not in seen:
            seen.add(dst)
            dst = combined[dst]
        if dst in seen and dst != src:
            raise ValueError(f"normalization cycle at {src}")
        if dst != src:
            extra_resolved[src] = dst
    norm = dict(base_norm)
    norm.update(extra_resolved)
    print(f"[norm] base pairs: {len(base_norm)}, "
          f"extra pairs for new chars: {len(extra_resolved)}", file=sys.stderr)

    # --- 部首 ---
    radicals = step7.load_radicals()

    # --- 新規行の生成 ---
    missing = []  # (char, reason)
    new_rows = {}
    no_radical = []
    for c in new_chars:
        comps = set()
        for p in raw_new[c]:
            if p in IDC:
                continue
            comps.add(norm.get(p, p))
        comps.discard(c)
        rad = radicals.get(c, "")
        new_rows[c] = (rad, step7.fmt(comps))
        if c in no_glyph:
            missing.append((c, "GlyphWikiダンプに基礎グリフが無い（部品は空）"))
        if not rad:
            no_radical.append(c)
            missing.append((c, "KANJIDIC2に classical 部首が無い（部首は空）"))

    # --- 両ソース共通部品の追加（2026-12-30 本人決定） ---
    assert set(additions) <= target_set, "追加素材に対象外の字がある"
    merged_add = {}  # char -> 実際に追加された部品の集合
    final_rows = {}
    for c in target:
        rad, comps_str = old_rows.get(c) or new_rows[c]
        if c not in additions:
            final_rows[c] = (rad, comps_str)
            continue
        comps = set(comps_str.split(" ")) if comps_str else set()
        add = set()
        for p in additions[c]:
            if p in IDC:
                continue
            q = norm.get(p, p)
            if q != c and q not in comps:
                add.add(q)
        if add:
            merged_add[c] = add
            final_rows[c] = (rad, step7.fmt(comps | add))
        else:
            final_rows[c] = (rad, comps_str)
    n_added = sum(len(v) for v in merged_add.values())
    print(f"[additions] target chars: {len(additions)}, "
          f"chars changed: {len(merged_add)}, components added: {n_added}")

    # --- 深い粒度（出荷済み属性表）との和集合（2026-12-30 是正） ---
    deep_rows = {}
    with open(RESEARCH / "step7-attributes-deep.tsv", encoding="utf-8") as f:
        f.readline()
        for line in f:
            line = line.rstrip("\n")
            if not line:
                continue
            c, rad, comps = (line.split("\t") + ["", ""])[:3]
            deep_rows[c] = (rad, comps)
    n_deep_chars = 0
    n_deep_comps = 0
    for c in target:
        if c not in deep_rows:
            continue
        rad, comps_str = final_rows[c]
        deep_rad, deep_str = deep_rows[c]
        assert rad == deep_rad, f"部首が深い側と一致しない: {c}"
        comps = set(comps_str.split(" ")) if comps_str else set()
        deep = set(deep_str.split(" ")) if deep_str else set()
        deep.discard(c)
        extra = deep - comps
        if extra:
            n_deep_chars += 1
            n_deep_comps += len(extra)
            final_rows[c] = (rad, step7.fmt(comps | deep))
    print(f"[deep] chars merged: {n_deep_chars}, "
          f"components restored: {n_deep_comps}")

    # --- 出力 ---
    with open(FORMAL / "attributes.tsv", "w", encoding="utf-8") as f:
        f.write("char\tradical\tcomponents\n")
        for c in target:
            rad, comps = final_rows[c]
            f.write(f"{c}\t{rad}\t{comps}\n")
    with open(FORMAL / "attributes-missing.tsv", "w", encoding="utf-8") as f:
        f.write("char\treason\n")
        for c, reason in missing:
            f.write(f"{c}\t{reason}\n")

    n_comp = sum(1 for c in new_chars if new_rows[c][1])
    print(f"[new] rows: {len(new_chars)}, with components: {n_comp}, "
          f"with radical: {len(new_chars) - len(no_radical)}")
    print(f"[new] no glyph in dump: {len(no_glyph)}: {''.join(no_glyph)}")
    print(f"[new] no radical: {len(no_radical)}: {''.join(no_radical)}")
    print(f"[missing] total rows: {len(missing)}")


if __name__ == "__main__":
    main()
