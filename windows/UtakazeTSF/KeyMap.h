/* KeyMap.h — Windows のキー入力を共通部のキー（utakaze_key_t）へ写す
 *
 * 論理位置はスキャンコードを主、仮想キーコードを従として W3C UI
 * Events の code 値へ変換する（物理位置の体系は macOS 側の
 * KeyPosition と同じ）。文字は ToUnicodeEx で引き、macOS 側の
 * 正規化（GifuInputController の handle の写し：BS は "\x7F"、
 * Esc は "\x1B"、Enter は "\r"、それ以外は小文字化）を通す。
 *
 * 日本語キーの割り当て（第4段の判断事項への既定。ヘッダの決め事）：
 *   無変換（VK_NONCONVERT）→ 論理位置 "NonConvert"（ひらがな確定）
 *   変換（VK_CONVERT）    → 論理位置 "KanaMode"（カタカナ確定。
 *                            素の code は "Convert" だが、共通部の
 *                            カタカナ確定の経路は KanaMode 側にある
 *                            ため、ここで寄せる）
 *   かな（VK_KANA）       → 論理位置 "KanaMode"
 */
#pragma once

#include <windows.h>
#include <string>

struct MappedKey {
    std::string character;              /* 正規化した文字（UTF-8） */
    std::string rawChars;               /* 正規化前の文字 */
    std::string rawIgnoringModifiers;   /* 修飾を除いた文字 */
    std::string positionCode;           /* 論理位置（W3C code 値） */
    bool shift = false;
    bool control = false;
    bool isKeyDown = true;
};

/* wParam／lParam（キーイベントの作法そのまま）から写す。
   文字が引けないキー（英数・かな等）は character が空になる */
MappedKey MapWindowsKey(WPARAM wParam, LPARAM lParam);

/* 論理位置→仮想キーコード（postKeyEvent の SendInput 用）。
   対応が無い位置は 0 を返す */
WORD VkFromPositionCode(const std::string& code);

/* キー文字（UTF-8。面の keyOrder の1文字分）→論理位置。
   面のセルをマウスで選んだ時に、物理キーと同じ形の入力を合成する
   ために使う（tests-capi の pos_for_char と同じ対応）。
   写せない文字は空文字列を返す（呼び出し側は文字そのものを
   位置として渡す予備に倒す） */
std::string PositionCodeForKeyChar(const std::string& utf8Key);
