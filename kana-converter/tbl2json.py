#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
tbl2json.py — 漢直WS／漢織媛.tbl → 詩風かな配列 JSON (utakaze.kana-layout v1) コンバータ

変換範囲（設計メモ LAYOUT-JSON-DESIGN.md 付録B の線引きどおり）:
「かな配列＋漢直の範囲」= 単打面＋前置シフト面＋キーごとに開く面＋確定出力。
#include／#store は展開し、落ちる機構（#set、同時打鍵のタイミング、#SandS、
#HoldShift、3項演算、@標識、#yomiConvert 等）は警告として報告する。

使い方:
python3 tbl2json.py input.tbl [-o output.json] [--report report.md]

座標系の根拠:
.tbl の論理キーコード（0〜48）は KanchokuWS の KEYBOARD.md の図が正本。
グリッド（| 区切り）のセル→キーコードの対応は TableFileParser.cs の
VBarSeparationHelper の実物どおり:
行 r は idx=r*10 から始まり、10セル目まではそのまま、
11セル目は行ごとに 41/44/46/48（-=41, @=44,:=46, ろ=48）。
カンマ区切り形式はキーコードの生の連番（0,1,2,...）。
"""

import argparse
import json
import re
import sys
from pathlib import Path

# ---------------------------------------------------------------- 座標表
# 論理キーコード -> (位置ID, row, col, hand, macOS keyCode, ansi, jis)
# row は JSON 物理層の段（0=数字段, 1=上段, 2=中段, 3=下段, 4=親指段）
KEYMAP = {
0: ("Digit1", 0, 0, "left", 18, "1", "1"),
1: ("Digit2", 0, 1, "left", 19, "2", "2"),
2: ("Digit3", 0, 2, "left", 20, "3", "3"),
3: ("Digit4", 0, 3, "left", 21, "4", "4"),
4: ("Digit5", 0, 4, "left", 23, "5", "5"),
5: ("Digit6", 0, 5, "right", 22, "6", "6"),
6: ("Digit7", 0, 6, "right", 26, "7", "7"),
7: ("Digit8", 0, 7, "right", 28, "8", "8"),
8: ("Digit9", 0, 8, "right", 25, "9", "9"),
9: ("Digit0", 0, 9, "right", 29, "0", "0"),
41: ("Minus", 0, 10, "right", 27, "-", "-"),
42: ("Equal", 0, 11, "right", 24, "=", "^"),
43: ("JisYen", 0, 12, "right", None, None, "￥"),
10: ("Q", 1, 0, "left", 12, "Q", "Q"),
11: ("W", 1, 1, "left", 13, "W", "W"),
12: ("E", 1, 2, "left", 14, "E", "E"),
13: ("R", 1, 3, "left", 15, "R", "R"),
14: ("T", 1, 4, "left", 17, "T", "T"),
15: ("Y", 1, 5, "right", 16, "Y", "Y"),
16: ("U", 1, 6, "right", 32, "U", "U"),
17: ("I", 1, 7, "right", 34, "I", "I"),
18: ("O", 1, 8, "right", 31, "O", "O"),
19: ("P", 1, 9, "right", 35, "P", "P"),
44: ("BracketLeft", 1, 10, "right", 33, "[", "@"),
45: ("BracketRight", 1, 11, "right", 30, "]", "["),
20: ("A", 2, 0, "left", 0, "A", "A"),
21: ("S", 2, 1, "left", 1, "S", "S"),
22: ("D", 2, 2, "left", 2, "D", "D"),
23: ("F", 2, 3, "left", 3, "F", "F"),
24: ("G", 2, 4, "left", 5, "G", "G"),
25: ("H", 2, 5, "right", 4, "H", "H"),
26: ("J", 2, 6, "right", 38, "J", "J"),
27: ("K", 2, 7, "right", 40, "K", "K"),
28: ("L", 2, 8, "right", 37, "L", "L"),
29: ("Semicolon", 2, 9, "right", 41, ";", ";"),
46: ("Quote", 2, 10, "right", 39, "'", ":"),
47: ("Backslash", 2, 11, "right", 42, "\\", "]"),
30: ("Z", 3, 0, "left", 6, "Z", "Z"),
31: ("X", 3, 1, "left", 7, "X", "X"),
32: ("C", 3, 2, "left", 8, "C", "C"),
33: ("V", 3, 3, "left", 9, "V", "V"),
34: ("B", 3, 4, "left", 11, "B", "B"),
35: ("N", 3, 5, "right", 45, "N", "N"),
36: ("M", 3, 6, "right", 46, "M", "M"),
37: ("Comma", 3, 7, "right", 43, ",", ","),
38: ("Period", 3, 8, "right", 47, ".", "."),
39: ("Slash", 3, 9, "right", 44, "/", "/"),
48: ("JisRo", 3, 10, "right", None, None, "ろ"),
40: ("Space", 4, 5, None, 49, " ", " "),
}
# 特殊キー名（名前で書けるもの）。space だけは位置 40 に対応づける
SPECIAL_KEYS = {"space": 40}
KANJI_RE = re.compile(r'[㐀-鿿-奔]')
SMALL_KANA = set('ぁぃぅぇぉゃゅょっゎァィゥェォャュョッヮ')
SYMBOLS = set('、。・ー「」『』（）［］〜…‥：；！？　')


class Converter:
    def __init__(self):
        self.warnings = []
        self.name = None
        self.aliases = {}
        self.stores = {}
        self.faces = {}
        self.face_meta = {}
        self.used_codes = set()
        self.face_counter = 0
        self.dropped = {
            'function_string': [],
            'at_function': [],
            'ternary': [],
            'combination': 0,
            'sands': 0,
            'set': [],
            'yomiConvert': 0,
            'bundle': [],
        }

    def warn(self, kind, detail):
        self.warnings.append((kind, detail))

    def pos_id(self, code):
        if code in KEYMAP:
            self.used_codes.add(code)
            return KEYMAP[code][0]
        return None

    def resolve_key(self, token):
        """矢印記法のキー指定 -> 論理キーコード (int) / ('special', 名前) / None"""
        token = token.strip()
        if token in self.aliases:
            return self.aliases[token]
        if re.fullmatch(r'\d+', token):
            return int(token)
        if re.fullmatch(r'X\d+', token):
            return ('special', token)
        if re.fullmatch(r'\$\w', token):
            ch = token[1].lower()
            for code, v in KEYMAP.items():
                if v[5] and v[5].lower() == ch:
                    return code
            return None
        low = token.lower()
        if low in SPECIAL_KEYS:
            return SPECIAL_KEYS[low]
        if low in ('zenkaku', 'tab', 'capslock', 'caps', 'eisu', 'alnum',
                   'muhenkan', 'nfer', 'henkan', 'xfer', 'kana', 'rshift',
                   'ins', 'enter'):
            return ('special', low)
        if re.fullmatch(r'[a-zA-Z]', token):
            for code, v in KEYMAP.items():
                if v[5] and v[5].lower() == low:
                    return code
        return None

    def cell_assign(self, raw):
        """セル文字列 -> assign 値 / None（割当なし）"""
        s = raw.strip()
        if not s:
            return None
        if s == '゛':
            return {"action": "dakuten"}
        if s == '゜':
            return {"action": "handakuten"}
        if s.startswith('@'):
            if re.fullmatch(r'@\w', s):
                return None  # プレースホルダは「空」として扱う
            self.dropped['at_function'].append(s)
            return None
        if '!{' in s or re.fullmatch(r'{[^{}]+}', s):
            self.dropped['function_string'].append(s)
            return None
        if re.search(r'\)\?\(', s):
            self.dropped['ternary'].append(s)
            return None
        if KANJI_RE.search(s):
            return {"out": s, "commit": True}
        return s

    # ------------------------------------------------------------ グリッド解析
    def parse_grid(self, text, face_id):
        """{ ... } の中身 -> {pos_id: assign}。入れ子ブロックはサブ面を作る"""
        result = {}
        tokens = self._grid_tokens(text)
        if any(t == '|' for t, _ in tokens):
            cells = self._grid_vbar(tokens)
        else:
            cells = self._grid_seq(tokens)
        for code, val in cells:
            pid = self.pos_id(code)
            if pid is None:
                self.warn('keycode', f'対応表にないキーコード {code} を読み捨てた')
                continue
            if isinstance(val, dict) and '__subgrid__' in val and \
                    re.search(r'[|,\n]', val['__subgrid__']):
                sub_id = self._new_face_id(face_id, pid)
                self.faces[sub_id] = self.parse_grid(val['__subgrid__'], sub_id)
                self.face_meta[sub_id] = {
                    'name': f'{face_id} の {pid} の面',
                    'access': {"type": "prefix", "key": pid},
                }
                result[pid] = {"action": "shift", "to": sub_id}
            else:
                if isinstance(val, dict) and '__subgrid__' in val:
                    # 区切りを含まない {…} は入れ子ではなく機能文字列
                    val = '{' + val['__subgrid__'] + '}'
                a = self.cell_assign(val) if isinstance(val, str) else val
                if a is not None:
                    result[pid] = a
        return result

    def _new_face_id(self, parent, pid):
        self.face_counter += 1
        return f'{parent}-{pid.lower()}{self.face_counter}'

    def _grid_tokens(self, text):
        tokens = []
        i, n = 0, len(text)
        while i < n:
            c = text[i]
            if c == '"':
                j = text.find('"', i + 1)
                if j < 0:
                    tokens.append(('str', text[i + 1:]))
                    break
                tokens.append(('str', text[i + 1:j]))
                i = j + 1
            elif c == '{':
                depth, j = 1, i + 1
                while j < n and depth:
                    if text[j] == '{':
                        depth += 1
                    elif text[j] == '}':
                        depth -= 1
                    j += 1
                tokens.append(('sub', text[i + 1:j - 1]))
                i = j
            elif c in '|,/':
                tokens.append((c, c))
                i += 1
            elif c == '\n':
                tokens.append(('nl', c))
                i += 1
            elif c.isspace() or c == '}':
                i += 1
            else:
                j = i
                while j < n and not text[j].isspace() and text[j] not in '|,/"{}':
                    j += 1
                if j == i:
                    i += 1
                    continue
                tokens.append(('str', text[i:j]))
                i = j
        return tokens

    @staticmethod
    def _overrun(idx):
        # idx が 10/20/30/40 の時だけ overrun 先に読み替える（parser の実挙動）
        return {10: 41, 20: 44, 30: 46, 40: 48}.get(idx, idx)

    def _grid_vbar(self, tokens):
        """| 区切り形式。TableFileParser の VBarSeparationHelper の再現。
        セルは現在の idx にそのまま置かれ、| のたびに idx = overrun(idx+1)、
        改行時は直前2トークンのどちらかが | なら idx = 次行*10 に戻る"""
        cells = []
        idx, row = 0, 0
        prev, prevprev = None, None
        for kind, val in tokens:
            if kind in ('str', 'sub'):
                v = val if kind == 'str' else {'__subgrid__': val}
                cells.append((idx, v))
            elif kind == '|':
                idx = self._overrun(idx + 1)
            elif kind == 'nl':
                if prev == '|' or prevprev == '|':
                    row += 1
                    idx = row * 10
            prevprev = prev
            prev = kind
        return cells

    def _grid_seq(self, tokens):
        """カンマ区切り形式。キーコードの生の連番（空セルは区切りで数える）"""
        cells = []
        idx = 0
        expect_cell = True
        for kind, val in tokens:
            if kind in (',', '/'):
                if expect_cell:
                    idx += 1
                expect_cell = True
            elif kind == 'str':
                cells.append((idx, val))
                idx += 1
                expect_cell = False
            elif kind == 'sub':
                cells.append((idx, {'__subgrid__': val}))
                idx += 1
                expect_cell = False
        return cells

    # ------------------------------------------------------------ 本体解析
    def convert(self, text, base_dir):
        text = self._expand_includes(text, base_dir, depth=0)
        lines = text.split('\n')
        i = 0
        current_face = 'normal'
        pending_prefix = None
        self.faces.setdefault('normal', {})
        self.face_meta['normal'] = {'name': '通常面',
                                    'access': {"type": "direct"}}
        while i < len(lines):
            line = lines[i]
            i += 1
            stripped = line.strip()
            if not stripped or stripped.startswith(';;'):
                continue
            m = re.match(r'#define\s+display-name\s+"([^"]*)"', stripped)
            if m:
                self.name = m.group(1)
                continue
            m = re.match(r'#define\s+(\S+)\s+(\S+)', stripped)
            if m:
                nm, val = m.groups()
                if nm not in ('table-name', 'key-layout'):
                    r = self.resolve_key(val)
                    self.aliases[nm] = r if r is not None else val
                continue
            m = re.match(r'#alias\s+(\S+)\s+(\S+)', stripped)
            if m:
                nm, val = m.groups()
                r = self.resolve_key(val)
                self.aliases[nm] = r if r is not None else ('special', val)
                continue
            m = re.match(r'#store\s+(\S+)', stripped)
            if m:
                body, i = self._collect_block(lines, i)
                self.stores[m.group(1)] = body
                continue
            m = re.match(r'#load\s+(\S+)', stripped)
            if m:
                body = self.stores.get(m.group(1), '')
                if pending_prefix is not None:
                    self._apply_prefix_block(pending_prefix, body)
                    pending_prefix = None
                else:
                    self._apply_block(body, current_face)
                continue
            if stripped.startswith('#set'):
                self.dropped['set'].append(stripped)
                continue
            if stripped.startswith('#yomiConvert'):
                self.dropped['yomiConvert'] += 1
                continue
            if stripped.startswith('#combination'):
                self.dropped['combination'] += 1
                while i < len(lines) and '#end combination' not in lines[i]:
                    i += 1
                i += 1
                continue
            if stripped.startswith('#SandS'):
                self.dropped['sands'] += 1
                while i < len(lines) and '#end SandS' not in lines[i]:
                    i += 1
                i += 1
                continue
            m = re.match(r'#(noShift|shift)([A-F])?\b', stripped)
            if m:
                kind, letter = m.groups()
                if kind == 'noShift':
                    current_face = 'normal'
                elif letter:
                    current_face = f'shift{letter}'
                    self.face_meta.setdefault(current_face, {
                        'name': f'拡張シフト面{letter}',
                        'access': {"type": "custom",
                                   "note": f'.tbl の #shift{letter}（拡張修飾キー面）'},
                    })
                else:
                    current_face = 'shift'
                    self.face_meta.setdefault('shift', {
                        'name': 'シフト面',
                        'access': {"type": "physical-shift"},
                    })
                self.faces.setdefault(current_face, {})
                continue
            if stripped.startswith('#'):
                self.warn('directive',
                          f'未対応ディレクティブを読み捨てた: {stripped[:60]}')
                continue
            if stripped.startswith('{'):
                body, i = self._collect_grid(lines, i - 1)
                if pending_prefix is not None:
                    self._apply_prefix_block(pending_prefix, body)
                    pending_prefix = None
                else:
                    self._apply_block(body, current_face)
                continue
            if stripped.startswith('-'):
                pending_prefix = self._arrow_line(stripped, pending_prefix)
                continue
            self.warn('line', f'解釈できない行を読み捨てた: {stripped[:60]}')
        return self._build_json()

    def _collect_block(self, lines, i):
        body = []
        while i < len(lines) and '#end store' not in lines[i]:
            body.append(lines[i])
            i += 1
        return '\n'.join(body), i + 1

    def _collect_grid(self, lines, i):
        """{ から対応する } までを、波括弧を含めたまま返す"""
        buf = []
        depth = 0
        while i < len(lines):
            buf.append(lines[i])
            depth += lines[i].count('{') - lines[i].count('}')
            i += 1
            if depth <= 0:
                break
        return '\n'.join(buf), i

    @staticmethod
    def _extract_first_block(body):
        """最初の { から対応する } までの内側を返す（無ければ None）"""
        start = body.find('{')
        if start < 0:
            return None
        depth = 0
        for j in range(start, len(body)):
            if body[j] == '{':
                depth += 1
            elif body[j] == '}':
                depth -= 1
                if depth == 0:
                    return body[start + 1:j]
        return body[start + 1:]

    def _apply_block(self, body, face_id):
        inner = self._extract_first_block(body)
        if inner is not None:
            grid = self.parse_grid(inner, face_id)
            self.faces.setdefault(face_id, {}).update(grid)
        else:
            for line in body.split('\n'):
                if line.strip().startswith('-'):
                    self._arrow_line(line.strip(), None)

    def _apply_prefix_block(self, key, body):
        pid = self.pos_id(key) if isinstance(key, int) else None
        if pid is None:
            self.warn('prefix', f'前置キー {key} に対応する位置がなく面を読み捨てた')
            return
        inner = self._extract_first_block(body)
        if inner is None:
            return
        grid = self.parse_grid(inner, f'face-{pid.lower()}')
        self._register_prefix_face(pid, grid)

    def _register_prefix_face(self, pid, grid):
        """前置面の登録。同一内容の面は共有する（月配列の D/K の形）"""
        for fid, existing in self.faces.items():
            if fid != 'normal' and existing == grid and \
                    self.face_meta.get(fid, {}).get('shared_group'):
                self.face_meta[fid].setdefault('keys', []).append(pid)
                return fid
        fid = f'face-{pid.lower()}'
        if fid in self.faces:
            self.faces[fid].update(grid)
            return fid
        self.faces[fid] = grid
        self.face_meta[fid] = {
            'name': f'{pid} の面',
            'access': {"type": "prefix", "key": pid},
            'shared_group': True,
            'keys': [pid],
        }
        return fid

    _ARROW_RE = re.compile(r'^-([^-<>"]+?)>((?:-[^-<>"]+?>)*)\s*(.*)$')

    @staticmethod
    def _strip_comment(line):
        """;; 以降はコメント（引用符の中を除く）"""
        in_q = False
        for j in range(len(line) - 1):
            if line[j] == '"':
                in_q = not in_q
            if not in_q and line[j:j + 2] == ';;':
                return line[:j].rstrip()
        return line

    def _arrow_line(self, line, pending_prefix):
        """矢印記法1行の処理。前置ブロック待ちならそのキーを返す"""
        line = self._strip_comment(line)
        m = self._ARROW_RE.match(line)
        if not m:
            if line.startswith('-*>'):
                self.dropped['bundle'].append(line[:60])
            else:
                self.warn('arrow', f'解釈できない矢印記法: {line[:60]}')
            return None
        first, rest, tail = m.groups()
        pm = re.fullmatch(r'P([1-7])', first.strip())
        if pm:
            plane = int(pm.group(1))
            letter = chr(ord('A') + plane - 2) if plane >= 2 else None
            face = 'shift' if plane == 1 else f'shift{letter}'
            if tail.startswith('{'):
                if plane == 1:
                    meta = {'name': 'シフト面',
                            'access': {"type": "physical-shift"}}
                else:
                    meta = {'name': f'拡張シフト面{letter}',
                            'access': {"type": "custom",
                                       "note": f'.tbl の -P{plane}>（拡張修飾キー面）'}}
                self.face_meta.setdefault(face, meta)
                self.faces.setdefault(face, {})
                inner = tail[1:tail.rfind('}')] if '}' in tail else ''
                self.faces[face].update(self.parse_grid(inner, face))
            return None
        key1 = self.resolve_key(first)
        seconds = re.findall(r'-([^-<>"]+?)>', rest or '')
        tail = tail.strip()
        if not seconds:
            if tail.startswith('{'):
                if isinstance(key1, int):
                    self._apply_prefix_block(key1, tail)
                return None
            if tail:
                self.warn('arrow', f'単独キーへの直接割当は未対応: {line[:60]}')
                return None
            return key1 if isinstance(key1, int) else pending_prefix
        keys = [key1] + [self.resolve_key(s) for s in seconds]
        if any(not isinstance(k, int) for k in keys):
            self.warn('arrow', f'特殊キーを含む打鍵列は未対応: {line[:60]}')
            return None
        if tail.startswith('{'):
            inner = tail[1:tail.rfind('}')] if '}' in tail else ''
            leaf = self.parse_grid(inner, 'arrow')
            self._register_sequence(keys, leaf, is_grid=True)
        elif tail.startswith('"'):
            out = tail[1:tail.rindex('"')]
            a = self.cell_assign(out)
            if a is not None:
                self._register_sequence(keys, a, is_grid=False)
        elif tail:
            a = self.cell_assign(tail)
            if a is not None:
                self._register_sequence(keys, a, is_grid=False)
        return None

    def _register_sequence(self, keys, leaf, is_grid):
        """打鍵列 -> 面の連鎖として登録（2打鍵目は面、3打鍵目以降はネスト）"""
        pid1 = self.pos_id(keys[0])
        if pid1 is None:
            return
        if is_grid:
            self._register_prefix_face(pid1, leaf)
            return
        fid = None
        for cand, meta in self.face_meta.items():
            if meta.get('access', {}).get('key') == pid1:
                fid = cand
                break
        if fid is None:
            fid = self._register_prefix_face(pid1, {})
        face = self.faces[fid]
        if len(keys) == 2:
            pid2 = self.pos_id(keys[1])
            if pid2:
                face[pid2] = leaf
            return
        cur_face = face
        for k in keys[1:-1]:
            pidk = self.pos_id(k)
            if pidk is None:
                return
            nxt = cur_face.get(pidk)
            if not (isinstance(nxt, dict) and nxt.get('action') == 'shift'):
                sub_id = self._new_face_id(fid, pidk)
                self.faces[sub_id] = {}
                self.face_meta[sub_id] = {
                    'name': f'{fid} の {pidk} の面',
                    'access': {"type": "prefix", "key": pidk},
                }
                cur_face[pidk] = {"action": "shift", "to": sub_id}
                nxt = cur_face[pidk]
            cur_face = self.faces[nxt['to']]
        pid_last = self.pos_id(keys[-1])
        if pid_last:
            cur_face[pid_last] = leaf

    def _expand_includes(self, text, base_dir, depth):
        if depth > 8:
            self.warn('include', '#include の展開が深すぎるため打ち切った')
            return text
        out = []
        for line in text.split('\n'):
            m = re.match(r'\s*#include\s+"([^"]+)"', line)
            if m and base_dir is not None:
                p = Path(base_dir) / m.group(1)
                if p.exists():
                    sub = read_tbl(p)
                    out.append(self._expand_includes(sub, p.parent, depth + 1))
                    continue
                self.warn('include', f'#include 先が見つからない: {m.group(1)}')
                continue
            out.append(line)
        return '\n'.join(out)

    # ------------------------------------------------------------ JSON 組み立て
    def _build_json(self):
        faces_out = []
        assign = {}
        shift_keys, shift_face = [], None
        consumed = set()
        for fid, meta in self.face_meta.items():
            keys = meta.get('keys') or []
            if meta.get('shared_group') and len(keys) >= 2 and shift_face is None:
                shift_keys, shift_face = keys, fid
                faces_out.append({
                    'id': fid, 'name': 'シフト面',
                    'access': {"type": "prefix", "keys": keys, "scope": "any"},
                })
                assign[fid] = self.faces[fid]
                consumed.add(fid)
        for fid, meta in self.face_meta.items():
            if fid in consumed:
                continue
            faces_out.append({'id': fid, 'name': meta['name'],
                              'access': meta['access']})
            assign[fid] = self.faces.get(fid, {})
            if meta['access'].get('type') == 'prefix' and 'key' in meta['access']:
                pid = meta['access']['key']
                base = assign.setdefault('normal', {})
                if pid not in base:
                    base[pid] = {"action": "shift", "to": fid}
        keys_out = []
        for code in sorted(self.used_codes):
            pid, row, col, hand, kc, ansi, jis = KEYMAP[code]
            item = {"id": pid, "row": row, "col": col, "keyCode": kc,
                    "ansi": ansi, "jis": jis}
            if hand:
                item["hand"] = hand
            keys_out.append(item)
        engine = {"type": "prefix-face"}
        if shift_face:
            engine["shiftKeys"] = shift_keys
            engine["shiftFace"] = shift_face
            engine["shiftScope"] = "any"
        categories = {}
        for fid, per in assign.items():
            row = {}
            for pid, a in per.items():
                if isinstance(a, dict):
                    if a.get('action') in ('dakuten', 'handakuten'):
                        row[pid] = 'function'
                    elif a.get('action') == 'shift':
                        row[pid] = 'shift'
                elif isinstance(a, str):
                    if len(a) == 1 and a in SMALL_KANA:
                        row[pid] = 'small'
                    elif a and all(ch in SYMBOLS for ch in a):
                        row[pid] = 'symbol'
            if row:
                categories[fid] = row
        doc = {
            "format": "utakaze.kana-layout",
            "version": 1,
            "id": "tbl-import",
            "name": self.name or "名称未設定（.tbl 変換）",
            "source": {"title": ".tbl テーブルファイルからの変換",
                       "note": "tbl2json.py による自動変換。変換範囲は「かな配列＋漢直の範囲」"},
            "keyboard": {"geometry": "custom", "keys": keys_out},
            "engine": engine,
            "faces": faces_out,
            "assign": assign,
        }
        if categories:
            doc["display"] = {"categories": categories}
        return doc

    def report(self, src_name):
        lines = [f'# 変換レポート: {src_name}', '']
        d = self.dropped
        lines.append(f'* 読み捨てた #set: {len(d["set"])} 件')
        fs = d['function_string']
        lines.append(f'* 読み捨てた機能文字列 (!{{...}} / {{...}}): {len(fs)} 件'
                     + (f'（例: {", ".join(fs[:5])}）' if fs else ''))
        af = d['at_function']
        lines.append(f'* 読み捨てた @機能: {len(af)} 件'
                     + (f'（例: {", ".join(af[:5])}）' if af else ''))
        lines.append(f'* 読み捨てた 3項演算: {len(d["ternary"])} 件')
        lines.append(f'* 読み捨てた #combination ブロック: {d["combination"]} 件（同時打鍵は変換範囲外）')
        lines.append(f'* 読み捨てた #SandS ブロック: {d["sands"]} 件')
        lines.append(f'* #yomiConvert: {d["yomiConvert"]} 件（適用せず読み捨て。変換前に元表で適用するのが筋）')
        lines.append(f'* 読み捨てた矢印束記法: {len(d["bundle"])} 件')
        for kind, detail in self.warnings:
            lines.append(f'* 警告[{kind}]: {detail}')
        lines.append('')
        lines.append('変換の前提:')
        lines.append('* 漢字を含む出力は確定出力（commit: true）として変換した（ヒューリスティクス）')
        lines.append('* 前置シフトの scope は "any" とした（.tbl 側に cross/any の区別がないため）')
        return '\n'.join(lines) + '\n'


def read_tbl(path):
    raw = Path(path).read_bytes()
    for enc in ('utf-8-sig', 'shift_jis'):
        try:
            return raw.decode(enc)
        except UnicodeDecodeError:
            continue
    return raw.decode('utf-8', errors='replace')


def main():
    ap = argparse.ArgumentParser(description='.tbl → 詩風かな配列 JSON コンバータ')
    ap.add_argument('input')
    ap.add_argument('-o', '--output')
    ap.add_argument('--id', dest='layout_id', help='配列 ID（既定はファイル名から）')
    ap.add_argument('--report', help='変換レポートの出力先')
    args = ap.parse_args()

    src = Path(args.input)
    conv = Converter()
    doc = conv.convert(read_tbl(src), src.parent)
    if args.layout_id:
        doc['id'] = args.layout_id
    else:
        stem = re.sub(r'[^a-z0-9]+', '-', src.stem.lower()).strip('-')
        doc['id'] = stem or 'tbl-import'
    out = args.output or str(src.with_suffix('.json'))
    Path(out).write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n',
                         encoding='utf-8')
    rep = conv.report(src.name)
    if args.report:
        Path(args.report).write_text(rep, encoding='utf-8')
    print(rep)
    print(f'出力: {out}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
