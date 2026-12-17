#!/usr/bin/env python3
# 擬風のダミーアイコン main.tiff を生成する（外部ライブラリなし）。
# 形式は azooKey の main.tiff に倣った RGBA TIFF（16x16 と 32x32 の2フレーム、無圧縮）。
# 絵柄は仮のもの：角の丸い四角い輪＋中心の点。テンプレート画像として使われるため色は黒で固定し、
# 形はアルファ値だけで表す。
# 使い方: python3 mkicon.py 出力先パス [出力先パス2 ...]

import struct
import sys


def alpha_at(x, y, s):
    cx = (x + 0.5) / s * 2 - 1
    cy = (y + 0.5) / s * 2 - 1
    n = (abs(cx) ** 4 + abs(cy) ** 4) ** 0.25  # 角丸四角のノルム
    if 0.60 < n < 0.97:
        return 255
    if (cx * cx + cy * cy) ** 0.5 < 0.24:
        return 255
    return 0


def frame_rgba(s):
    out = bytearray()
    for y in range(s):
        for x in range(s):
            out += bytes((0, 0, 0, alpha_at(x, y, s)))
    return bytes(out)


def build_tiff(frames):
    # frames: [(width, height, rgba_bytes), ...]
    buf = bytearray()
    buf += b"II" + struct.pack("<H", 42) + struct.pack("<I", 8)
    for i, (w, h, rgba) in enumerate(frames):
        ifd_pos = len(buf)
        entries = []
        extra = bytearray()

        def add(tag, typ, count, value_bytes):
            entries.append((tag, typ, count, value_bytes))

        def val(typ, vals):
            fmt = {3: "H", 4: "I"}[typ]
            return struct.pack("<" + fmt * len(vals), *vals)

        n_entries = 11
        ifd_size = 2 + n_entries * 12 + 4
        bits_pos = ifd_pos + ifd_size
        pixels_pos = bits_pos + 8
        next_ifd = pixels_pos + len(rgba) if i + 1 < len(frames) else 0

        add(256, 4, 1, val(4, [w]))                 # ImageWidth
        add(257, 4, 1, val(4, [h]))                 # ImageLength
        add(258, 3, 4, struct.pack("<I", bits_pos))  # BitsPerSample -> [8,8,8,8]
        add(259, 3, 1, val(3, [1]))                 # Compression = none
        add(262, 3, 1, val(3, [2]))                 # Photometric = RGB
        add(273, 4, 1, val(4, [pixels_pos]))        # StripOffsets
        add(277, 3, 1, val(3, [4]))                 # SamplesPerPixel
        add(278, 4, 1, val(4, [h]))                 # RowsPerStrip
        add(279, 4, 1, val(4, [len(rgba)]))         # StripByteCounts
        add(284, 3, 1, val(3, [1]))                 # PlanarConfig = chunky
        add(338, 3, 1, val(3, [1]))                 # ExtraSamples = associated alpha

        entries.sort(key=lambda e: e[0])
        buf += struct.pack("<H", len(entries))
        for tag, typ, count, vb in entries:
            if len(vb) <= 4:
                vb = vb + b"\x00" * (4 - len(vb))
            buf += struct.pack("<HHI", tag, typ, count) + vb
        buf += struct.pack("<I", next_ifd)
        buf += struct.pack("<HHHH", 8, 8, 8, 8)     # BitsPerSample の実体
        buf += rgba
    return bytes(buf)


def main():
    frames = [(16, 16, frame_rgba(16)), (32, 32, frame_rgba(32))]
    data = build_tiff(frames)
    for path in sys.argv[1:]:
        with open(path, "wb") as f:
            f.write(data)
        print("wrote", path, len(data), "bytes")


if __name__ == "__main__":
    main()
