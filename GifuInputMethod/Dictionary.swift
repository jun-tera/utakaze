import Foundation

/// 部品フィルタ（v0.31）。「/」で指定する絞り込み1件分。
/// components のいずれかを含む字、radicals のいずれかに当たる字、
/// および components に挙がった字そのものが通る（GifuDictionary.matches）
struct ComponentFilter {
    var components: Set<String> = []   // 部品の字（部品形のまま）
    var radicals: Set<Int> = []        // 部首番号
    var label: String = ""             // 表示用（当たった部品を標準字寄りで並べたもの）
}

// 辞書ローダー（v0.9〜）。
// 正本は TSV（1行＝1字：char \t face(1始まり) \t key \t readings(カンマ区切り) \t note）。
// 読み込み時に「読み → [(面0始まり, キー, 字)]」へ反転して保持する。
// 読みは正規化する：カタカナ→ひらがな、末尾の「-」（送り仮名幹の印）を除去、
// ひらがなと長音符以外を含む読み（数字・英字など）は採用しない。
// 同じ（読み, 面, キー）の重複は先勝ち（辞書 v5 は正規化読みで重複なしが前提）。
//
// 辞書ファイルの探索順：
//   1. ~/Library/Application Support/Gifu/<辞書名>.tsv（差し替え用。置けば再ビルドなしで優先される）
//   2. バンドル Resources/<辞書名>.tsv（同梱の正本）
// 辞書名は通常 "dictionary"（30キー版）。40キー版（v0.34／詩風0.2）は
// "dictionary-40" で、差し替え用も Gifu/dictionary-40.tsv を対で見る
enum GifuDictionary {

    static func load(dictionaryName: String = "dictionary") -> [String: [(Int, String, String)]] {
        for url in candidateURLs(dictionaryName: dictionaryName) {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                var dict = parse(text)
                if !dict.isEmpty {
                    mergeExtraReadings(into: &dict)
                    return dict
                }
            }
        }
        return [:]
    }

    /// 追加読み補遺（extra-readings.tsv）を重ねる（v0.17）。
    /// 連濁形（事=ごと）・促音形（学=がっ）など、辞書形に無い「複合語の中での読み」を
    /// 足すためのファイル。字のスロットは辞書本体のまま動かさない。
    /// 例外配置の行だけ、面（1始まり）とキーの指定がある（4・5列目）。
    static func mergeExtraReadings(into result: inout [String: [(Int, String, String)]]) {
        var urls: [URL] = []
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            urls.append(appSupport.appendingPathComponent("Gifu/extra-readings.tsv"))
        }
        if let res = Bundle.main.url(forResource: "extra-readings", withExtension: "tsv") {
            urls.append(res)
        }
        guard let url = urls.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        var charSlot: [String: (Int, String)] = [:]
        for entries in result.values {
            for e in entries where charSlot[e.2] == nil {
                charSlot[e.2] = (e.0, e.1)
            }
        }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        for line in normalized.split(separator: "\n") {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 2 else { continue }
            let ch = String(cols[0])
            guard ch != "char", let yomi = normalize(String(cols[1])) else { continue }
            let slot: (Int, String)?
            var explicitSlot = false
            if cols.count >= 5, let face1 = Int(cols[3]), face1 >= 1 {
                slot = (face1 - 1, String(cols[4]))
                explicitSlot = true
            } else {
                slot = charSlot[ch]
            }
            guard let (face, key) = slot else { continue }
            var entries = result[yomi] ?? []
            // 「move」行（3列目が move で面・キーの明示がある行）：その字の
            // その読みの既存エントリを取り除いてから入れ直す＝マスの移動。
            // 例：日＝に を自スロット（1面 d）で出すため、泥＝に を 1面 f へ逃がす
            if explicitSlot, cols.count >= 3, String(cols[2]) == "move" {
                entries.removeAll { $0.2 == ch }
            }
            // そのマスが埋まっている、または同じ字が既にある読みには足さない
            if entries.contains(where: { $0.0 == face && $0.1 == key }) { continue }
            if entries.contains(where: { $0.2 == ch }) { continue }
            entries.append((face, key, ch))
            result[yomi] = entries
        }
    }

    /// 旧字体・異体字の一覧（仮想鍵盤で淡く色分けするために使う）。
    /// 探索順は辞書と同じ（Application Support 優先、次にバンドル同梱）。
    /// 形式：1行に1字。「#」で始まる行は注釈として読み飛ばす。
    /// 返すのは Unicode スカラ値の集合：Swift の String は正規等価で比較されるため、
    /// 文字の集合で照合すると互換漢字（例：類 U+F9D0）が正字体（類 U+985E）と
    /// 同一視され、無関係な常用字まで色分けされてしまう（v0.17b で修正）。
    static func loadVariants() -> Set<UInt32> {
        var urls: [URL] = []
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            urls.append(appSupport.appendingPathComponent("Gifu/variants.txt"))
        }
        if let res = Bundle.main.url(forResource: "variants", withExtension: "txt") {
            urls.append(res)
        }
        for url in urls {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                var set = Set<UInt32>()
                for line in text.split(separator: "\n") {
                    let t = line.trimmingCharacters(in: .whitespaces)
                    if t.isEmpty || t.hasPrefix("#") { continue }
                    for sc in t.unicodeScalars { set.insert(sc.value) }
                }
                if !set.isEmpty { return set }
            }
        }
        return []
    }

    // MARK: - 部首・部品の属性表（v0.31、RADICAL-FILTER-DESIGN）

    /// 属性表（attributes.tsv）の探索順は辞書と同じ（Application Support 優先）。
    /// 形式：char \t 部首番号（KANJIDIC2 classical。無い字は空）\t 部品（空白区切り）
    /// 部品集合は全階層の和集合（直接の部品と、その中身まで全部）。
    /// 素材は辞書研究の手順7の本番生成（GlyphWiki 変換、step7-attributes.tsv）が正本
    static func loadAttributes() -> (radicals: [String: Int], components: [String: Set<String>]) {
        for url in resourceURLs(name: "attributes", ext: "tsv") {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let parsed = parseAttributes(text)
                if !parsed.components.isEmpty { return parsed }
            }
        }
        return ([:], [:])
    }

    static func parseAttributes(_ text: String) -> (radicals: [String: Int], components: [String: Set<String>]) {
        var radicals: [String: Int] = [:]
        var components: [String: Set<String>] = [:]
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        for line in normalized.split(separator: "\n") {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 2 else { continue }
            let ch = String(cols[0])
            if ch == "char" { continue }
            if let n = Int(cols[1]) { radicals[ch] = n }
            components[ch] = cols.count >= 3
                ? Set(cols[2].split(separator: " ").map(String.init)) : []
        }
        return (radicals, components)
    }

    /// 部首名の表（radical-names.tsv、自前で作成したデータ）。
    /// 形式：部首番号 \t 名前（カンマ区切り。呼び名の揺れは別名として併記）。
    /// 返すのは 名前 → 部首番号の集合（「とり」のように複数部首に当たる名前もある）
    static func loadRadicalNames() -> [String: Set<Int>] {
        for url in resourceURLs(name: "radical-names", ext: "tsv") {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let parsed = parseRadicalNames(text)
                if !parsed.isEmpty { return parsed }
            }
        }
        return [:]
    }

    static func parseRadicalNames(_ text: String) -> [String: Set<Int>] {
        var result: [String: Set<Int>] = [:]
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        for line in normalized.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { continue }
            let cols = t.split(separator: "\t")
            guard cols.count >= 2, let n = Int(cols[0]) else { continue }
            for part in cols[1].split(separator: ",") {
                let name = part.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { result[name, default: []].insert(n) }
            }
        }
        return result
    }

    /// 部品の字形と標準字の対応（属性表の部品は GlyphWiki の字形のままの物がある）。
    /// 利用者が標準字の読みで指定した時に、部品形へ読み替えるために使う。
    /// 実測で属性表に現れた形だけを載せる（v0.31 時点：氵・釒・阝・辶・亻・罒）
    static let componentForms: [String: [String]] = [
        "水": ["氵"], "金": ["釒"], "人": ["亻"], "辵": ["辶"],
        "阜": ["阝"], "邑": ["阝"], "网": ["罒"],
    ]
    /// 表示用の読み替え（部品形 → 標準字）。対応が一意でない形（阝・辶・罒）はそのまま出す
    static let componentDisplayForms: [String: String] = [
        "氵": "水", "釒": "金", "亻": "人",
    ]

    /// 部首番号 → その部首の代表形（部品として現れる字形）。
    /// v0.32 までは属性表の統計から導出していた（部品 C を含む字の部首の
    /// 最頻値が n で、割合4割以上・3件以上の時、C を n の候補とし、
    /// 含む字が最多の物を採る）。v0.33（スタック13）で深い粒度の属性表へ
    /// 差し替えた際、統計が崩れて代表形81件中39件が変わってしまう
    /// （消滅：木・土・火・米など／化け：162 辶→入、167 釒→个、9 亻→化など）
    /// ため、浅い粒度の属性表からの導出結果81件を定数として固定した。
    /// 正本は ime/radical-representatives-frozen.tsv（儘風と共用し、
    /// 導出結果と81件全て一致することを 2026-12-14 に機械確認済み）。
    /// 例：162→辶、167→釒、85→氵、9→亻、140→艸
    static let radicalRepresentatives: [Int: String] = [
        9: "亻", 15: "冫", 18: "刂", 19: "力", 31: "囗", 32: "土",
        37: "大", 38: "女", 40: "宀", 44: "尸", 46: "山", 50: "巾",
        53: "广", 55: "廾", 57: "弓", 60: "彳", 61: "心", 62: "戈",
        64: "手", 66: "攴", 68: "斗", 70: "𭤨", 75: "木", 76: "欠",
        78: "歹", 82: "毛", 85: "氵", 86: "火", 91: "片", 93: "牜",
        94: "犬", 96: "玉", 98: "瓦", 104: "疒", 112: "石", 113: "示",
        115: "禾", 116: "穴", 118: "竹", 119: "米", 120: "糸", 124: "羽",
        130: "月", 137: "舟", 140: "艸", 142: "虫", 144: "亍", 145: "衣",
        147: "見", 148: "角", 149: "言", 153: "豸", 154: "貝", 155: "赤",
        156: "走", 157: "足", 158: "身", 159: "車", 160: "辡", 162: "辶",
        164: "酉", 165: "釆", 167: "釒", 169: "門", 170: "阝", 173: "雨",
        177: "革", 181: "頁", 182: "風", 184: "食", 187: "馬", 188: "骨",
        190: "髟", 194: "鬼", 195: "魚", 196: "鳥", 197: "鹵", 198: "鹿",
        199: "麦", 203: "黒", 211: "歯",
    ]

    /// 「/」で打たれた言葉（かな）を部品フィルタへ解釈する。
    /// 受けるのは (1) 部首名（部首名の表。部首番号と代表形で受ける）
    /// (2) 部品そのものの読み（部品として現れる字の読みで受ける。
    /// 標準字で指定された時は部品形へ読み替える）。
    /// どちらにも当たらなければ nil（適用しない）
    static func resolveComponentTerm(_ kana: String,
                                     readingsByKanji: [String: Set<String>],
                                     radicals: [String: Int],
                                     components: [String: Set<String>],
                                     radicalNames: [String: Set<Int>],
                                     radicalReps: [Int: String]) -> ComponentFilter? {
        var filter = ComponentFilter()
        var labelChars: [String] = []
        if let numbers = radicalNames[kana] {
            filter.radicals.formUnion(numbers)
            for n in numbers.sorted() {
                if let rep = radicalReps[n] {
                    filter.components.insert(rep)
                    labelChars.append(componentDisplayForms[rep] ?? rep)
                }
            }
        }
        var universe = Set<String>()
        for comps in components.values { universe.formUnion(comps) }
        for ch in universe where readingsByKanji[ch]?.contains(kana) == true {
            filter.components.insert(ch)
            labelChars.append(componentDisplayForms[ch] ?? ch)
            for form in componentForms[ch] ?? [] { filter.components.insert(form) }
        }
        if filter.components.isEmpty && filter.radicals.isEmpty { return nil }
        let uniq = Array(Set(labelChars)).sorted()
        filter.label = uniq.prefix(6).joined(separator: "・") + (uniq.count > 6 ? "…" : "")
        return filter
    }

    /// 字が部品フィルタを通るか：フィルタの部品のいずれかを含む、
    /// 部首番号が当たる、または字自身がフィルタの部品に挙がっている
    static func matches(_ ch: String, filter: ComponentFilter,
                        radicals: [String: Int], components: [String: Set<String>]) -> Bool {
        if filter.components.contains(ch) { return true }
        if let r = radicals[ch], filter.radicals.contains(r) { return true }
        if let comps = components[ch] { return !comps.isDisjoint(with: filter.components) }
        return false
    }

    /// リソースファイルの探索順（Application Support/Gifu 優先、次にバンドル同梱）
    static func resourceURLs(name: String, ext: String) -> [URL] {
        var urls: [URL] = []
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            urls.append(appSupport.appendingPathComponent("Gifu/\(name).\(ext)"))
        }
        if let res = Bundle.main.url(forResource: name, withExtension: ext) {
            urls.append(res)
        }
        return urls
    }

    static func candidateURLs(dictionaryName: String = "dictionary") -> [URL] {
        var urls: [URL] = []
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            urls.append(appSupport.appendingPathComponent("Gifu/\(dictionaryName).tsv"))
        }
        if let res = Bundle.main.url(forResource: dictionaryName, withExtension: "tsv") {
            urls.append(res)
        }
        return urls
    }

    static func parse(_ text: String) -> [String: [(Int, String, String)]] {
        var result: [String: [(Int, String, String)]] = [:]
        var occupied = Set<String>()
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        for line in normalized.split(separator: "\n") {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 4 else { continue }
            let ch = String(cols[0])
            guard ch != "char", let face1 = Int(cols[1]), face1 >= 1 else { continue }
            let key = String(cols[2])
            guard key.count == 1 else { continue }
            for raw in cols[3].split(separator: ",") {
                guard let yomi = normalize(String(raw)) else { continue }
                let slot = "\(yomi)/\(face1)/\(key)"
                if occupied.contains(slot) { continue }
                occupied.insert(slot)
                result[yomi, default: []].append((face1 - 1, key, ch))
            }
        }
        return result
    }

    static func normalize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix("-") { s.removeLast() }
        let converted = s.unicodeScalars.map { sc -> Unicode.Scalar in
            if (0x30A1...0x30F6).contains(sc.value), let h = Unicode.Scalar(sc.value - 0x60) {
                return h
            }
            return sc
        }
        let out = converted.map { String(Character($0)) }.joined()
        guard !out.isEmpty else { return nil }
        let ok = out.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || $0.value == 0x30FC }
        return ok ? out : nil
    }
}
