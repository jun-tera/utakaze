import Foundation

// 記号キーの位置ベース解決（スタック25、ime/JIS-ANSI-DESIGN.md 4節）。
//
// 記号キーの判定は、押されて出た文字ではなく物理位置（論理位置＋Shift）
// で行う。種別（KeyboardKind）ごとに表を持ち、ANSI 表は従来の
// 文字ベースの挙動（GifuInputController の symbolMap／bracketMap／
// shiftedSymbolMap と、JunpuModel の「:」「;」「'」の作法）を
// 位置へ移し替えたもの（ANSI での動作は変えない）。
//
// JIS 表は J1 決定（2026-12-30 本人）で ANSI 表と同一の対応にする：
// 作法は位置で統一し、JIS では印字と動作がずれても、位置と Shift の
// 組み合わせを ANSI と同じにする。例：JIS の「:」キー（位置 .quote）は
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

    /// 位置（論理位置と Shift の有無）
    private struct Pos: Hashable {
        var position: KeyPosition
        var shift: Bool
        init(_ position: KeyPosition, _ shift: Bool) {
            self.position = position
            self.shift = shift
        }
    }

    // MARK: - ANSI の印字（記号位置の、位置→文字）

    /// ANSI でその位置が出す文字（記号位置のみ。英字・数字段の
    /// 無シフト側も含む）。Option+記号の移し替えの元表と、種別違いで
    /// 特殊文字が想定外の位置から来た時の読み替えに使う
    private static let ansiChars: [Pos: String] = [
        // 数字段
        Pos(.digit1, false): "1", Pos(.digit1, true): "!",
        Pos(.digit2, false): "2", Pos(.digit2, true): "@",
        Pos(.digit3, false): "3", Pos(.digit3, true): "#",
        Pos(.digit4, false): "4", Pos(.digit4, true): "$",
        Pos(.digit5, false): "5", Pos(.digit5, true): "%",
        Pos(.digit6, false): "6", Pos(.digit6, true): "^",
        Pos(.digit7, false): "7", Pos(.digit7, true): "&",
        Pos(.digit8, false): "8", Pos(.digit8, true): "*",
        Pos(.digit9, false): "9", Pos(.digit9, true): "(",
        Pos(.digit0, false): "0", Pos(.digit0, true): ")",
        Pos(.minus, false): "-", Pos(.minus, true): "_",
        Pos(.equal, false): "=", Pos(.equal, true): "+",
        // 英字段・記号
        Pos(.bracketLeft, false): "[", Pos(.bracketLeft, true): "{",
        Pos(.bracketRight, false): "]", Pos(.bracketRight, true): "}",
        Pos(.backslash, false): "\\", Pos(.backslash, true): "|",
        Pos(.semicolon, false): ";", Pos(.semicolon, true): ":",
        Pos(.quote, false): "'", Pos(.quote, true): "\"",
        Pos(.comma, false): ",", Pos(.comma, true): "<",
        Pos(.period, false): ".", Pos(.period, true): ">",
        Pos(.slash, false): "/", Pos(.slash, true): "?",
    ]

    /// その位置で ANSI が出す文字（記号位置以外は nil）
    static func ansiChar(position: KeyPosition, shift: Bool) -> String? {
        ansiChars[Pos(position, shift)]
    }

    /// 記号位置（ansiChars に載っている論理位置）かどうか。
    /// 記号位置では位置の表が権威を持ち、文字ベースのフォールバックを
    /// 引かない（JIS の「]」キー（位置 .backslash）のような、印字頼りの蘇りを防ぐ）
    static func isSymbolPosition(_ position: KeyPosition) -> Bool {
        symbolPositions.contains(position)
    }

    private static let symbolPositions: Set<KeyPosition> =
        Set(ansiChars.keys.map { $0.position })

    // MARK: - 特殊キーの表（「:」「;」「'」の作法）

    private static let ansiSpecial: [Pos: SymbolKeyAction] = [
        Pos(.semicolon, true): .narrowStart,     // Shift+; ＝ 「:」
        Pos(.semicolon, false): .semicolonKey,   // 「;」
        Pos(.quote, false): .quoteKey,       // 「'」
        // (.quote, true) の Shift+' ＝ 「〜」は、JunpuModel.dispatch の冒頭で
        // 従来から位置ベース（.quote＋Shift）で処理しているため、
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
    static func specialAction(kind: KeyboardKind, position: KeyPosition, shift: Bool) -> SymbolKeyAction? {
        specialTable(for: kind)[Pos(position, shift)]
    }

    // MARK: - 全角変換の表

    /// 従来の symbolMap／bracketMap（文字→全角）の移し替え。
    /// 「:」「;」は特殊キーの作法の中で扱うため、ここには入れない
    private static let ansiFullwidth: [Pos: String] = [
        Pos(.comma, false): "、",   // ,
        Pos(.comma, true): "・",    // <
        Pos(.period, false): "。",   // .
        Pos(.period, true): "…",     // >
        Pos(.slash, false): "・",   // /
        Pos(.slash, true): "？",    // ?
        Pos(.digit1, true): "！",    // !
        Pos(.bracketLeft, false): "「",   // [
        Pos(.bracketLeft, true): "『",    // {
        Pos(.bracketRight, false): "」",   // ]
        Pos(.bracketRight, true): "』",    // }
        Pos(.digit9, true): "（",    // (
        Pos(.digit0, true): "）",    // )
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
    static func fullwidth(kind: KeyboardKind, position: KeyPosition, shift: Bool) -> String? {
        fullwidthTable(for: kind)[Pos(position, shift)]
    }

    // MARK: - Option+記号の半角入力

    /// Option（無シフト）で、そのまま半角で入れる位置の集合。
    /// 従来、土台文字が symbolMap／bracketMap にあるキーだけが対象だった
    private static let optionBasePositions: Set<KeyPosition> = [.bracketLeft, .bracketRight, .semicolon, .comma, .period, .slash]

    /// Option+記号で入れる半角文字を位置で引く（該当しなければ nil）。
    /// Shift 側は従来の shiftedSymbolMap（US 配列の上段文字）の移し替えで、
    /// ansiChars の Shift 側と一致する。無シフト側は土台文字をそのまま入れる
    static func optionInsert(kind: KeyboardKind, position: KeyPosition, shift: Bool) -> String? {
        // J1／J4：種別によらず位置で統一する（表は種別で分けてあるが、
        // 現行の対応は全種別で同一）
        switch kind {
        case .ansi, .jis, .iso, .unknown:
            break
        }
        if shift {
            return ansiChars[Pos(position, true)]
        }
        guard optionBasePositions.contains(position) else { return nil }
        return ansiChars[Pos(position, false)]
    }
}
