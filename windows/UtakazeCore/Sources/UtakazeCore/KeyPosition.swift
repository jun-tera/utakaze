import Foundation

// キーの論理位置（詩風・窓 移植の第2段。設計の正本は
// ime/PORTING-DESIGN.md 3.2）。
//
// 口（国境）でのキーの表現は、OS ごとの仮想キーコードではなく
// 「文字（ModelKey.char 等）＋論理位置」で運ぶ。論理位置の体系は
// W3C UI Events の KeyboardEvent.code 値（"KeyA"、"Digit1"、
// "BracketLeft" 等）で、物理配置の位置を指す。殻は OS のキー
// イベントをこの位置へ写し、共通部は位置だけで判断する。
//
// macOS の仮想キーコードとの対応表はこのファイルが持つ。対応表は
// 「macOS の同梱 JSON データを読むための番号知識」であり、共通部の
// 判断は位置の名前だけで行う。殻（GifuInputController 等）は
// fromMacKeyCode／macKeyCode を使って OS のイベントとの変換を行う。
//
// 対応表に無い番号（利用者の自作配列 JSON が使う未知の番号など）は、
// "Mac#<番号>" という退避表現で一意に保持する。番号の異なるキーが
// 1つの位置に潰れてしまうと、配列データのキー同士が衝突して
// 従来と挙動が変わるため。退避表現は共通部のどの表にも載らない
// ので、判定では「知らないキー」として従来どおり素通りする。

struct KeyPosition: Hashable {
    /// W3C UI Events の code 値。そのまま比較・保存できる
    let rawValue: String

    init(_ rawValue: String) { self.rawValue = rawValue }

    /// どの位置にも該当しない値（対応表に無いキー等）。
    /// 共通部の判断では「知らないキー」として扱う
    static let unknown = KeyPosition("")

    var isUnknown: Bool { rawValue.isEmpty }
}

// MARK: - 主要な位置の定数

extension KeyPosition {
    static let keyA = KeyPosition("KeyA")
    static let keyB = KeyPosition("KeyB")
    static let keyC = KeyPosition("KeyC")
    static let keyD = KeyPosition("KeyD")
    static let keyE = KeyPosition("KeyE")
    static let keyF = KeyPosition("KeyF")
    static let keyG = KeyPosition("KeyG")
    static let keyH = KeyPosition("KeyH")
    static let keyI = KeyPosition("KeyI")
    static let keyJ = KeyPosition("KeyJ")
    static let keyK = KeyPosition("KeyK")
    static let keyL = KeyPosition("KeyL")
    static let keyM = KeyPosition("KeyM")
    static let keyN = KeyPosition("KeyN")
    static let keyO = KeyPosition("KeyO")
    static let keyP = KeyPosition("KeyP")
    static let keyQ = KeyPosition("KeyQ")
    static let keyR = KeyPosition("KeyR")
    static let keyS = KeyPosition("KeyS")
    static let keyT = KeyPosition("KeyT")
    static let keyU = KeyPosition("KeyU")
    static let keyV = KeyPosition("KeyV")
    static let keyW = KeyPosition("KeyW")
    static let keyX = KeyPosition("KeyX")
    static let keyY = KeyPosition("KeyY")
    static let keyZ = KeyPosition("KeyZ")

    static let digit0 = KeyPosition("Digit0")
    static let digit1 = KeyPosition("Digit1")
    static let digit2 = KeyPosition("Digit2")
    static let digit3 = KeyPosition("Digit3")
    static let digit4 = KeyPosition("Digit4")
    static let digit5 = KeyPosition("Digit5")
    static let digit6 = KeyPosition("Digit6")
    static let digit7 = KeyPosition("Digit7")
    static let digit8 = KeyPosition("Digit8")
    static let digit9 = KeyPosition("Digit9")

    static let minus = KeyPosition("Minus")
    static let equal = KeyPosition("Equal")
    static let bracketLeft = KeyPosition("BracketLeft")
    static let bracketRight = KeyPosition("BracketRight")
    static let backslash = KeyPosition("Backslash")
    static let semicolon = KeyPosition("Semicolon")
    static let quote = KeyPosition("Quote")
    static let backquote = KeyPosition("Backquote")
    static let comma = KeyPosition("Comma")
    static let period = KeyPosition("Period")
    static let slash = KeyPosition("Slash")
    static let intlBackslash = KeyPosition("IntlBackslash")
    static let intlRo = KeyPosition("IntlRo")
    static let intlYen = KeyPosition("IntlYen")

    static let enter = KeyPosition("Enter")
    static let numpadEnter = KeyPosition("NumpadEnter")
    static let backspace = KeyPosition("Backspace")
    static let tab = KeyPosition("Tab")
    static let space = KeyPosition("Space")
    static let escape = KeyPosition("Escape")
    static let capsLock = KeyPosition("CapsLock")

    static let numpad0 = KeyPosition("Numpad0")
    static let numpad1 = KeyPosition("Numpad1")
    static let numpad2 = KeyPosition("Numpad2")
    static let numpad3 = KeyPosition("Numpad3")
    static let numpad4 = KeyPosition("Numpad4")
    static let numpad5 = KeyPosition("Numpad5")
    static let numpad6 = KeyPosition("Numpad6")
    static let numpad7 = KeyPosition("Numpad7")
    static let numpad8 = KeyPosition("Numpad8")
    static let numpad9 = KeyPosition("Numpad9")
    static let numpadAdd = KeyPosition("NumpadAdd")
    static let numpadSubtract = KeyPosition("NumpadSubtract")
    static let numpadMultiply = KeyPosition("NumpadMultiply")
    static let numpadDivide = KeyPosition("NumpadDivide")
    static let numpadDecimal = KeyPosition("NumpadDecimal")
    static let numpadEqual = KeyPosition("NumpadEqual")
    static let numpadComma = KeyPosition("NumpadComma")

    /// JIS の「英数」キー（macOS の変換キー系）。W3C の割当は
    /// NonConvert（無変換キーと同一の code）
    static let nonConvert = KeyPosition("NonConvert")
    /// JIS の「かな」キー。W3C の割当は KanaMode
    static let kanaMode = KeyPosition("KanaMode")
}

// MARK: - macOS 仮想キーコードとの対応

extension KeyPosition {

    /// macOS 仮想キーコード（kVK_*）→論理位置。物理配置（ANSI 基準）
    /// の位置で引く。JIS 固有キー（￥／ろ／英数／かな）は JIS の
    /// 位置として載せる。対応表に無いコードは "Mac#<番号>" の
    /// 退避表現を返す（番号の一意性を保つため。.unknown にはしない）
    static func fromMacKeyCode(_ code: UInt16) -> KeyPosition {
        if let p = macTable[code] { return p }
        return KeyPosition("Mac#\(code)")
    }

    /// 論理位置→macOS 仮想キーコード。対応が無ければ nil。
    /// 殻が OS へキーイベントを送り返す時（postKeyEvent）に使う。
    /// 退避表現（"Mac#<番号>"）からは元の番号を復元する
    var macKeyCode: UInt16? {
        if let hit = Self.macTable.first(where: { $0.value == self })?.key {
            return hit
        }
        if rawValue.hasPrefix("Mac#"),
           let n = UInt16(rawValue.dropFirst(4)) {
            return n
        }
        return nil
    }

    private static let macTable: [UInt16: KeyPosition] = [
        0: .keyA, 1: .keyS, 2: .keyD, 3: .keyF, 4: .keyH, 5: .keyG,
        6: .keyZ, 7: .keyX, 8: .keyC, 9: .keyV, 10: .intlBackslash,
        11: .keyB, 12: .keyQ, 13: .keyW, 14: .keyE, 15: .keyR,
        16: .keyY, 17: .keyT, 18: .digit1, 19: .digit2, 20: .digit3,
        21: .digit4, 22: .digit6, 23: .digit5, 24: .equal, 25: .digit9,
        26: .digit7, 27: .minus, 28: .digit8, 29: .digit0,
        30: .bracketRight, 31: .keyO, 32: .keyU, 33: .bracketLeft,
        34: .keyI, 35: .keyP, 36: .enter, 37: .keyL, 38: .keyJ,
        39: .quote, 40: .keyK, 41: .semicolon, 42: .backslash,
        43: .comma, 44: .slash, 45: .keyN, 46: .keyM, 47: .period,
        48: .tab, 49: .space, 50: .backquote, 51: .backspace,
        53: .escape, 57: .capsLock,
        65: .numpadDecimal, 67: .numpadMultiply, 69: .numpadAdd,
        75: .numpadDivide, 76: .numpadEnter,
        78: .numpadSubtract, 81: .numpadEqual,
        82: .numpad0, 83: .numpad1, 84: .numpad2, 85: .numpad3,
        86: .numpad4, 87: .numpad5, 88: .numpad6, 89: .numpad7,
        91: .numpad8, 92: .numpad9,
        93: .intlYen, 94: .intlRo, 95: .numpadComma,
        102: .nonConvert, 104: .kanaMode,
    ]
}
