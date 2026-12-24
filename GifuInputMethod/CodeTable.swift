import Foundation

// コード表（T-Code／TUT）のデータ層（スタック21）。
// 設計は ime/CODE-TABLE-DESIGN.md。
//
// コード表は通常のローマ字規則とは別の辞書に持ち、コードモードの
// 間だけ引く（MamakazeEngine が実行を担う）。このファイルは
// データの読み込みと引き当て、ガイド面の材料の用意だけを行う。
//
// データファイルは2つで1組：
//   * <名前>.rule：実行用の表。my.rule と同じ CSV 形式
//     （「打鍵列,出力,,」）で、解読（EUC-JP／UTF-8）も同じ流儀。
//     1打鍵のキーは別表（記号表）として分離する（TUT の原表で
//     Space の一覧から選ぶ表。本体は2打鍵以上）
//   * <名前>.json：ガイド面用の表示データ（配列 JSON 形式。
//     engine.type は state-machine で、実行はこのファイルでは担わない）
//
// データの出自は tc2（GPL v2 以降）で、ファイル自体は MIT の
// コードツリーには置かない。探索順は設計メモ4節

final class CodeTable {

    /// 表の識別名（"tcode"／"tut"。ファイル名の stem）
    let name: String
    /// 表示名（ガイド面の見出しや未確定表示に使う）
    let displayName: String

    /// 本体（2打鍵以上）：打鍵列 → 出力文字列
    private(set) var entries: [String: String] = [:]
    /// 別表（1打鍵）：キー → 出力文字列
    private(set) var annex: [String: String] = [:]
    /// 本体の打鍵列の接頭辞の集合（トライ引き用）
    private var prefixes: Set<String> = []

    /// ガイド面のキー順（40キー。コード表は40キーの表）
    static let guideKeyOrder: [Character] = Array("1234567890qwertyuiopasdfghjkl;zxcvbnm,./")

    /// ガイド面（JSON 由来）：面 ID →（見出し, キー → セル表示）
    private var guideFaces: [String: (title: String, cells: [Character: String])] = [:]

    enum StrokeResult: Equatable {
        case entry(String)   // 打鍵列が完成した
        case prefix          // 続きがある（待つ）
        case dead            // 行き止まり
    }

    /// 打鍵列を引く
    func stroke(_ strokes: String) -> StrokeResult {
        if let out = entries[strokes] { return .entry(out) }
        if prefixes.contains(strokes) { return .prefix }
        return .dead
    }

    // MARK: - ガイド面

    /// 打鍵列（1打鍵以上）に対するガイド面。見出し・セル・キー順を返す。
    /// JSON に面があればそれを使い、無ければトライから導出する
    func guideFace(forStrokes strokes: String) -> (title: String, cells: [String], keyOrder: [Character])? {
        guard !strokes.isEmpty else { return nil }
        let order = Self.guideKeyOrder
        let faceID = "f-" + strokes.map { String($0).uppercased() }.joined(separator: "-")
        if let face = guideFaces[faceID] {
            let cells = order.map { face.cells[$0] ?? "" }
            return (face.title, cells, order)
        }
        // 導出：そのキーを押したら確定する文字／続きがある印／空白
        var any = false
        let cells = order.map { key -> String in
            switch stroke(strokes + String(key)) {
            case .entry(let out): any = true; return out
            case .prefix: any = true; return "▸"
            case .dead: return ""
            }
        }
        guard any else { return nil }
        return (displayName + "：" + strokes, cells, order)
    }

    /// 別表の面（無ければ nil）
    func annexFace() -> (title: String, cells: [String], keyOrder: [Character])? {
        guard !annex.isEmpty else { return nil }
        let order = Self.guideKeyOrder
        return (displayName + " 別表", order.map { annex[String($0)] ?? "" }, order)
    }

    // MARK: - 読み込み

    /// テキスト（.rule 形式）から組み立てる。ガイド面は別に読む
    init?(name: String, ruleText: String) {
        self.name = name
        self.displayName = name == "tcode" ? "T-Code" : name.uppercased()
        for rawLine in ruleText.components(separatedBy: "\n") {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            if line.isEmpty || line.hasPrefix("#") { continue }
            let f = line.components(separatedBy: ",")
                .map { $0.replacingOccurrences(of: "&comma;", with: ",") }
            guard f.count >= 2, !f[0].isEmpty, !f[1].isEmpty else { continue }
            if f[0].count == 1 {
                annex[f[0]] = f[1]   // 1打鍵は別表（記号表）
            } else {
                entries[f[0]] = f[1]
            }
        }
        guard !entries.isEmpty else { return nil }
        for key in entries.keys {
            var p = ""
            for ch in key.dropLast() {
                p.append(ch)
                prefixes.insert(p)
            }
        }
    }

    /// ガイド面 JSON（配列 JSON 形式）を読み込む。失敗しても本体は
    /// 使える（ガイドはトライ導出に落ちる）ので、戻り値は成否だけ
    @discardableResult
    func loadGuide(data: Data) -> Bool {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let faces = root["faces"] as? [[String: Any]],
              let assign = root["assign"] as? [String: [String: Any]] else { return false }
        var loaded: [String: (title: String, cells: [Character: String])] = [:]
        for face in faces {
            guard let id = face["id"] as? String,
                  let cellsRaw = assign[id] else { continue }
            var cells: [Character: String] = [:]
            for (keyName, value) in cellsRaw {
                guard let key = Self.character(forKeyName: keyName),
                      let v = value as? [String: Any] else { continue }
                if let out = v["out"] as? String {
                    cells[key] = out
                } else if (v["action"] as? String) == "shift" {
                    cells[key] = "▸"   // 続きの面がある印
                }
            }
            loaded[id] = (face["name"] as? String ?? id, cells)
        }
        guard !loaded.isEmpty else { return false }
        guideFaces = loaded
        return true
    }

    /// JSON のキー名（"Q"／"Semicolon" 等）を打鍵文字へ直す
    private static func character(forKeyName name: String) -> Character? {
        switch name {
        case "Semicolon": return ";"
        case "Comma": return ","
        case "Period": return "."
        case "Slash": return "/"
        default:
            guard name.count == 1, let ch = name.first else { return nil }
            return Character(String(ch).lowercased())
        }
    }

    /// 名前でコード表を探して読み込む。探索順は設計メモ4節：
    /// 引数のフォルダ → UserDefaults mamakaze.codeTableDir →
    /// ~/Library/Application Support/Utakaze/code-tables/ → バンドル
    static func load(name: String, directory: String? = nil) -> CodeTable? {
        var dirs: [URL] = []
        let fm = FileManager.default
        if let directory = directory {
            dirs.append(URL(fileURLWithPath: directory))
        }
        if let d = UserDefaults.standard.string(forKey: "mamakaze.codeTableDir"), !d.isEmpty {
            dirs.append(URL(fileURLWithPath: d))
        }
        if let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            dirs.append(support.appendingPathComponent("Utakaze/code-tables"))
        }
        for dir in dirs {
            if let table = loadFrom(dir: dir, name: name) { return table }
        }
        // バンドル（0.3 の組み立て時に GPL データとして同梱される分）
        if let url = Bundle.main.url(forResource: name, withExtension: "rule", subdirectory: "code-tables")
            ?? Bundle.main.url(forResource: name, withExtension: "rule") {
            return loadFrom(dir: url.deletingLastPathComponent(), name: name)
        }
        return nil
    }

    /// その名前のコード表データ（.rule）が探索先のどこかにあるか。
    /// 設定画面の配列リストで「データが見つかりません」を出す判定に使う
    static func dataAvailable(name: String) -> Bool {
        let fm = FileManager.default
        var dirs: [URL] = []
        if let d = UserDefaults.standard.string(forKey: "mamakaze.codeTableDir"), !d.isEmpty {
            dirs.append(URL(fileURLWithPath: d))
        }
        if let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            dirs.append(support.appendingPathComponent("Utakaze/code-tables"))
        }
        if dirs.contains(where: { fm.fileExists(atPath: $0.appendingPathComponent(name + ".rule").path) }) {
            return true
        }
        return Bundle.main.url(forResource: name, withExtension: "rule", subdirectory: "code-tables") != nil
            || Bundle.main.url(forResource: name, withExtension: "rule") != nil
    }

    private static func loadFrom(dir: URL, name: String) -> CodeTable? {
        let ruleURL = dir.appendingPathComponent(name + ".rule")
        guard let data = try? Data(contentsOf: ruleURL),
              let text = MamakazeEngine.decodeRuleText(data),
              let table = CodeTable(name: name, ruleText: text) else { return nil }
        if let jsonData = try? Data(contentsOf: dir.appendingPathComponent(name + ".json")) {
            table.loadGuide(data: jsonData)
        }
        return table
    }
}
