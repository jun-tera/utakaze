import Foundation

// 記号キーの位置ベース解決（スタック25、ime/JIS-ANSI-DESIGN.md 4節）。
//
// 記号キーの判定は、押されて出た文字ではなく物理位置（keyCode＋Shift）
// で行う。種別（KeyboardKind）ごとに表を持ち、ANSI 表は従来の
// 文字ベースの挙動（GifuInputController の symbolMap／bracketMap／
// shiftedSymbolMap と、JunpuModel の「:」「;」「'」の作法）を
// 位置へ移し替えたもの（ANSI での動作は変えない）。
//
// JIS 表は J1 決定（2026-12-30 本人）で ANSI 表と同一の対応にする：
// 作法は位置で統一し、JIS では印字と動作がずれても、位置と Shift の
// 組み合わせを ANSI と同じにする。例：JIS の「:」キー（位置39）は
// 長音として働き、絞り込み開始は Shift+;（JIS では「+」のキー）。
// ISO 表も同じ対応（J4 決定：規格への準拠として位置ベースの仕組みで
// 扱う。実機確認は未実施で、「対応」とは謳わない）。

/// 記号の特殊キーの作法（JunpuModel の振り分け先）
enum SymbolKeyAction: Equatable {
    /// 「:」の作法（スペース前の絞り込み開始。行き止まりでは「：」を入れる）
    case narrowStart
    /// 「;」の作法（促音「っ」。オプション semicolonAsSokuon=false で「；」）
    case semicolonKey
    /// 「'」の作法（長音「ー」。JSON 配列使用中は物理キーとしてエンジンへ回す）
    case quoteKey
}

enum SymbolKeys {

    /// 位置（キーコードと Shift の有無）
    private struct Pos: Hashable {
        var code: UInt16
        var shift: Bool
        init(_ code: UInt16, _ shift: Bool) {
            self.code = code
            self.shift = shift
        }
    }

    // MARK: - ANSI の印字（記号位置の、位置→文字）

    /// ANSI でその位置が出す文字（記号位置のみ。英字・数字段の
    /// 無シフト側も含む）。Option+記号の移し替えの元表と、種別違いで
    /// 特殊文字が想定外の位置から来た時の読み替えに使う
    private static let ansiChars: [Pos: String] = [
        // 数字段
        Pos(18, false): "1", Pos(18, true): "!",
        Pos(19, false): "2", Pos(19, true): "@",
        Pos(20, false): "3", Pos(20, true): "#",
        Pos(21, false): "4", Pos(21, true): "$",
        Pos(23, false): "5", Pos(23, true): "%",
        Pos(22, false): "6", Pos(22, true): "^",
        Pos(26, false): "7", Pos(26, true): "&",
        Pos(28, false): "8", Pos(28, true): "*",
        Pos(25, false): "9", Pos(25, true): "(",
        Pos(29, false): "0", Pos(29, true): ")",
        Pos(27, false): "-", Pos(27, true): "_",
        Pos(24, false): "=", Pos(24, true): "+",
        // 英字段・記号
        Pos(33, false): "[", Pos(33, true): "{",
        Pos(30, false): "]", Pos(30, true): "}",
        Pos(42, false): "\\", Pos(42, true): "|",
        Pos(41, false): ";", Pos(41, true): ":",
        Pos(39, false): "'", Pos(39, true): "\"",
        Pos(43, false): ",", Pos(43, true): "<",
        Pos(47, false): ".", Pos(47, true): ">",
        Pos(44, false): "/", Pos(44, true): "?",
    ]

    /// その位置で ANSI が出す文字（記号位置以外は nil）
    static func ansiChar(keyCode: UInt16, shift: Bool) -> String? {
        ansiChars[Pos(keyCode, shift)]
    }

    /// 記号位置（ansiChars に載っているキーコード）かどうか。
    /// 記号位置では位置の表が権威を持ち、文字ベースのフォールバックを
    /// 引かない（JIS の「]」キー（位置42）のような、印字頼りの蘇りを防ぐ）
    static func isSymbolPosition(_ keyCode: UInt16) -> Bool {
        symbolPositions.contains(keyCode)
    }

    private static let symbolPositions: Set<UInt16> =
        Set(ansiChars.keys.map { $0.code })

    // MARK: - 特殊キーの表（「:」「;」「'」の作法）

    private static let ansiSpecial: [Pos: SymbolKeyAction] = [
        Pos(41, true): .narrowStart,     // Shift+; ＝ 「:」
        Pos(41, false): .semicolonKey,   // 「;」
        Pos(39, false): .quoteKey,       // 「'」
        // (39, true) の Shift+' ＝ 「〜」は、JunpuModel.dispatch の冒頭で
        // 従来から位置ベース（keyCode 39＋Shift）で処理しているため、
        // この表には入れない
    ]
    /// JIS 表（J1：位置で統一し、ANSI と同じ対応にする）
    private static let jisSpecial: [Pos: SymbolKeyAction] = ansiSpecial
    /// ISO 表（J4：準拠として ANSI と同じ対応にする。実機未確認）
    private static let isoSpecial: [Pos: SymbolKeyAction] = ansiSpecial

    private static func specialTable(for kind: KeyboardKind) -> [Pos: SymbolKeyAction] {
        switch kind {
        case .jis: return jisSpecial
        case .iso: return isoSpecial
        case .ansi, .unknown: return ansiSpecial
        }
    }

    /// 特殊キーの作法を位置で引く（該当しなければ nil）
    static func specialAction(kind: KeyboardKind, keyCode: UInt16, shift: Bool) -> SymbolKeyAction? {
        specialTable(for: kind)[Pos(keyCode, shift)]
    }

    // MARK: - 全角変換の表

    /// 従来の symbolMap／bracketMap（文字→全角）の移し替え。
    /// 「:」「;」は特殊キーの作法の中で扱うため、ここには入れない
    private static let ansiFullwidth: [Pos: String] = [
        Pos(43, false): "、",   // ,
        Pos(43, true): "・",    // <
        Pos(47, false): "。",   // .
        Pos(47, true): "…",     // >
        Pos(44, false): "・",   // /
        Pos(44, true): "？",    // ?
        Pos(18, true): "！",    // !
        Pos(33, false): "「",   // [
        Pos(33, true): "『",    // {
        Pos(30, false): "」",   // ]
        Pos(30, true): "』",    // }
        Pos(25, true): "（",    // (
        Pos(29, true): "）",    // )
    ]
    /// JIS 表（J1：位置で統一し、ANSI と同じ対応にする）
    private static let jisFullwidth: [Pos: String] = ansiFullwidth
    /// ISO 表（J4：準拠として ANSI と同じ対応にする。実機未確認）
    private static let isoFullwidth: [Pos: String] = ansiFullwidth

    private static func fullwidthTable(for kind: KeyboardKind) -> [Pos: String] {
        switch kind {
        case .jis: return jisFullwidth
        case .iso: return isoFullwidth
        case .ansi, .unknown: return ansiFullwidth
        }
    }

    /// 全角変換を位置で引く（該当しなければ nil）
    static func fullwidth(kind: KeyboardKind, keyCode: UInt16, shift: Bool) -> String? {
        fullwidthTable(for: kind)[Pos(keyCode, shift)]
    }

    // MARK: - Option+記号の半角入力

    /// Option（無シフト）で、そのまま半角で入れる位置の集合。
    /// 従来、土台文字が symbolMap／bracketMap にあるキーだけが対象だった
    private static let optionBasePositions: Set<UInt16> = [33, 30, 41, 43, 47, 44]

    /// Option+記号で入れる半角文字を位置で引く（該当しなければ nil）。
    /// Shift 側は従来の shiftedSymbolMap（US 配列の上段文字）の移し替えで、
    /// ansiChars の Shift 側と一致する。無シフト側は土台文字をそのまま入れる
    static func optionInsert(kind: KeyboardKind, keyCode: UInt16, shift: Bool) -> String? {
        // J1／J4：種別によらず位置で統一する（表は種別で分けてあるが、
        // 現行の対応は全種別で同一）
        switch kind {
        case .ansi, .jis, .iso, .unknown:
            break
        }
        if shift {
            return ansiChars[Pos(keyCode, true)]
        }
        guard optionBasePositions.contains(keyCode) else { return nil }
        return ansiChars[Pos(keyCode, false)]
    }
}
