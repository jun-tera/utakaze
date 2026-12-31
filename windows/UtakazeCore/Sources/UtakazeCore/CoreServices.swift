import Foundation

// 共通部の中にある ModelServices の実装（詩風・窓 移植の第4段）。
//
// 設計（PORTING-DESIGN.md 2.3）では「ModelServices の実装ごと
// 共通側へ移し、殻からモデルへ渡すのはリソースロケータと診断ログの
// 出力先だけに絞る」としてあり、第2段では読み込み口の解決までで
// 止まっていた。このファイルがその実装で、C の口（CApi.swift）の
// 裏側として使う。macOS 本体（GifuInputController）は従来どおり
// 自前の ModelServices 実装を持ち、挙動は変えていない（特殊鍵盤の
// 表だけは SpecialLayouts として正本を一本化した）。
//
// 中身は本体の実装の写し：辞書と派生データ（読みの反転表・
// 全候補・属性表・部首名）の保持、キー配置（30／40キー）の追随、
// 記号の全角変換（位置ベース→文字ベースの順序と、
// angleSymbolConvert の効かせ方まで同じ）。
// 本体との違いは2点だけ：
//   * 設定の読み先が UserDefaults 直通ではなく SettingsStore
//     （差し込み口。C の口では殻のコールバックへつながる）
//   * 診断ログは出力先をクロージャで受け取る（C の口では殻の
//     コールバックへつながる）

final class CoreServices: ModelServices {

    private let store: SettingsStore
    private let diagLogHandler: (String) -> Void

    init(store: SettingsStore = SettingsStores.current,
         diagLog: @escaping (String) -> Void = { _ in }) {
        self.store = store
        self.diagLogHandler = diagLog
    }

    // MARK: - キー配置と辞書（本体の静的資産の写し）

    /// 30キー版のキー順（数字段なし）。面のセル位置はこの順序で決まる
    static let keyOrder30: [Character] = Array("qwertyuiopasdfghjkl;zxcvbnm,./")
    /// 40キー版のキー順（数字段を先頭に足す）
    static let keyOrder40: [Character] = Array("1234567890qwertyuiopasdfghjkl;zxcvbnm,./")

    /// 現在のキー配置（"30"／"40"）。設定の追随は syncKeyLayout() で行う
    private(set) var keyLayout: String = "30"
    private var dictionaryName: String { keyLayout == "40" ? "dictionary-40" : "dictionary" }

    private var dictionary: [String: [(Int, String, String)]] = [:]
    private var readingsByKanji: [String: Set<String>] = [:]
    private var allEntriesCache: [(Int, String, String)] = []
    private var loaded = false

    // 部首・部品の属性表と部首名の表（部品絞り込み用）。プロセス内で
    // 一度だけ読み込む（本体と同じく static に持つ）
    private static let attributes = GifuDictionary.loadAttributes()
    private static let radicalNames: [String: Set<Int>] = GifuDictionary.loadRadicalNames()
    private static let radicalReps: [Int: String] = GifuDictionary.radicalRepresentatives

    /// 辞書とその派生データを、現在の keyLayout の辞書ファイルで読み直す
    private func reloadDictionary() {
        dictionary = GifuDictionary.load(dictionaryName: dictionaryName)
        var map: [String: Set<String>] = [:]
        for (reading, entries) in dictionary {
            for entry in entries {
                map[entry.2, default: []].insert(reading)
            }
        }
        readingsByKanji = map
        var seen = Set<String>()
        var result: [(Int, String, String)] = []
        for entries in dictionary.values {
            for e in entries {
                if seen.insert("\(e.0)/\(e.1)/\(e.2)").inserted { result.append(e) }
            }
        }
        allEntriesCache = result
        loaded = true
    }

    private func ensureLoaded() {
        if !loaded { reloadDictionary() }
    }

    /// オプション keyLayout の選択にキー配置を合わせる。本体は
    /// 「素の状態の打鍵」でだけ切り替えるため、ここも呼び出し側
    /// （C の口）がモデルの isIdle を見て呼ぶ前提で、単に設定と
    /// 食い違う時だけ読み直す
    func syncKeyLayout() {
        let want = store.string(forKey: SettingsModel.keyKeyLayout) == "40" ? "40" : "30"
        if want != keyLayout {
            keyLayout = want
            reloadDictionary()
        } else if !loaded {
            reloadDictionary()
        }
    }

    /// 現在のキー配置のキー順（辞書の面用）
    var keyOrder: [Character] {
        keyLayout == "40" ? Self.keyOrder40 : Self.keyOrder30
    }

    var keyOrder30: [Character] {
        Self.keyOrder30
    }

    // MARK: - ModelServices

    func entries(for reading: String) -> [(Int, String, String)]? {
        ensureLoaded()
        return dictionary[reading]
    }

    var allEntries: [(Int, String, String)] {
        ensureLoaded()
        return allEntriesCache
    }

    func readings(for kanji: String) -> Set<String>? {
        ensureLoaded()
        return readingsByKanji[kanji]
    }

    func resolveComponent(_ kana: String) -> ComponentFilter? {
        ensureLoaded()
        return GifuDictionary.resolveComponentTerm(kana, readingsByKanji: readingsByKanji,
                                                   radicals: Self.attributes.radicals,
                                                   components: Self.attributes.components,
                                                   radicalNames: Self.radicalNames,
                                                   radicalReps: Self.radicalReps)
    }

    func matches(_ ch: String, filter: ComponentFilter) -> Bool {
        GifuDictionary.matches(ch, filter: filter,
                               radicals: Self.attributes.radicals,
                               components: Self.attributes.components)
    }

    func buildFaces(entries: [(Int, String, String)]) -> [[String]] {
        let maxFace = entries.map { $0.0 }.max() ?? 0
        var result = [[String]](repeating: [String](repeating: "", count: keyOrder.count), count: maxFace + 1)
        for (face, key, kanji) in entries {
            if let pos = keyOrder.firstIndex(of: Character(key)) {
                result[face][pos] = kanji
            }
        }
        return result
    }

    func specialFaces(kind: String) -> (title: String, faces: [[String]], keyOrders: [[Character]])? {
        SpecialLayouts.faces(kind: kind, keyOrder30: Self.keyOrder30)
    }

    // MARK: - 記号の全角変換（本体の実装の写し）

    // 記号位置以外の文字が来た時のフォールバック表（本体の
    // symbolMap／bracketMap と同じ内容）
    private static let symbolMap: [String: String] = [
        ",": "、", ".": "。", "!": "！", "?": "？", ":": "：", ";": "；", "/": "・",
        "<": "・", ">": "…",
    ]
    private static let bracketMap: [String: String] = [
        "[": "「", "]": "」", "{": "『", "}": "』", "(": "（", ")": "）",
    ]

    /// angleSymbolConvert（未設定時は有効）が > < の変換を止めているか
    private var angleSymbolConvertOn: Bool {
        store.object(forKey: "angleSymbolConvert") == nil
            || store.bool(forKey: "angleSymbolConvert")
    }

    func fullwidthSymbol(position: KeyPosition, shift: Bool, char: String) -> String? {
        let kind = KeyboardKind.effective(in: store)
        if let s = SymbolKeys.fullwidth(kind: kind, position: position, shift: shift) {
            // Shift+, （＝「<」）と Shift+. （＝「>」）だけは、
            // オプション angleSymbolConvert で変換を止められる
            if (position == .comma || position == .period) && shift {
                if !angleSymbolConvertOn { return nil }
            }
            return s
        }
        if SymbolKeys.isSymbolPosition(position) { return nil }
        // 記号位置以外は文字ベースの小さい表へ落とす
        if char == "<" || char == ">" {
            return angleSymbolConvertOn ? Self.symbolMap[char] : nil
        }
        return Self.symbolMap[char] ?? Self.bracketMap[char]
    }

    func diagLog(_ text: String) {
        diagLogHandler(text)
    }
}
