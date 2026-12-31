import Foundation

// 儘風モデルのユーザー辞書（第4段：/ の Abbrev と単語登録）
// 形式は SKK のユーザー辞書と同じ行形式： `キー /候補1/候補2/`
// キーは Abbrev の文字列（英数字）。登録はこのファイルにだけ書く
// （本体辞書 dictionary.tsv は読み取り専用）。
// 置き場所の既定は詩風側のフォルダ（2026-12-21 本人決定。呼び出し側の
// MamakazeModel が UserDefaults の mamakazeUserDictionaryPath を見て
// 差し替えられる）。受け口 第C段 C1 で儘風の UserDictionary.swift を
// そのまま移入したもの（変更は既定パスとこのコメントだけ）

final class MamakazeUserDictionary {
    let filePath: String
    /// キー → 候補（新しい順）
    private(set) var entries: [String: [String]] = [:]

    init(filePath: String = ResourceLocators.current.userDataDirectory
             .appendingPathComponent("user-dictionary.txt").path) {
        self.filePath = filePath
        load()
    }

    func candidates(for key: String) -> [String] {
        entries[key] ?? []
    }

    /// 単語を削除する（Abbrev 面の削除モード用、0.33）。
    /// 候補が尽きたキーは丸ごと消す。削除したら即保存する
    func remove(key: String, word: String) {
        guard var list = entries[key] else { return }
        list.removeAll { $0 == word }
        if list.isEmpty {
            entries[key] = nil
        } else {
            entries[key] = list
        }
        save()
    }

    /// 単語を登録する（先頭に追加、重複は除く）。登録したら即保存する
    func register(key: String, word: String) {
        guard !key.isEmpty, !word.isEmpty else { return }
        var list = entries[key] ?? []
        list.removeAll { $0 == word }
        list.insert(word, at: 0)
        entries[key] = list
        save()
    }

    func load() {
        entries = [:]
        guard let text = try? String(contentsOfFile: filePath, encoding: .utf8) else { return }
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            if line.isEmpty || line.hasPrefix(";") { continue }
            guard let sp = line.firstIndex(of: " ") else { continue }
            let key = String(line[line.startIndex..<sp])
            let rest = line[line.index(after: sp)...]
            let cands = rest.components(separatedBy: "/").filter { !$0.isEmpty }
            if !key.isEmpty && !cands.isEmpty {
                entries[key] = cands
            }
        }
    }

    func save() {
        var out = ";; 詩風ユーザー辞書（儘風モデル。SKK 形式：キー /候補/…）\n"
        for key in entries.keys.sorted() {
            let cands = entries[key] ?? []
            if cands.isEmpty { continue }
            out += key + " /" + cands.joined(separator: "/") + "/\n"
        }
        let dir = (filePath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? out.write(toFile: filePath, atomically: true, encoding: .utf8)
    }
}
