import Foundation

// リソースロケータ（移植の第2段の残り。設計は ime/PORTING-DESIGN.md
// 2.3）。
//
// 共通部は資源（辞書・コード表・配列 JSON・規則ファイル）の置き場所を
// 直接組み立てず、「名前で資源を引く口」だけを見る。置き場所の実解決
// （同梱 Resources／Application Support の上書きフォルダ／利用者
// フォルダ）はこの口の向こう側に寄せる。
// 標準の実装（StandardResourceLocator）は現行 macOS の探索順と
// 置き場所をそのまま写したもので、殻は起動時に自前の実装へ
// 差し替えられる（ResourceLocators.current）。

/// 資源の置き場所を解決する口
protocol ResourceLocating {
    /// 辞書系資源（dictionary.tsv／extra-readings.tsv／variants.txt／
    /// attributes.tsv／radical-names.tsv）の候補 URL を優先順に返す。
    /// 順序は現行の作法：差し替え用フォルダ（Application
    /// Support/Gifu）→同梱 Resources
    func dataFileCandidates(name: String, ext: String) -> [URL]
    /// 同梱資源の URL（無ければ nil）。subdirectory は同梱内の
    /// 小フォルダ（"layouts"／"code-tables"。nil は Resources 直下）
    func bundledURL(name: String, ext: String, subdirectory: String?) -> URL?
    /// コード表の探索フォルダを優先順に返す（利用者の
    /// Application Support/Utakaze/code-tables。引数のフォルダと
    /// 設定で追加するフォルダは呼び出し側が前に積む）
    func codeTableDirectories() -> [URL]
    /// 配列 JSON の利用者フォルダ（Application Support/Utakaze/layouts）
    var userLayoutsDirectory: URL { get }
    /// 配列 JSON の同梱フォルダ（同梱 Resources/layouts）
    var bundledLayoutsDirectory: URL? { get }
    /// 利用者データの既定フォルダ（my.rule／user-dictionary.txt の親。
    /// Application Support/Utakaze）
    var userDataDirectory: URL { get }
}

/// 標準のロケータ（現行 macOS の置き場所の作法そのまま）
final class StandardResourceLocator: ResourceLocating {
    func dataFileCandidates(name: String, ext: String) -> [URL] {
        var urls: [URL] = []
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory,
                                                     in: .userDomainMask).first {
            urls.append(appSupport.appendingPathComponent("Gifu/\(name).\(ext)"))
        }
        if let res = Bundle.main.url(forResource: name, withExtension: ext) {
            urls.append(res)
        }
        return urls
    }

    func bundledURL(name: String, ext: String, subdirectory: String?) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext, subdirectory: subdirectory)
    }

    func codeTableDirectories() -> [URL] {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                                     in: .userDomainMask).first else {
            return []
        }
        return [support.appendingPathComponent("Utakaze/code-tables")]
    }

    var userLayoutsDirectory: URL {
        // SettingsModel.defaultUserLayoutsDir の従来の作法（Application
        // Support が取れない時はホーム直下から組み立てる）
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("Utakaze/layouts")
    }

    var bundledLayoutsDirectory: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("layouts")
    }

    var userDataDirectory: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Utakaze")
    }
}

/// 共通部が使うロケータの差し込み口（KeyboardKind.detector と同じ
/// 作法）。殻は起動時に自前の実装へ差し替えられる。差し替えが無い
/// 間は標準ロケータが効く（＝macOS での従来挙動）
enum ResourceLocators {
    static var current: ResourceLocating = StandardResourceLocator()
}
