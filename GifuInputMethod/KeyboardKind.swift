import Carbon
import Foundation

// キーボード種別（ANSI／JIS／ISO／不明）の判定と、手動上書きの解決。
//
// 詩風0.3e（スタック24）で JsonLayoutEngine.swift に置いた KeyboardKind を、
// スタック25（記号キーの JIS／ANSI 本格対応、2026-12-30）で本体共通の
// 置き場へ移したもの。コントローラ（記号処理の位置ベース化）と
// 設定画面（手動上書き）が、エンジンと同じ種別を参照するための共通部品。
// 設計の正本は ime/JIS-ANSI-DESIGN.md（4節1）。
//
// 実機の判定は LMGetKbdType() の生の ID を KBGetLayoutType() で
// 種別へ直して行う（生の ID は機種ごとに違う数字で、40＝ANSI の
// ような決め打ちは MacBook の JIS＝45 等を取りこぼす。Apple の
// Keyboard Layout Services の作法どおり KBGetLayoutType を使う）。

enum KeyboardKind: Equatable {
    case ansi
    case jis
    case iso
    case unknown

    /// KBGetLayoutType の戻り値（OSType）から振り分ける純粋関数
    /// （単体テストの対象）
    static func fromLayoutType(_ layoutType: OSType) -> KeyboardKind {
        switch layoutType {
        case OSType(kKeyboardANSI): return .ansi
        case OSType(kKeyboardJIS): return .jis
        case OSType(kKeyboardISO): return .iso
        default: return .unknown
        }
    }

    /// いま接続されているキーボードの種別。呼ばれるたびに OS へ
    /// 聞き直す（キーボードの差し替えに追随するため、キャッシュしない）
    static var current: KeyboardKind {
        fromLayoutType(KBGetLayoutType(Int16(LMGetKbdType())))
    }

    /// 手動上書きの UserDefaults キー（設定画面が書く。
    /// SettingsModel.keyKeyboardKind と同じ文字列）
    static let overrideDefaultsKey = "keyboardKind"

    /// 設定の手動上書き（J2 決定、2026-12-30 本人）。"ansi"／"jis"／
    /// "iso" の時だけ上書きとして効き、未設定・"auto"・それ以外の
    /// 値は nil（＝自動判別に任せる）を返す
    static func manualOverride(in defaults: UserDefaults) -> KeyboardKind? {
        switch defaults.string(forKey: overrideDefaultsKey) {
        case "ansi": return .ansi
        case "jis": return .jis
        case "iso": return .iso
        default: return nil
        }
    }

    /// 実効の種別：手動上書きがあればそれを優先し、無ければ自動判別
    static func effective(in defaults: UserDefaults = .standard) -> KeyboardKind {
        manualOverride(in: defaults) ?? .current
    }
}
