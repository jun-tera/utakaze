import Foundation

// 設定ストア（移植の第2段の残り。設計は ime/PORTING-DESIGN.md 2.3）。
//
// 共通部は設定の保存先を直接触らず、「キーで文字列・真偽値・有無を
// 読み書きする口」だけを見る。キー名の定数（SettingsModel の集約）が
// 共通側の契約である点は従来どおり。
// macOS での実体は UserDefaults（UserDefaultsSettingsStore が標準で、
// 差し替えが無い間の既定）。Windows では殻がレジストリまたは設定
// ファイルの実装を差し込む想定（第4段）。

/// 設定の読み書きの口
protocol SettingsStore: AnyObject {
    func string(forKey key: String) -> String?
    func bool(forKey key: String) -> Bool
    /// 値そのもの（未設定かどうかで既定値を切り替える読み方に使う）
    func object(forKey key: String) -> Any?
    func set(_ value: Bool, forKey key: String)
    func set(_ value: String, forKey key: String)
    func removeObject(forKey key: String)
}

/// UserDefaults を裏に持つ標準のストア（macOS での実体）
final class UserDefaultsSettingsStore: SettingsStore {
    let defaults: UserDefaults

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func string(forKey key: String) -> String? { defaults.string(forKey: key) }
    func bool(forKey key: String) -> Bool { defaults.bool(forKey: key) }
    func object(forKey key: String) -> Any? { defaults.object(forKey: key) }
    func set(_ value: Bool, forKey key: String) { defaults.set(value, forKey: key) }
    func set(_ value: String, forKey key: String) { defaults.set(value, forKey: key) }
    func removeObject(forKey key: String) { defaults.removeObject(forKey: key) }
}

/// 共通部が使う設定ストアの差し込み口（KeyboardKind.detector と同じ
/// 作法）。殻は起動時に自前の実装へ差し替えられる。差し替えが無い
/// 間は UserDefaults の標準ストアが効く（＝macOS での従来挙動）
enum SettingsStores {
    static var current: SettingsStore = UserDefaultsSettingsStore()
}
