import Foundation

// 設定画面（スタック20）の、画面に依存しない側の部品。
//
// UserDefaults のキーの読み書きと、配列リストの構築・分類だけを担う。
// ウィンドウ（SettingsWindow.swift）はこの部品越しに読み書きするので、
// ここは Foundation だけで単体テストできる（tests-settings）。
//
// 決定（SETTINGS-WINDOW-DESIGN.md 3節・4節、2026-12-24 本人決定）：
// 利用者は「配列」を選ぶだけで、エンジンは配列の種別から自動で決まる。
// 画面に「エンジン」という言葉は出さない。選択肢は確定モデルで
// 切り替わる：純風＝ローマ字／調／花／TK-Code／利用者 JSON、
// 儘風＝ローマ字系／T-Code／TUT。

/// 配列リストの1行分
struct LayoutChoice {
    /// 選択の識別子（select／selectedChoiceID の対応づけに使う）
    var id: String
    /// 一覧に出す名前
    var title: String
    /// 選べない理由や注記（選べる場合は nil のことが多い）
    var detail: String?
    /// 選べるかどうか
    var enabled: Bool
}

final class SettingsModel {
    // MARK: - UserDefaults のキー（既存の同期経路が読むもの）

    static let keyDeterminationModel = "determinationModel"   // "mamakaze" の時だけ儘風
    static let keyKanaEngine = "kanaEngine"                   // "romaji"／"shirabe"／"json"
    static let keyKanaLayout = "kanaLayout"                   // JSON 配列名（拡張子なし）
    static let keyKeyLayout = "keyLayout"                     // "30"／"40"
    static let keyShirabePanel = "shirabePanel"
    static let keyPanelVisible = "panelVisible"               // パネル全体の表示（未設定時は true）
    static let keyPanelLayout = "panelLayout"                 // "square"＝正方形、それ以外＝ずらし
    static let keyAzikEnabled = "mamakaze.azikEnabled"
    static let keyRuleFilePath = "mamakazeRuleFilePath"
    static let keyUserDictionaryPath = "mamakazeUserDictionaryPath"
    static let keyCodeTable = "mamakaze.codeTable"            // "tcode"／"tut"／未設定

    let defaults: UserDefaults
    /// 利用者 JSON の置き場所（~/Library/Application Support/Utakaze/layouts/）
    let userLayoutsDir: URL
    /// 同梱 JSON の置き場所（バンドルの Resources/layouts/）
    let bundledLayoutsDir: URL?
    /// コード表データが見つかるかの判定（CodeTable の探索と同じ口を
    /// 本体側が差し込む。テストではスタブを差す）
    var codeTableAvailable: (String) -> Bool = { _ in false }

    init(defaults: UserDefaults = .standard,
         userLayoutsDir: URL = SettingsModel.defaultUserLayoutsDir(),
         bundledLayoutsDir: URL? = SettingsModel.defaultBundledLayoutsDir()) {
        self.defaults = defaults
        self.userLayoutsDir = userLayoutsDir
        self.bundledLayoutsDir = bundledLayoutsDir
    }

    static func defaultUserLayoutsDir() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("Utakaze/layouts")
    }

    static func defaultBundledLayoutsDir(bundle: Bundle = .main) -> URL? {
        bundle.resourceURL?.appendingPathComponent("layouts")
    }

    // MARK: - 確定モデル

    /// いま儘風モデルかどうか
    var isMamakaze: Bool {
        defaults.string(forKey: Self.keyDeterminationModel) == "mamakaze"
    }

    /// 確定モデルの切り替え（純風に戻す時はキーを消す。既存の作法）
    func setMamakaze(_ on: Bool) {
        if on {
            defaults.set("mamakaze", forKey: Self.keyDeterminationModel)
        } else {
            defaults.removeObject(forKey: Self.keyDeterminationModel)
        }
    }

    // MARK: - 配列リスト

    /// 確定モデルに応じた配列の選択肢
    func layoutChoices() -> [LayoutChoice] {
        isMamakaze ? mamakazeChoices() : junpuChoices()
    }

    private func junpuChoices() -> [LayoutChoice] {
        var choices: [LayoutChoice] = [
            LayoutChoice(id: "romaji", title: "ローマ字入力", detail: "内蔵", enabled: true),
            LayoutChoice(id: "shirabe", title: "調（しらべ）", detail: "内蔵", enabled: true),
        ]
        // 同梱 JSON（花・TK-Code 等）と利用者 JSON を、名前で重複を
        // 除いて並べる（利用者側が同梱より優先＝load(named:) の作法）
        var seen = Set<String>()
        for entry in jsonLayouts() {
            guard seen.insert(entry.name).inserted else { continue }
            choices.append(entry.choice)
        }
        // TK-Code は同梱予定の名前として、データがまだ無い間も
        // 理由つきで一覧に出す（設計メモ3節：読み込めなかった配列は
        // 一覧に出したうえで、選べない理由を添える）
        if !seen.contains("tk-code") {
            choices.append(LayoutChoice(
                id: "json:tk-code", title: "TK-Code",
                detail: "データ未同梱（転記作業中）", enabled: false))
        }
        return choices
    }

    private func mamakazeChoices() -> [LayoutChoice] {
        var choices: [LayoutChoice] = [
            LayoutChoice(id: "romaji-rules", title: "ローマ字入力",
                         detail: "内蔵ローマ字＋規則ファイル", enabled: true),
        ]
        for (name, title) in [("tcode", "T-Code"), ("tut", "TUT-Code")] {
            if codeTableAvailable(name) {
                choices.append(LayoutChoice(id: "code:\(name)", title: title,
                                            detail: "コード表", enabled: true))
            } else {
                choices.append(LayoutChoice(id: "code:\(name)", title: title,
                                            detail: "データが見つかりません", enabled: false))
            }
        }
        return choices
    }

    /// JSON 配列1件分の読み取り結果
    private struct JsonLayoutEntry {
        var name: String        // ファイル名（拡張子なし）＝ kanaLayout の値
        var choice: LayoutChoice
    }

    /// 利用者フォルダ→同梱フォルダの順に JSON を列挙し分類する
    private func jsonLayouts() -> [JsonLayoutEntry] {
        var entries: [JsonLayoutEntry] = []
        for dir in [userLayoutsDir, bundledLayoutsDir].compactMap({ $0 }) {
            let files = (try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil)) ?? []
            for url in files.filter({ $0.pathExtension == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = url.deletingPathExtension().lastPathComponent
                entries.append(JsonLayoutEntry(name: name, choice: classify(url: url, name: name)))
            }
        }
        return entries
    }

    /// JSON の format と engine.type を読んで選択肢にする。
    /// JsonLayoutEngine が駆動できるのは prefix-face と romaji-table の
    /// 2種だけ（LAYOUT-JSON-DESIGN.md）。それ以外は理由つきで選べない
    /// （未決事項3への既定：出して選べない理由を添える）
    private func classify(url: URL, name: String) -> LayoutChoice {
        let id = "json:\(name)"
        guard let data = try? Data(contentsOf: url),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (root["format"] as? String) == "utakaze.kana-layout"
        else {
            return LayoutChoice(id: id, title: name,
                                detail: "読み込めませんでした", enabled: false)
        }
        let title = (root["name"] as? String) ?? name
        let engineType = (root["engine"] as? [String: Any])?["type"] as? String
        switch engineType {
        case "prefix-face":
            return LayoutChoice(id: id, title: title, detail: "面型の配列", enabled: true)
        case "romaji-table":
            return LayoutChoice(id: id, title: title, detail: "ローマ字表型の配列", enabled: true)
        case "chord-face":
            return LayoutChoice(id: id, title: title,
                                detail: "同時打鍵型はまだ扱えません", enabled: false)
        case "state-machine":
            return LayoutChoice(id: id, title: title,
                                detail: "この種別は専用エンジンが必要です", enabled: false)
        default:
            return LayoutChoice(id: id, title: title,
                                detail: "種別が分かりません", enabled: false)
        }
    }

    // MARK: - 選択の読み書き

    /// いま選ばれている配列の識別子
    func selectedChoiceID() -> String {
        if isMamakaze {
            if let code = defaults.string(forKey: Self.keyCodeTable), !code.isEmpty {
                return "code:\(code)"
            }
            return "romaji-rules"
        }
        switch defaults.string(forKey: Self.keyKanaEngine) {
        case "shirabe":
            return "shirabe"
        case "json":
            return "json:\(defaults.string(forKey: Self.keyKanaLayout) ?? "hana")"
        default:
            return "romaji"
        }
    }

    /// 配列を選ぶ（UserDefaults への書き込みだけ。反映は既存の
    /// 同期経路＝JunpuModel.syncEngineKind／MamakazeModel の activate
    /// 同期が次の打鍵で行う）
    func select(choiceID: String) {
        if isMamakaze {
            if choiceID.hasPrefix("code:") {
                defaults.set(String(choiceID.dropFirst("code:".count)),
                             forKey: Self.keyCodeTable)
            } else {
                defaults.removeObject(forKey: Self.keyCodeTable)
            }
            return
        }
        if choiceID == "shirabe" {
            defaults.set("shirabe", forKey: Self.keyKanaEngine)
        } else if choiceID.hasPrefix("json:") {
            defaults.set("json", forKey: Self.keyKanaEngine)
            defaults.set(String(choiceID.dropFirst("json:".count)),
                         forKey: Self.keyKanaLayout)
        } else {
            defaults.set("romaji", forKey: Self.keyKanaEngine)
        }
    }

    // MARK: - その他の項目

    var keyLayout: String {
        get { defaults.string(forKey: Self.keyKeyLayout) == "40" ? "40" : "30" }
        set { defaults.set(newValue, forKey: Self.keyKeyLayout) }
    }

    var shirabePanel: Bool {
        get { defaults.bool(forKey: Self.keyShirabePanel) }
        set { defaults.set(newValue, forKey: Self.keyShirabePanel) }
    }

    /// パネル全体の表示マスタースイッチ（未設定時は true＝表示する。
    /// bool(forKey:) の素読みでは未設定と false の区別がつかないため、
    /// object の有無で判定する。本体の入力メニューの「パネルを表示」と同じキー）
    var panelVisible: Bool {
        get { Self.panelVisible(in: defaults) }
        set { defaults.set(newValue, forKey: Self.keyPanelVisible) }
    }

    /// panelVisible の読み取り（未設定時は true）
    static func panelVisible(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: keyPanelVisible) == nil || defaults.bool(forKey: keyPanelVisible)
    }

    /// パネル表示のゲート判定（本体 render の条件の正本、純関数）。
    /// マスター（panelVisible）がオフなら、面も調パネルも出さない。
    /// オンなら面が優先し、面が無い時だけ調パネルを出す。調パネルは
    /// shirabePanel との AND で、そちらはモデル側の panelRequest が
    /// 既に織り込んでいる（panelRequested はその結果を受け取る）
    static func panelGate(panelVisible: Bool, faceRequested: Bool, panelRequested: Bool)
        -> (showFace: Bool, showPanel: Bool) {
        guard panelVisible else { return (false, false) }
        if faceRequested { return (true, false) }
        return (false, panelRequested)
    }

    /// パネル配置が正方形かどうか（"square" の時だけ正方形）
    var panelIsSquare: Bool {
        get { defaults.string(forKey: Self.keyPanelLayout) == "square" }
        set { defaults.set(newValue ? "square" : "staggered", forKey: Self.keyPanelLayout) }
    }

    var azikEnabled: Bool {
        get { defaults.bool(forKey: Self.keyAzikEnabled) }
        set { defaults.set(newValue, forKey: Self.keyAzikEnabled) }
    }

    var ruleFilePath: String? {
        get { defaults.string(forKey: Self.keyRuleFilePath) }
        set {
            if let newValue { defaults.set(newValue, forKey: Self.keyRuleFilePath) }
            else { defaults.removeObject(forKey: Self.keyRuleFilePath) }
        }
    }

    var userDictionaryPath: String? {
        get { defaults.string(forKey: Self.keyUserDictionaryPath) }
        set {
            if let newValue { defaults.set(newValue, forKey: Self.keyUserDictionaryPath) }
            else { defaults.removeObject(forKey: Self.keyUserDictionaryPath) }
        }
    }
}
