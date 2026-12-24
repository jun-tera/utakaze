#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""詩風 JsonLayoutEngine (KanaLayout.parse) の検証規則の写し。
生成した JSON がエンジンに読み込める形かを変換側で先に確かめる。"""
import json
import sys
from pathlib import Path


def validate(path):
    root = json.loads(Path(path).read_text(encoding='utf-8'))
    errs = []
    if root.get('format') != 'utakaze.kana-layout':
        errs.append('format が utakaze.kana-layout でない')
    if root.get('version') != 1:
        errs.append('version が 1 でない')
    if not root.get('id'):
        errs.append('id が空')
    keys = root.get('keyboard', {}).get('keys', [])
    seen, codes = set(), set()
    for k in keys:
        if k['id'] in seen:
            errs.append(f"位置 ID の重複: {k['id']}")
        seen.add(k['id'])
        kc = k.get('keyCode')
        if kc is not None:
            if kc in codes:
                errs.append(f"keyCode の重複: {kc}")
            codes.add(kc)
    engine = root.get('engine', {})
    if engine.get('type') not in ('prefix-face', 'romaji-table'):
        errs.append(f"engine.type が駆動対象外: {engine.get('type')}")
    face_ids = set()
    for f in root.get('faces', []):
        if f['id'] in face_ids:
            errs.append(f"面 ID の重複: {f['id']}")
        face_ids.add(f['id'])
    if engine.get('type') == 'prefix-face' and not face_ids:
        errs.append('面が1つも無い')
    for fid, per in root.get('assign', {}).items():
        if fid not in face_ids:
            errs.append(f'assign の面が faces に無い: {fid}')
        for pid, v in per.items():
            if pid not in seen:
                errs.append(f'assign の位置が keyboard に無い: {fid}/{pid}')
            if isinstance(v, dict) and v.get('action') == 'shift':
                if v.get('to') not in face_ids:
                    errs.append(f"shift の開き先が無い: {fid}/{pid} -> {v.get('to')}")
    for k in engine.get('shiftKeys', []):
        if k not in seen:
            errs.append(f'shiftKeys の位置が無い: {k}')
    if engine.get('shiftFace') and engine['shiftFace'] not in face_ids:
        errs.append('shiftFace の面が無い')
    return errs


if __name__ == '__main__':
    bad = 0
    for p in sys.argv[1:]:
        errs = validate(p)
        if errs:
            bad += 1
            print(f'NG {p}')
            for e in errs:
                print(f'  - {e}')
        else:
            print(f'OK {p}')
    sys.exit(1 if bad else 0)
