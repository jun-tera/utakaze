#!/usr/bin/env python3
"""Stage 1（嵐 SMS.TXT）: 嵐／風(DOS系) の素テキスト辞書 → 汎用テキスト形式。

入力 : SMS.TXT（Shift_JIS / CRLF）。省略時は artifacts/arashi3a/SMS.TXT（試用サンプル）
出力 : out/sms-generic.tsv

使い方: sms_to_generic.py [入力SMS.TXT] [出力TSV]

SMS.TXT の形式（~/workspace/gifu/dict-converter-plan.md 参照）:
  * 「#YOMI:読み」の後に、40マス＝4行×10列のグリッドを面ごとに書く。
  * 面の区切りは「#」だけの行。次の読みは次の「#YOMI:」で始まる。
  * 読みは半角カタカナ。グリッドの空きマスは半角スペース2つ分。
グリッドのセル→キーの対応（行は上から数字段／Q行／A行／Z行、列は左→右）は、
同梱サンプルの SMS.DIC（コード＝(面-1)×40＋キー位置、風 2.30 と同方式）と
SMS.TXT を突き合わせ、全74件一致で検証済み（2026-12-23）。

汎用形式の列: char / reading / face / key / source / note（kaze_to_generic.py と同じ流儀）
  * reading は正規化済み（半角→全角→ひらがな、末尾「-」除去）。
    かな文字列として成立しない読みは note=special-reading を付けてそのまま保持する。
  * source は arashi-sms。
"""
import re
import sys
import unicodedata
from pathlib import Path

# Windows の標準出力（cp1252 等）は日本語を出せず print で落ちるため、
# 標準出力・標準エラーを UTF-8 に切り替える（Python 3.7+）。
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

BASE = Path.home() / "workspace/gifu"
SRC = BASE / "artifacts/arashi3a/SMS.TXT"
OUT = Path(__file__).parent / "out/sms-generic.tsv"

KANA_RE = re.compile(r"^[ぁ-ゖー]+$")

# グリッドの行（上から数字段／Q行／A行／Z行）→ キー名（左→右）
ROW_KEYS = ["1234567890", "qwertyuiop", "asdfghjkl;", "zxcvbnm,./"]


def kata_to_hira(s: str) -> str:
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヶ" else c for c in s)


def normalize_reading(raw: str):
    """辞書メーカー要件の正規化。かな読みとして成立しなければ None。"""
    r = kata_to_hira(unicodedata.normalize("NFKC", raw.strip()))
    if r.endswith("-"):
        r = r[:-1]
    if not r or not KANA_RE.match(r):
        return None
    return r


def parse_cells(line: str, warn) -> list:
    """グリッド1行をセル列にする。空白セルは半角スペース2つ分。"""
    cells = []
    i = 0
    while i < len(line):
        if line[i] == " ":
            j = i
            while j < len(line) and line[j] == " ":
                j += 1
            run = j - i
            cells.extend([""] * (run // 2))
            if run % 2 == 1:
                cells.append("")
                warn(f"空白の並びが奇数 ({run}) です。空白セルとして数えました: {line!r}")
            i = j
        else:
            cells.append(line[i])
            i += 1
    return cells


def parse_sms(text: str, warn):
    """SMS.TXT 全体を {読み: [面 [行 [セル]]]} にする。"""
    readings: dict[str, list] = {}
    cur_reading = None
    cur_face: list = []
    faces: list = []

    def close_face():
        nonlocal cur_face
        faces.append(cur_face)
        cur_face = []

    def close_reading():
        nonlocal faces
        if cur_reading is None:
            return
        close_face()
        # 末尾の「#」で生じる空の最終面は落とす（途中の空面は面番号を保つため残す）
        if faces and not faces[-1]:
            faces.pop()
        readings[cur_reading] = faces
        faces = []

    for ln in text.split("\n"):
        ln = ln.rstrip("\r").replace("\x1a", "")
        if ln.startswith("#YOMI:"):
            close_reading()
            cur_reading = ln[len("#YOMI:"):]
            faces = []
            cur_face = []
        elif ln == "#":
            if cur_reading is not None:
                close_face()
        elif ln == "":
            continue
        else:
            if cur_reading is None:
                warn(f"読みの外にある行を読み飛ばしました: {ln!r}")
                continue
            cur_face.append(ln)
    close_reading()
    # 行テキスト → セル列へ変換し、形の異常を警告する
    parsed = {}
    for reading, fcs in readings.items():
        out_faces = []
        for fi, face_lines in enumerate(fcs, 1):
            if len(face_lines) != 4:
                warn(f"読み {reading!r} 面{fi}: 行数が {len(face_lines)} です（通常は4行）")
            rows = []
            for ri, line in enumerate(face_lines, 1):
                cells = parse_cells(line, warn)
                if len(cells) != 10:
                    warn(f"読み {reading!r} 面{fi} 行{ri}: セル数が {len(cells)} です（通常は10）")
                rows.append(cells)
            out_faces.append(rows)
        parsed[reading] = out_faces
    return parsed


def main() -> int:
    src = Path(sys.argv[1]) if len(sys.argv) > 1 else SRC
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else OUT
    warnings = []

    def warn(msg):
        warnings.append(msg)

    text = src.read_bytes().decode("cp932")
    parsed = parse_sms(text, warn)

    seen = set()
    out_rows = []
    n_special = 0
    for raw_reading, faces in parsed.items():
        reading = normalize_reading(raw_reading)
        notes = []
        if reading is None:
            reading = unicodedata.normalize("NFKC", raw_reading.strip())
            notes.append("special-reading")
            n_special += 1
        for fi, rows in enumerate(faces, 1):
            for ri, cells in enumerate(rows, 1):
                if ri > len(ROW_KEYS):
                    warn(f"読み {raw_reading!r} 面{fi} 行{ri}: キー対応が無い行です")
                    continue
                for ci, ch in enumerate(cells, 1):
                    if not ch:
                        continue
                    if ci > len(ROW_KEYS[ri - 1]):
                        continue
                    key = ROW_KEYS[ri - 1][ci - 1]
                    tup = (ch, reading, str(fi), key)
                    if tup in seen:
                        continue
                    seen.add(tup)
                    out_rows.append((ch, reading, str(fi), key,
                                     "arashi-sms", ";".join(notes)))
    out.parent.mkdir(parents=True, exist_ok=True)
    with out.open("w", encoding="utf-8") as f:
        f.write("char\treading\tface\tkey\tsource\tnote\n")
        for row in out_rows:
            f.write("\t".join(row) + "\n")
    for w in warnings:
        print(f"warning: {w}", file=sys.stderr)
    print(f"generic rows: {len(out_rows)} (special-reading rows: "
          f"{sum(1 for r in out_rows if 'special-reading' in r[5])}, "
          f"readings: {len(parsed)}) -> {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
