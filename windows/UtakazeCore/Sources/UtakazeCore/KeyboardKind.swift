import Foundation

// キーボード種別（ANSI／JIS／ISO／不明）の判定と、手動上書きの解決。
//
// 詩風0.3e（スタック24）で JsonLayoutEngine.swift に置いた KeyboardKind を、
// スタック25（記号キーの JIS／ANSI 本格対応、2026-12-30）で本体共通の
// 置き場へ移したもの。コントローラ（記号処理の位置ベース化）と
// 設定画面（手動上書き）が、エンジンと同じ種別を参照するための共通部品。
// 設計の正本は ime/JIS-ANSI-DESIGN.md（4節1）。
//
// 実機の判定は殻の仕事（移植の第2段で分離）。殻は LMGetKbdType() の
// 生の ID を KBGetLayoutType() で種別コードへ直し（生の ID は機種ごとに
// 違う数字で、40＝ANSI のような決め打ちは MacBook の JIS＝45 等を
// 取りこぼす。Apple の Keyboard Layout Services の作法どおり）、
// fromLayoutType で KeyboardKind へ振り分ける。殻は起動時に
// detector へその判別関数を差し込む（macOS では
// KeyboardKindDetection.swift）。

enum KeyboardKind: Equatable {
    case ansi
    case jis
    case iso
    case unknown

    /// KBGetLayoutType の戻り値（FourCharCode）から振り分ける純粋関数
    /// （単体テストの対象）。定数は Carbon の kKeyboardANSI 等の
    /// 実値を数値で書く（'ANSI'＝0x414E5349、'JIS '＝0x4A495320、
    /// 'ISO '＝0x49534F20。2026-12-31 に Studio で実測）。
    /// 共通部に Carbon を持ち込まないための措置で、値の意味は
    /// macOS の Keyboard Layout Services の種別コード
    static func fromLayoutType(_ layoutType: UInt32) -> KeyboardKind {
        switch layoutType {
        case 0x414E5349: return .ansi   // 'ANSI'
        case 0x4A495320: return .jis    // 'JIS '
        case 0x49534F20: return .iso    // 'ISO '
        default: return .unknown
        }
    }

    /// 自動判別の差し込み口。殻が起動時に OS の判別関数を差し込む。
    /// 差し込まれていない間（共通部だけの環境）は .unknown
    static var detector: () -> KeyboardKind = { .unknown }

    /// いま接続されているキーボードの種別。呼ばれるたびに判別し直す
    /// （キーボードの差し替えに追随するため、キャッシュしない）
    static var current: KeyboardKind {
        detector()
    }

    /// 手動上書きの設定キー（設定画面が書く。
    /// SettingsModel.keyKeyboardKind と同じ文字列）
    static let overrideDefaultsKey = "keyboardKind"

    /// 設定の手動上書き（J2 決定、2026-12-30 本人）。"ansi"／"jis"／
    /// "iso" の時だけ上書きとして効き、未設定・"auto"・それ以外の
    /// 値は nil（＝自動判別に任せる）を返す
    static func manualOverride(in store: SettingsStore) -> KeyboardKind? {
        switch store.string(forKey: overrideDefaultsKey) {
        case "ansi": return .ansi
        case "jis": return .jis
        case "iso": return .iso
        default: return nil
        }
    }

    /// 実効の種別：手動上書きがあればそれを優先し、無ければ自動判別
    static func effective(in store: SettingsStore = SettingsStores.current) -> KeyboardKind {
        manualOverride(in: store) ?? .current
    }
}
