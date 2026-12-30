import Foundation

// 部品絞り込み（v0.31）のデータ層テスト。
// Dictionary.swift と一緒に swiftc でコンパイルして実行する。
// 引数1：Resources フォルダのパス（dictionary.tsv／attributes.tsv／radical-names.tsv を読む）

let resDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func loadText(_ name: String) -> String {
    let path = (resDir as NSString).appendingPathComponent(name)
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
        print("FAIL: cannot load \(name)")
        exit(2)
    }
    return text
}

var total = 0
var failures = 0
func check(_ name: String, _ cond: Bool, _ detail: String = "") {
    total += 1
    if !cond {
        failures += 1
        print("FAIL: \(name) \(detail)")
    }
}

let dictionary = GifuDictionary.parse(loadText("dictionary.tsv"))
var readingsByKanji: [String: Set<String>] = [:]
for (reading, entries) in dictionary {
    for e in entries { readingsByKanji[e.2, default: []].insert(reading) }
}
let attributes = GifuDictionary.parseAttributes(loadText("attributes.tsv"))
let radicalNames = GifuDictionary.parseRadicalNames(loadText("radical-names.tsv"))
let reps = GifuDictionary.radicalRepresentatives

func resolve(_ kana: String) -> ComponentFilter? {
    GifuDictionary.resolveComponentTerm(kana, readingsByKanji: readingsByKanji,
                                        radicals: attributes.radicals,
                                        components: attributes.components,
                                        radicalNames: radicalNames,
                                        radicalReps: reps)
}
func matches(_ ch: String, _ f: ComponentFilter) -> Bool {
    GifuDictionary.matches(ch, filter: f, radicals: attributes.radicals,
                           components: attributes.components)
}

// 属性表のパース
check("管の部首は118", attributes.radicals["管"] == 118)
check("管は竹を含む", attributes.components["管"]?.contains("竹") == true)
check("簡は竹・間・日・門を含む",
      ["竹", "間", "日", "門"].allSatisfy { attributes.components["簡"]?.contains($0) == true },
      "簡=\(attributes.components["簡"] ?? [])")

// 部首の代表形（v0.33 で固定化した定数表。浅い粒度の属性表からの導出81件）
check("代表形は81件", reps.count == 81, "got \(reps.count)")
check("代表形 162=辶", reps[162] == "辶", "got \(reps[162] ?? "nil")")
check("代表形 85=氵", reps[85] == "氵", "got \(reps[85] ?? "nil")")
check("代表形 167=釒", reps[167] == "釒", "got \(reps[167] ?? "nil")")
check("代表形 9=亻", reps[9] == "亻", "got \(reps[9] ?? "nil")")
check("代表形 140=艸", reps[140] == "艸", "got \(reps[140] ?? "nil")")
check("代表形 118=竹", reps[118] == "竹", "got \(reps[118] ?? "nil")")

// ※このコピーは公開版（~/utakaze-build）専用の調整版：正式辞書では
// 箝（かん、竹の部品）が新規収録されたため、かん/たけ の期待値に箝を
// 加えてある。開発ツリー側の正本（暫定辞書が対象）は従来の期待値のまま

// 部品の読みで指定：かん/たけ → 簡・管・竿・箝（正式辞書の実測と一致）
if let f = resolve("たけ") {
    check("たけ のラベルに竹", f.label.contains("竹"), "label=\(f.label)")
    let kept = Set((dictionary["かん"] ?? []).map { $0.2 }.filter { matches($0, f) })
    check("かん/たけ = 簡・管・竿・箝", kept == ["簡", "管", "竿", "箝"], "got \(kept.sorted())")
    check("たけ は竹自身にも当たる（自字一致）", matches("竹", f))
} else {
    check("たけ が解釈できる", false)
}

// 部品の読みで指定：あいだ → 間を含む字
if let f = resolve("あいだ") {
    check("あいだ は簡に当たる", matches("簡", f))
    check("あいだ は管に当たらない", !matches("管", f))
} else {
    check("あいだ が解釈できる", false)
}

// 部首名で指定：さんずい → 部首85
if let f = resolve("さんずい") {
    check("さんずい は部首85", f.radicals == [85], "got \(f.radicals)")
    check("さんずい は泳・海に当たる", matches("泳", f) && matches("海", f))
    check("さんずい は簡に当たらない", !matches("簡", f))
    check("さんずい のラベルは水", f.label == "水", "label=\(f.label)")
} else {
    check("さんずい が解釈できる", false)
}

// 部首名で指定：たけかんむり → 部首118
if let f = resolve("たけかんむり") {
    check("たけかんむり は部首118", f.radicals == [118], "got \(f.radicals)")
    check("たけかんむり は簡に当たる", matches("簡", f))
} else {
    check("たけかんむり が解釈できる", false)
}

// 標準字の読み → 部品形への読み替え：かね → 釒
if let f = resolve("かね") {
    check("かね は銀に当たる（釒経由）", matches("銀", f))
    check("かね は金自身に当たる", matches("金", f))
} else {
    check("かね が解釈できる", false)
}

// 部首名：しんにょう → 部首162、辶を含む字にも当たる
if let f = resolve("しんにょう") {
    check("しんにょう は部首162", f.radicals == [162], "got \(f.radicals)")
    check("しんにょう は達・道に当たる", matches("達", f) && matches("道", f))
} else {
    check("しんにょう が解釈できる", false)
}

// 合成（部品2つの AND）：たけ かつ あいだ → 簡（管・竿は外れる）
if let f1 = resolve("たけ"), let f2 = resolve("あいだ") {
    var kept: [String] = []
    for ch in attributes.components.keys where matches(ch, f1) && matches(ch, f2) {
        kept.append(ch)
    }
    check("たけ×あいだ は簡を含む", kept.contains("簡"), "kept=\(kept.sorted())")
    check("たけ×あいだ は管・竿を含まない", !kept.contains("管") && !kept.contains("竿"))
} else {
    check("合成の材料が解釈できる", false)
}

// 深い粒度の属性表（v0.33、スタック13）：楼が女・米の両方で拾える。
// 浅い表では楼の部品は {娄, 木} だけで、どちらでも拾えなかった
if let f = resolve("おんな") {
    check("おんな は楼に当たる（女経由）", matches("楼", f))
    let kept = Set((dictionary["ろう"] ?? []).map { $0.2 }.filter { matches($0, f) })
    check("ろう/おんな は楼を含む", kept.contains("楼"), "got \(kept.sorted())")
} else {
    check("おんな が解釈できる", false)
}
if let f = resolve("こめ") {
    check("こめ は楼に当たる（米経由）", matches("楼", f))
    let kept = Set((dictionary["ろう"] ?? []).map { $0.2 }.filter { matches($0, f) })
    check("ろう/こめ は楼を含む", kept.contains("楼"), "got \(kept.sorted())")
} else {
    check("こめ が解釈できる", false)
}

// 解釈できない言葉は nil
check("ああああ は解釈できない", resolve("ああああ") == nil)

print("\(total - failures)/\(total) passed")
exit(failures == 0 ? 0 : 1)
