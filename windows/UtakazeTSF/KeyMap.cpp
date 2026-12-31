/* KeyMap.cpp — MapWindowsKey の実装 */
#include "KeyMap.h"
#include <vector>

namespace {

/* スキャンコード→論理位置（メインのブロック。IBM PC 系の作法） */
const char* PositionFromScanCode(BYTE scan, bool extended) {
    if (extended) {
        switch (scan) {
        case 0x1C: return "NumpadEnter";
        case 0x1D: return "ControlRight";
        case 0x35: return "NumpadDivide";
        case 0x38: return "AltRight";
        case 0x47: return "Home";
        case 0x48: return "ArrowUp";
        case 0x49: return "PageUp";
        case 0x4B: return "ArrowLeft";
        case 0x4D: return "ArrowRight";
        case 0x4F: return "End";
        case 0x50: return "ArrowDown";
        case 0x51: return "PageDown";
        case 0x52: return "Insert";
        case 0x53: return "Delete";
        case 0x5B: return "MetaLeft";
        case 0x5C: return "MetaRight";
        default: return "";
        }
    }
    switch (scan) {
    case 0x01: return "Escape";
    case 0x02: return "Digit1";
    case 0x03: return "Digit2";
    case 0x04: return "Digit3";
    case 0x05: return "Digit4";
    case 0x06: return "Digit5";
    case 0x07: return "Digit6";
    case 0x08: return "Digit7";
    case 0x09: return "Digit8";
    case 0x0A: return "Digit9";
    case 0x0B: return "Digit0";
    case 0x0C: return "Minus";
    case 0x0D: return "Equal";
    case 0x0E: return "Backspace";
    case 0x0F: return "Tab";
    case 0x10: return "KeyQ";
    case 0x11: return "KeyW";
    case 0x12: return "KeyE";
    case 0x13: return "KeyR";
    case 0x14: return "KeyT";
    case 0x15: return "KeyY";
    case 0x16: return "KeyU";
    case 0x17: return "KeyI";
    case 0x18: return "KeyO";
    case 0x19: return "KeyP";
    case 0x1A: return "BracketLeft";
    case 0x1B: return "BracketRight";
    case 0x1C: return "Enter";
    case 0x1D: return "ControlLeft";
    case 0x1E: return "KeyA";
    case 0x1F: return "KeyS";
    case 0x20: return "KeyD";
    case 0x21: return "KeyF";
    case 0x22: return "KeyG";
    case 0x23: return "KeyH";
    case 0x24: return "KeyJ";
    case 0x25: return "KeyK";
    case 0x26: return "KeyL";
    case 0x27: return "Semicolon";
    case 0x28: return "Quote";
    case 0x29: return "Backquote";
    case 0x2A: return "ShiftLeft";
    case 0x2B: return "Backslash";
    case 0x2C: return "KeyZ";
    case 0x2D: return "KeyX";
    case 0x2E: return "KeyC";
    case 0x2F: return "KeyV";
    case 0x30: return "KeyB";
    case 0x31: return "KeyN";
    case 0x32: return "KeyM";
    case 0x33: return "Comma";
    case 0x34: return "Period";
    case 0x35: return "Slash";
    case 0x36: return "ShiftRight";
    case 0x37: return "NumpadMultiply";
    case 0x38: return "AltLeft";
    case 0x39: return "Space";
    case 0x3A: return "CapsLock";
    case 0x3B: return "F1";
    case 0x3C: return "F2";
    case 0x3D: return "F3";
    case 0x3E: return "F4";
    case 0x3F: return "F5";
    case 0x40: return "F6";
    case 0x41: return "F7";
    case 0x42: return "F8";
    case 0x43: return "F9";
    case 0x44: return "F10";
    case 0x45: return "NumLock";
    case 0x46: return "ScrollLock";
    case 0x47: return "Numpad7";
    case 0x48: return "Numpad8";
    case 0x49: return "Numpad9";
    case 0x4A: return "NumpadSubtract";
    case 0x4B: return "Numpad4";
    case 0x4C: return "Numpad5";
    case 0x4D: return "Numpad6";
    case 0x4E: return "NumpadAdd";
    case 0x4F: return "Numpad1";
    case 0x50: return "Numpad2";
    case 0x51: return "Numpad3";
    case 0x52: return "Numpad0";
    case 0x53: return "NumpadDecimal";
    case 0x56: return "IntlBackslash";
    case 0x57: return "F11";
    case 0x58: return "F12";
    case 0x70: return "KanaMode";     /* カタカナ／ひらがな（JIS） */
    case 0x73: return "IntlRo";       /* ろ（JIS） */
    case 0x79: return "KanaMode";     /* 変換（JIS）。下の VK 側でも寄せる */
    case 0x7B: return "NonConvert";   /* 無変換（JIS） */
    case 0x7D: return "IntlYen";      /* ￥（JIS） */
    default: return "";
    }
}

/* 仮想キーコード→論理位置（スキャンコードで引けない時の従） */
const char* PositionFromVK(WPARAM vk) {
    switch (vk) {
    case VK_RETURN: return "Enter";
    case VK_SPACE: return "Space";
    case VK_TAB: return "Tab";
    case VK_BACK: return "Backspace";
    case VK_ESCAPE: return "Escape";
    case VK_NONCONVERT: return "NonConvert";
    case VK_CONVERT: return "KanaMode";
    case VK_KANA: return "KanaMode";
    case VK_DELETE: return "Delete";
    case VK_LEFT: return "ArrowLeft";
    case VK_RIGHT: return "ArrowRight";
    case VK_UP: return "ArrowUp";
    case VK_DOWN: return "ArrowDown";
    default: return "";
    }
}

std::string WideToUtf8(const std::wstring& w) {
    if (w.empty()) return "";
    int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(),
                                nullptr, 0, nullptr, nullptr);
    std::string s((size_t)n, '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(),
                        s.data(), n, nullptr, nullptr);
    return s;
}

/* ToUnicodeEx の結果（1文字分）を macOS 側の作法で正規化する */
std::string NormalizeChar(const std::wstring& raw) {
    if (raw.size() != 1) return "";
    wchar_t c = raw[0];
    if (c == 0x08) return "\x7F";        /* BS */
    if (c == 0x1B) return "\x1B";        /* Esc */
    if (c == 0x0D) return "\r";          /* Enter */
    wchar_t lower = (wchar_t)towlower(c);
    return WideToUtf8(std::wstring(1, lower));
}

} /* namespace */

MappedKey MapWindowsKey(WPARAM wParam, LPARAM lParam) {
    MappedKey out;
    BYTE scan = (BYTE)((lParam >> 16) & 0xFF);
    bool extended = (lParam & (1 << 24)) != 0;
    out.isKeyDown = (lParam & (1 << 31)) == 0;

    out.positionCode = PositionFromScanCode(scan, extended);
    if (out.positionCode.empty()) out.positionCode = PositionFromVK(wParam);

    BYTE state[256];
    GetKeyboardState(state);
    out.shift = (state[VK_SHIFT] & 0x80) != 0;
    out.control = (state[VK_CONTROL] & 0x80) != 0;

    HKL layout = GetKeyboardLayout(0);

    /* 修飾を除いた文字（Ctrl 判定の予備。macOS の
       charactersIgnoringModifiers の写しとして、Ctrl／Alt を
       外したキーボード状態で引き直す） */
    {
        BYTE plain[256];
        memcpy(plain, state, sizeof(state));
        plain[VK_CONTROL] = plain[VK_LCONTROL] = plain[VK_RCONTROL] = 0;
        plain[VK_MENU] = plain[VK_LMENU] = plain[VK_RMENU] = 0;
        wchar_t buf[8] = {};
        int r = ToUnicodeEx((UINT)wParam, scan, plain, buf, 8, 0, layout);
        if (r == 1) out.rawIgnoringModifiers = WideToUtf8(std::wstring(1, buf[0]));
    }

    /* 変換・無変換・かなは文字を持たない（macOS の英数・かなと同じ） */
    if (wParam == VK_NONCONVERT || wParam == VK_CONVERT || wParam == VK_KANA) {
        out.character = "";
        out.rawChars = "";
        if (wParam == VK_NONCONVERT) out.positionCode = "NonConvert";
        if (wParam == VK_CONVERT || wParam == VK_KANA) out.positionCode = "KanaMode";
        return out;
    }

    wchar_t buf[8] = {};
    int r = ToUnicodeEx((UINT)wParam, scan, state, buf, 8, 0, layout);
    if (r == 1) {
        out.rawChars = WideToUtf8(std::wstring(1, buf[0]));
        out.character = NormalizeChar(std::wstring(1, buf[0]));
    } else {
        /* 死んだキー（r == -1）や複数文字は、macOS 側で文字が
           引けないキーと同じく空にする */
        out.character = "";
        out.rawChars = "";
    }
    return out;
}

WORD VkFromPositionCode(const std::string& code) {
    /* モデルが出す postKeyEvent の位置は Enter／Backspace／Tab の
       3つだけ（純風・儘風とも。ime/README.md スタック36） */
    if (code == "Enter") return VK_RETURN;
    if (code == "Backspace") return VK_BACK;
    if (code == "Tab") return VK_TAB;
    return 0;
}

std::string PositionCodeForKeyChar(const std::string& utf8Key) {
    /* 先頭の1コードポイントだけを見る（面のキーは原則1文字）。
       対応は tests-capi の pos_for_char と同じで、括弧・引用符・
       バックスラッシュ等を足してある */
    if (utf8Key.empty()) return "";
    unsigned char c = (unsigned char)utf8Key[0];
    if (c >= 0x80) return "";  /* 非 ASCII は写せない */
    if (c >= 'a' && c <= 'z') {
        std::string s = "Key";
        s += (char)('A' + (c - 'a'));
        return s;
    }
    if (c >= 'A' && c <= 'Z') {
        std::string s = "Key";
        s += (char)c;
        return s;
    }
    if (c >= '0' && c <= '9') {
        std::string s = "Digit";
        s += (char)c;
        return s;
    }
    switch (c) {
    case ' ': return "Space";
    case ';': return "Semicolon";
    case ':': return "Semicolon";
    case ',': return "Comma";
    case '.': return "Period";
    case '/': return "Slash";
    case '-': return "Minus";
    case '[': return "BracketLeft";
    case ']': return "BracketRight";
    case '\\': return "Backslash";
    case '\'': return "Quote";
    case '`': return "Backquote";
    case '=': return "Equal";
    default: return "";
    }
}
