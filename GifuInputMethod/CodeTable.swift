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

    /// ひらがな1文字が属する五十音の行（詩風0.3e、スタック23）。
    /// 戻り値は行の代表かな（あ・か・さ・た・な・は・ま・や・ら・わ）。
    /// 濁音・半濁音は清音の行に入れる（TUT では清濁が同じ第1打鍵キーに
    /// 同居するため）。っ はた行、ゎ・ゐ・ゑ はわ行。ん は行に属さない
    /// 独立のかなとして "ん" を返す。ひらがな以外・対象外は nil
    static func gojuonGroup(of ch: Character) -> String? {
        switch ch {
        case "あ", "い", "う", "え", "お", "ぁ", "ぃ", "ぅ", "ぇ", "ぉ": return "あ"
        case "か", "き", "く", "け", "こ", "が", "ぎ", "ぐ", "げ", "ご": return "か"
        case "さ", "し", "す", "せ", "そ", "ざ", "じ", "ず", "ぜ", "ぞ": return "さ"
        case "た", "ち", "つ", "て", "と", "だ", "ぢ", "づ", "で", "ど", "っ": return "た"
        case "な", "に", "ぬ", "ね", "の": return "な"
        case "は", "ひ", "ふ", "へ", "ほ", "ば", "び", "ぶ", "べ", "ぼ",
             "ぱ", "ぴ", "ぷ", "ぺ", "ぽ": return "は"
        case "ま", "み", "む", "め", "も": return "ま"
        case "や", "ゆ", "よ", "ゃ", "ゅ", "ょ": return "や"
        case "ら", "り", "る", "れ", "ろ": return "ら"
        case "わ", "ゐ", "ゑ", "を", "ゎ": return "わ"
        case "ん": return "ん"
        default: return nil
        }
    }

    /// 五十音の並び順（セルの行ラベルの連結順）
    private static let gojuonOrder = ["あ", "か", "さ", "た", "な", "は", "ま", "や", "ら", "わ", "ん"]

    /// 第1ストロークの面（打鍵列が空のアイドル時に出す面。詩風0.3d）。
    /// ガイド面 JSON にルート面は無いので、通常の導出と同じ流儀で
    /// トライから組み立てる。ただし段（キー順の10キーずつ）のうち、
    /// ひらがなの割当を持つキーを1つも含まない段は詰めて出さない。
    /// 「ひらがなの割当」は、そのキーを第1打鍵とするエントリ（2打鍵
    /// 以上）の出力に含まれるひらがな（U+3041〜U+3096）で判定する。
    /// 実物の TUT では Q 段（qwertyuiop）と A 段（asdfghjkl;）だけが
    /// 残り、数字段と Z 段が落ちる
    ///
    /// セルの中身（詩風0.3e、スタック23）：ひらがなの割当を持つキー
    /// には、そのキーが率いる五十音の行を「か行」の形（調パネルの
    /// 子音キーのラベルと同じ表記）で出す。0.3d は「▸」だけで、どの
    /// 行に繋がるかが面から読めなかった（mini 実機確認の指摘）。
    /// 複数の行にまたがるキーは「な行・ん」のように「・」でつないで
    /// 全部出す（実物の TUT では F がな行＋ん。他の9キーは1行だけ）。
    /// ひらがなの無いキーは従来どおり：そのキーで確定する文字／続きが
    /// ある印（▸）／空白
    ///
    /// セルの色分けは調パネルと同じ分類の延長（詩風0.3d）：第1打鍵
    /// キーのひらがなの組が母音（あ・い・う・え・お）を全て含めば
    /// 母音（.vowel）、それ以外のひらがながあれば清音行（.seion）、
    /// 無ければ分類なし（.plain）。色そのものは FaceWindow の
    /// パレットが解決する
    func firstStrokeFace() -> (title: String, cells: [String], keyOrder: [Character],
                               rowCounts: [Int], styles: [FaceCellStyle])? {
        let order = Self.guideKeyOrder
        // 第1打鍵キー → そのキーから始まるエントリの出力に含まれる
        // ひらがなの集合
        var kanaByKey: [Character: Set<Character>] = [:]
        for (seq, out) in entries {
            guard let first = seq.first else { continue }
            for ch in out {
                if let scalar = ch.unicodeScalars.first,
                   (0x3041...0x3096).contains(scalar.value) {
                    kanaByKey[first, default: []].insert(ch)
                }
            }
        }
        let vowels: Set<Character> = ["あ", "い", "う", "え", "お"]
        var cells: [String] = []
        var keys: [Character] = []
        var styles: [FaceCellStyle] = []
        var rowCounts: [Int] = []
        for rowStart in stride(from: 0, to: order.count, by: 10) {
            let rowKeys = Array(order[rowStart..<min(rowStart + 10, order.count)])
            guard rowKeys.contains(where: { !(kanaByKey[$0] ?? []).isEmpty }) else { continue }
            for key in rowKeys {
                let kana = kanaByKey[key] ?? []
                // 五十音の行ラベル（スタック23）。行は五十音順に
                // 並べ、行に属さない ん は「ん」のまま末尾に置く。
                // 行に振れないひらがな（ゔ・ゕ・ゖ等）しか無いキーは
                // ラベルが空になるので、従来の導出に落とす
                let groups = Set(kana.compactMap { Self.gojuonGroup(of: $0) })
                let label = Self.gojuonOrder.filter { groups.contains($0) }
                    .map { $0 == "ん" ? "ん" : $0 + "行" }
                    .joined(separator: "・")
                if !label.isEmpty {
                    cells.append(label)
                } else {
                    switch stroke(String(key)) {
                    case .entry(let out): cells.append(out)
                    case .prefix: cells.append("▸")
                    case .dead: cells.append("")
                    }
                }
                keys.append(key)
                if kana.isSuperset(of: vowels) {
                    styles.append(.vowel)
                } else if !kana.isEmpty {
                    styles.append(.seion)
                } else {
                    styles.append(.plain)
                }
            }
            rowCounts.append(rowKeys.count)
        }
        guard !cells.isEmpty else { return nil }
        return (displayName, cells, keys, rowCounts, styles)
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
