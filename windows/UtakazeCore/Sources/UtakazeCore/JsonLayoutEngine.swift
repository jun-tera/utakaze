import Foundation

// JSON かな配列入力部（KanaEngine の裏側、配列 JSON の第2段）。
//
// 設計の正本は ime/LAYOUT-JSON-DESIGN.md（3節＝形式、5節＝エンジン）。
// JSON で書かれた配列定義（KanaLayout）を読み込んで駆動する汎用エンジン。
// 対象は engine.type が "prefix-face"（前置シフト面型。花・月・新JIS と、
// TK-Code 形式の「キーごとに開く面」）と "romaji-table"（置換表型）の2つ。
// "chord-face"（同時打鍵）は段階計画の後段、"state-machine"（調・TUT 等）は
// 対象外で、手書きエンジンが残る。
//
// 線引き（設計メモ1節・5節）：このエンジンの領分は「キー入力から読みを
// 作るまで」。確定モデルは選ばないし、辞書も引かない。
//
// prefix-face の状態機械（設計メモ5節）：
//   * 読みは「出力文字列ごとの塊」の列で保持し、backspace は
//     「保留の解除→末尾の塊を1つ消す」の順
//   * 保留は面のスタックで持つ（ネスト対応。設計メモ未決事項14）。
//     セルの割当が別の面を開く（action: shift）時は積み、文字列・確定出力・
//     濁点系の割当が発火したらスタックは全部解ける（面は1打鍵分だけ効く）
//   * 割当の引き方：保留中の面に割当が無ければ、保留（面のスタック
//     全体）を破棄して単打面（基本面）でそのキーを処理し直す
//     （設計メモ5節の既定。調の共通原則と同じ。当初は面ごとの
//     fallback 指定があったが、2026-12-21 の本人決定でこの既定に
//     一本化し、fallback は廃止した）
//   * 読みに足す出力（.output）は、カタカナをひらがなへ正規化してから
//     塊に足す（元データがカタカナの花配列等を、ひらがな読み前提の
//     純風モデルへ渡すため）。確定出力とパネル表示は元データのまま
//   * 確定出力（commit: true）が発火したら、その出力を読みの末尾に足して
//     commit 指示を返す。確定した文字は読みに戻らない（モデル側が読みを
//     確定してエンジンを初期化する。調の句読点 commit と同じ作法）
//   * reading.rest は常に空（調と同じ）。sealPendingN は何もしない

/// 割当値（設計メモ3.5）
enum LayoutAssignment: Equatable {
    /// 文字列の出力（読みに足す）
    case output(String)
    /// 確定出力（読みに足して読みごと確定する）
    case commit(String)
    /// 面を開く（前置シフト。to は開く面の ID）
    case shift(to: String)
    /// 濁点キー（直前の塊の末尾を濁音化する）
    case dakuten
    /// 半濁点キー
    case handakuten
    /// エンジンが知らない action（表示のみ・入力では無効。設計メモ3.5）
    case inert(action: String)
}

/// 物理キー1つ分（設計メモ3.2）
struct LayoutKey {
    var id: String
    var row: Int
    var col: Int
    var hand: String?
    var position: KeyPosition?
    /// ANSI キーボードの時だけ効く論理位置（JSON の keyCodeAnsi。
    /// 設計メモ3.2、詩風0.3e スタック24）。JIS 専用位置（花の JisYen／JisRo のように keyCode
    /// が null の位置）に、ANSI 側の代替キーを割り当てるためのもの。
    /// JIS・ISO では一切引かれない
    var positionAnsi: KeyPosition? = nil
    /// JIS キーボードの時だけ効く論理位置（JSON の keyCodeJis。
    /// 設計メモ3.2、スタック25 第2段）。
    /// positionAnsi の対で、ANSI 側の論理位置を基本に書かれた
    /// 位置へ、JIS 側の代替キーを割り当てるためのもの。
    /// ANSI・ISO では一切引かれない
    var positionJis: KeyPosition? = nil
    /// パネル表示用のキー名ラベル（データ側の ansi／jis 欄、設計メモ
    /// 3.2）。種別で出し分ける（スタック25 第2段）。無い位置は
    /// コード内の ansiLabels 表と位置 ID で補う
    var labelAnsi: String? = nil
    var labelJis: String? = nil
}

// キーボードの種別 KeyboardKind は、スタック25（2026-12-30）で
// 本体共通の KeyboardKind.swift へ移した（コントローラと設定画面も
// 参照するため）。配列 JSON の keyCodeAnsi の切り替えに使う点は
// スタック24 から変わらない

/// 面1つ分（設計メモ3.4）
struct LayoutFace {
    var id: String
    var name: String
    /// access の type（"direct"／"prefix"／"chord"／"physical-shift"／"custom"）
    var accessType: String
}

/// 表示の分類（設計メモ3.6）。consonant は voice（清濁の別）を併記できる
struct LayoutCategory {
    var name: String
    var voice: String?
}

/// 解析済みの配列定義。読み込みと検証は KanaLayout.load が担い、
/// 検証で弾く場合は nil を返す（呼び出し側がローマ字へ落とす。設計メモ5節）
struct KanaLayout {
    var id: String
    var name: String
    /// "prefix-face" または "romaji-table"（このエンジンが駆動できる型だけを通す）
    var engineType: String
    var keys: [LayoutKey]                              // ファイルに書かれた順
    var keyByCode: [KeyPosition: String]               // 論理位置→位置 ID
    /// ANSI の時だけ引く論理位置→位置 ID（keyCodeAnsi 由来）
    var keyByCodeAnsi: [KeyPosition: String]
    /// JIS の時だけ引く論理位置→位置 ID（keyCodeJis 由来）
    var keyByCodeJis: [KeyPosition: String]
    var faces: [LayoutFace]
    var baseFaceID: String                             // access が direct の面
    var assign: [String: [String: LayoutAssignment]]   // 面 ID→位置 ID→割当
    var categories: [String: [String: LayoutCategory]] // 面 ID→位置 ID→分類
    /// prefix-face の共有シフト面の指定（engine.shiftKeys／shiftFace）。
    /// 基本面の割当に shift 動作が明示されていないキーの補いに使う
    var shiftKeys: Set<String>
    var shiftFace: String?
    /// romaji-table の規則（綴り→かな）
    var rules: [String: String]

    func face(_ id: String) -> LayoutFace? {
        faces.first { $0.id == id }
    }

    /// 論理位置から位置 ID を引く（詩風0.3e、スタック24）。
    /// ANSI の時だけ keyCodeAnsi の対応を先に引き、JIS の時だけ
    /// keyCodeJis の対応を先に引く（スタック25 第2段）。それ以外は
    /// 通常の keyCode の対応だけを見る。JIS で .backslash（］キー）
    /// や .equal（＾キー）を ANSI 用の割り当てで誤って拾うことはないし、
    /// ANSI で JIS 用の割り当てを拾うこともない。
    /// なお JIS 専用位置（JisYen／JisRo）の keyCode 93／94 は
    /// スタック25 の J3 決定（2026-12-30）で文献値として同梱データ
    /// （hana.json）に入れたもので、JIS 実機での確認はまだ済んで
    /// いない
    func posID(forPosition position: KeyPosition, keyboardKind: KeyboardKind) -> String? {
        if keyboardKind == .ansi, let id = keyByCodeAnsi[position] {
            return id
        }
        if keyboardKind == .jis, let id = keyByCodeJis[position] {
            return id
        }
        return keyByCode[position]
    }

    /// パネル表示用のキー並び（段・列の順）
    var panelOrderedKeys: [LayoutKey] {
        keys.sorted { ($0.row, $0.col) < ($1.row, $1.col) }
    }

    // MARK: - 読み込みと検証

    static func load(data: Data) -> KanaLayout? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        return parse(root)
    }

    static func load(url: URL) -> KanaLayout? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return load(data: data)
    }

    private static func parse(_ root: [String: Any]) -> KanaLayout? {
        // 形式の識別子と版（設計メモ3.1）
        guard (root["format"] as? String) == "utakaze.kana-layout",
              (root["version"] as? NSNumber)?.intValue == 1,
              let id = root["id"] as? String, !id.isEmpty
        else { return nil }
        let name = (root["name"] as? String) ?? id

        // 物理層
        var keys: [LayoutKey] = []
        var seenIDs = Set<String>()
        var keyByCode: [KeyPosition: String] = [:]
        var keyByCodeAnsi: [KeyPosition: String] = [:]
        var keyByCodeJis: [KeyPosition: String] = [:]
        // 重複の検証は、論理位置へ変換する前の数値で行う
        var seenCodes = Set<UInt16>()
        var seenCodesAnsi = Set<UInt16>()
        var seenCodesJis = Set<UInt16>()
        let keyItems = (root["keyboard"] as? [String: Any])?["keys"] as? [[String: Any]] ?? []
        for item in keyItems {
            guard let kid = item["id"] as? String, !kid.isEmpty,
                  seenIDs.insert(kid).inserted
            else { return nil }   // 位置 ID の重複は弾く
            var position: KeyPosition? = nil
            if let n = item["keyCode"] as? NSNumber {
                guard n.intValue >= 0, n.intValue <= 65535,
                      seenCodes.insert(UInt16(n.intValue)).inserted
                else { return nil }   // keyCode の重複は弾く
                position = KeyPosition.fromMacKeyCode(UInt16(n.intValue))
                keyByCode[position!] = kid
            }
            // keyCodeAnsi（任意、詩風0.3e）：ANSI の時だけ効く代替
            // キーコード。範囲外と ANSI 表内での重複は弾く。通常の
            // keyCode と重なっても弾かない（ANSI ではこちらが優先、
            // という意味づけ。設計メモ3.2）
            var positionAnsi: KeyPosition? = nil
            if let n = item["keyCodeAnsi"] as? NSNumber {
                guard n.intValue >= 0, n.intValue <= 65535,
                      seenCodesAnsi.insert(UInt16(n.intValue)).inserted
                else { return nil }
                positionAnsi = KeyPosition.fromMacKeyCode(UInt16(n.intValue))
                keyByCodeAnsi[positionAnsi!] = kid
            }
            // keyCodeJis（任意、スタック25 第2段）：keyCodeAnsi の対。
            // 検証規則は keyCodeAnsi と同じ（範囲外と JIS 表内での
            // 重複は弾く。通常の keyCode と重なっても弾かない＝JIS
            // ではこちらが優先、という意味づけ）
            var positionJis: KeyPosition? = nil
            if let n = item["keyCodeJis"] as? NSNumber {
                guard n.intValue >= 0, n.intValue <= 65535,
                      seenCodesJis.insert(UInt16(n.intValue)).inserted
                else { return nil }
                positionJis = KeyPosition.fromMacKeyCode(UInt16(n.intValue))
                keyByCodeJis[positionJis!] = kid
            }
            // キー名ラベル（任意、設計メモ3.2）：文字列でない項目と
            // 空文字列は読み捨てる（表示は化粧のため。分類と同じ作法）
            let labelAnsi = (item["ansi"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let labelJis = (item["jis"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            keys.append(LayoutKey(
                id: kid,
                row: (item["row"] as? NSNumber)?.intValue ?? 0,
                col: (item["col"] as? NSNumber)?.intValue ?? 0,
                hand: item["hand"] as? String,
                position: position,
                positionAnsi: positionAnsi,
                positionJis: positionJis,
                labelAnsi: labelAnsi,
                labelJis: labelJis))
        }

        // 機構の型。このエンジンが駆動できる型だけを通す
        guard let engine = root["engine"] as? [String: Any],
              let engineType = engine["type"] as? String,
              engineType == "prefix-face" || engineType == "romaji-table"
        else { return nil }

        // 面
        var faces: [LayoutFace] = []
        var faceIDs = Set<String>()
        for item in root["faces"] as? [[String: Any]] ?? [] {
            guard let fid = item["id"] as? String, !fid.isEmpty,
                  faceIDs.insert(fid).inserted
            else { return nil }   // 面 ID の重複は弾く
            let access = item["access"] as? [String: Any]
            // 面の "fallback" キーは廃止済み（2026-12-21）。旧データに
            // 残っていても読み込み時に無視する
            faces.append(LayoutFace(
                id: fid,
                name: (item["name"] as? String) ?? fid,
                accessType: (access?["type"] as? String) ?? "direct"))
        }
        var baseFaceID = ""
        if engineType == "prefix-face" {
            guard let base = faces.first(where: { $0.accessType == "direct" }) ?? faces.first
            else { return nil }   // 面が1つも無い配列は駆動できない
            baseFaceID = base.id
        } else if let base = faces.first(where: { $0.accessType == "direct" }) ?? faces.first {
            baseFaceID = base.id
        }

        // 割当。面・位置の参照が実在しないものは弾く
        var assign: [String: [String: LayoutAssignment]] = [:]
        for (faceID, perFace) in root["assign"] as? [String: Any] ?? [:] {
            guard faceIDs.contains(faceID),
                  let perFace = perFace as? [String: Any]
            else { return nil }
            var row: [String: LayoutAssignment] = [:]
            for (posID, value) in perFace {
                guard seenIDs.contains(posID),
                      let parsed = parseAssignment(value)
                else { return nil }
                row[posID] = parsed
            }
            assign[faceID] = row
        }
        // shift 動作の開き先が実在しないものは弾く
        for (_, perFace) in assign {
            for (_, value) in perFace {
                if case .shift(let to) = value, !faceIDs.contains(to) { return nil }
            }
        }

        // 共有シフト面の指定（prefix-face）
        var shiftKeys = Set<String>()
        var shiftFace: String? = nil
        if engineType == "prefix-face" {
            for k in engine["shiftKeys"] as? [String] ?? [] {
                guard seenIDs.contains(k) else { return nil }
                shiftKeys.insert(k)
            }
            if let face = engine["shiftFace"] as? String {
                guard faceIDs.contains(face) else { return nil }
                shiftFace = face
            }
        }

        // romaji-table の規則。{"綴り": "かな"} の対応表か、
        // [{"in": …, "out": …}] の列のどちらでも受ける（設計メモ3.3・7.4）
        var rules: [String: String] = [:]
        if engineType == "romaji-table" {
            if let map = engine["rules"] as? [String: Any] {
                for (k, v) in map {
                    guard !k.isEmpty, let out = v as? String else { return nil }
                    rules[k] = out
                }
            } else if let list = engine["rules"] as? [[String: Any]] {
                for item in list {
                    guard let input = item["in"] as? String, !input.isEmpty,
                          let out = item["out"] as? String
                    else { return nil }
                    rules[input] = out
                }
            }
            guard !rules.isEmpty else { return nil }
        }

        // 表示の分類（任意。形が合わない項目は読み捨てる。表示は化粧のため）
        var categories: [String: [String: LayoutCategory]] = [:]
        let display = root["display"] as? [String: Any]
        for (faceID, perFace) in display?["categories"] as? [String: Any] ?? [:] {
            guard let perFace = perFace as? [String: Any] else { continue }
            var row: [String: LayoutCategory] = [:]
            for (posID, value) in perFace {
                if let s = value as? String {
                    row[posID] = LayoutCategory(name: s, voice: nil)
                } else if let obj = value as? [String: Any],
                          let catName = (obj["category"] as? String) ?? (obj["name"] as? String) {
                    row[posID] = LayoutCategory(name: catName, voice: obj["voice"] as? String)
                }
            }
            categories[faceID] = row
        }

        return KanaLayout(id: id, name: name, engineType: engineType,
                          keys: keys, keyByCode: keyByCode, keyByCodeAnsi: keyByCodeAnsi,
                          keyByCodeJis: keyByCodeJis,
                          faces: faces, baseFaceID: baseFaceID,
                          assign: assign, categories: categories,
                          shiftKeys: shiftKeys, shiftFace: shiftFace,
                          rules: rules)
    }

    /// 割当値1つ分の解釈（設計メモ3.5）。形が合わなければ nil
    private static func parseAssignment(_ value: Any) -> LayoutAssignment? {
        if let s = value as? String {
            return .output(s)
        }
        guard let obj = value as? [String: Any] else { return nil }
        if let action = obj["action"] as? String {
            switch action {
            case "shift":
                guard let to = obj["to"] as? String, !to.isEmpty else { return nil }
                return .shift(to: to)
            case "dakuten":
                return .dakuten
            case "handakuten":
                return .handakuten
            default:
                return .inert(action: action)
            }
        }
        if let out = obj["out"] as? String {
            let commit = (obj["commit"] as? NSNumber)?.boolValue ?? false
            return commit ? .commit(out) : .output(out)
        }
        return nil
    }
}

// MARK: - エンジン本体

struct JsonLayoutEngine: KanaEngine {

    let layout: KanaLayout

    /// キーボード種別の上書き（単体テスト用）。nil の間は設定の
    /// 手動上書き→自動判別の順で解決した実効の種別
    /// （KeyboardKind.effective）を使う（スタック25）
    var keyboardKindOverride: KeyboardKind? = nil

    /// このエンジンが従うキーボード種別
    var keyboardKind: KeyboardKind {
        keyboardKindOverride ?? .effective()
    }

    init?(layout: KanaLayout) {
        // 駆動できる型は読み込み側で検証済み
        self.layout = layout
    }

    /// その論理位置に ANSI 専用の割り当て（keyCodeAnsi）があり、
    /// いまのキーボード種別で実際に効くか。JunpuModel が、記号キーを
    /// エンジンへ回すかどうかの判定に使う（ANSI の時だけ回す。
    /// JIS の ］・＾ 等をエンジンが飲み込んでしまわないため）
    func hasAnsiAssignment(forPosition position: KeyPosition) -> Bool {
        keyboardKind == .ansi && layout.keyByCodeAnsi[position] != nil
    }

    /// その論理位置に JIS 専用の割り当て（keyCodeJis）があり、
    /// いまのキーボード種別で実際に効くか。hasAnsiAssignment の対
    /// （スタック25 第2段）。JunpuModel が、記号キーをエンジンへ
    /// 回すかどうかの判定に使う（JIS の時だけ回す）
    func hasJisAssignment(forPosition position: KeyPosition) -> Bool {
        keyboardKind == .jis && layout.keyByCodeJis[position] != nil
    }

    // prefix-face の状態
    private var chunks: [String] = []      // 読み（出力文字列ごとの塊）
    private var faceStack: [String] = []   // 開いている面のスタック（末尾が現在の面）

    // romaji-table の状態（RomajiEngine と同じ作法：固定分＋生バッファ）
    private var sealed = ""
    private var buffer = ""

    private var isTable: Bool { layout.engineType == "romaji-table" }

    // MARK: 読み取り

    var reading: (kana: String, rest: String) {
        if isTable {
            let (kana, rest) = Self.convert(buffer, rules: layout.rules)
            return (sealed + kana, rest)
        }
        return (chunks.joined(), "")
    }

    var hasInput: Bool {
        if isTable {
            return !sealed.isEmpty || !buffer.isEmpty
        }
        return !chunks.isEmpty || !faceStack.isEmpty
    }

    var sealedKana: String {
        if isTable { return sealed }
        return chunks.joined()
    }

    var pendingInput: String {
        if isTable { return buffer }
        return ""
    }

    // MARK: キー処理

    /// 特殊鍵盤の起動文字列（romaji-table の時だけ、RomajiEngine と同じ）
    private static let launchers: Set<String> = ["fj", "jf", "dk", "kd", "kf"]

    mutating func keyDown(_ key: EngineKey) -> [EngineInstruction] {
        if isTable {
            buffer += key.char
            if sealed.isEmpty, Self.launchers.contains(buffer) {
                return [.openSpecial(buffer)]
            }
            return []
        }
        return keyDownFace(key)
    }

    mutating func keyUp(_ key: EngineKey) -> [EngineInstruction] {
        // 前置シフト・置換表とも、離す動作は使わない
        []
    }

    mutating func backspace() {
        if isTable {
            if !buffer.isEmpty {
                buffer.removeLast()
            } else if !sealed.isEmpty {
                sealed.removeLast()
            }
            return
        }
        // 保留の解除が先。ネストしている時は1段だけ戻る
        if !faceStack.isEmpty {
            faceStack.removeLast()
        } else if !chunks.isEmpty {
            chunks.removeLast()
        }
    }

    mutating func reset() {
        chunks = []
        faceStack = []
        sealed = ""
        buffer = ""
    }

    /// 変換セッション（絞り込み）の中でも同じ配列のまま読みを組む
    /// ための専用入力部（普遍ルール、詩風0.3b）。読み込み直しはせず、
    /// 自分の写しを初期状態に戻して返す（レイアウトは同じもの）
    func makeSessionEngine() -> (any KanaEngine)? {
        var copy = self
        copy.reset()
        return copy
    }

    mutating func sealPendingN() {
        // prefix-face には「n の保留」は無い（調と同じ）。romaji-table は
        // RomajiEngine と同じく、残りが "n" の時だけ「ん」に固定する
        guard isTable else { return }
        let (kana, rest) = Self.convert(buffer, rules: layout.rules)
        if rest == "n" {
            sealed += kana + "ん"
            buffer = ""
        }
    }

    mutating func sealReading(appending suffix: String) {
        if isTable {
            sealed = reading.kana + suffix
            buffer = ""
            return
        }
        if !suffix.isEmpty {
            chunks.append(suffix)
        }
        faceStack = []
    }

    mutating func replace(sealed newSealed: String, pending newPending: String) {
        if isTable {
            sealed = newSealed
            buffer = newPending
            return
        }
        // prefix-face では rest は常に空なので、読み全体を1つの塊として置く
        // （調と同じ作法）
        let all = newSealed + newPending
        chunks = all.isEmpty ? [] : [all]
        faceStack = []
    }

    // MARK: prefix-face の駆動

    private mutating func keyDownFace(_ key: EngineKey) -> [EngineInstruction] {
        guard let position = key.position,
              let posID = layout.posID(forPosition: position, keyboardKind: keyboardKind)
        else { return [] }
        if let faceID = faceStack.last,
           let assignment = layout.assign[faceID]?[posID] {
            return applyAssignment(assignment)
        }
        // 保留中の面に割当が無い（または保留なし）：保留（面のスタック
        // 全体）を破棄して、単打面（基本面）でそのキーを処理し直す
        // （設計メモ5節の既定。2026-12-21 の本人決定で fallback を
        // 廃止してこの既定に一本化）。基本面にも割当が無ければ、
        // その打鍵は何も起こさない
        faceStack = []
        guard let assignment = baseAssignment(posID: posID) else { return [] }
        return applyAssignment(assignment)
    }

    /// 割当1つ分を発火させる。文字列・確定出力・濁点系は面を1打鍵分で
    /// 閉じ（スタックを解く）、shift は面を積む（ネスト）
    private mutating func applyAssignment(_ assignment: LayoutAssignment) -> [EngineInstruction] {
        switch assignment {
        case .output(let s):
            // 読みに足す出力だけ、カタカナをひらがなへ正規化する
            // （2026-12-21）。花配列のように元データがカタカナの配列でも、
            // 純風モデルの辞書引き（ひらがな読み前提）にそのまま渡せる。
            // データ自体と panelInfo の表示ラベルは元データのまま残し、
            // 確定出力（commit）も変換しない（カタカナを確定出力する
            // 表がありうるため）
            chunks.append(Self.normalizeReadingOutput(s))
            faceStack = []
        case .commit(let s):
            // 読みの末尾に足して読みごと確定させる。確定した文字は
            // 読みに戻らない（モデル側が確定して初期化する）
            chunks.append(s)
            faceStack = []
            return [.commit]
        case .shift(let to):
            faceStack.append(to)
        case .dakuten:
            applyVoicing(handakuten: false)
            faceStack = []
        case .handakuten:
            applyVoicing(handakuten: true)
            faceStack = []
        case .inert:
            // 表示のみの action は入力では無効。その打鍵は空振りとする
            faceStack = []
        }
        return []
    }

    /// 基本面での割当。engine.shiftKeys に挙がっていて明示の割当が
    /// 無いキーは、共有シフト面を開く動作として補う
    private func baseAssignment(posID: String) -> LayoutAssignment? {
        if let a = layout.assign[layout.baseFaceID]?[posID] { return a }
        return synthesizedShift(posID: posID)
    }

    /// パネル表示用の解決（設計メモ5節）：その面でそのキーを押したら
    /// 何が出るか。保留中の面に割当が無いキーは、押すと保留を破棄して
    /// 基本面で処理し直されるため、表示も基本面の割当で解決する
    private func effectiveAssignment(faceID: String, posID: String) -> LayoutAssignment? {
        if let a = layout.assign[faceID]?[posID] { return a }
        if faceID == layout.baseFaceID {
            return synthesizedShift(posID: posID)
        }
        return baseAssignment(posID: posID)
    }

    private func synthesizedShift(posID: String) -> LayoutAssignment? {
        if layout.shiftKeys.contains(posID), let face = layout.shiftFace {
            return .shift(to: face)
        }
        return nil
    }

    // MARK: 読み出力の正規化（カタカナ→ひらがな）

    /// 読みに足す出力文字列のカタカナをひらがなへ直す。
    /// 全角カタカナ ァ（U+30A1）〜ヶ（U+30F6）は、対応するひらがな
    /// ぁ（U+3041）〜ゖ（U+3096）とちょうど 0x60 差で並んでいるため、
    /// この範囲は一律に 0x60 を引けばよい。ヰ→ゐ・ヱ→ゑ・ヲ→を・
    /// ン→ん・ヴ→ゔ・ヵ→ゕ・ヶ→ゖ のような小書き・特殊もこの範囲に
    /// 含まれ、例外表は要らない（辞書側 Dictionary.normalize と同じ
    /// 範囲・同じ差で揃えた）。長音符ー（U+30FC）と中点・（U+30FB）は
    /// 範囲の外なのでそのまま残る。ヶより後ろ（ヷヸヹヺ・ヽヾ・ヿ）は
    /// 対応する単独のひらがなが無いため変換せず、そのまま残す
    private static func normalizeReadingOutput(_ s: String) -> String {
        let converted = s.unicodeScalars.map { sc -> Unicode.Scalar in
            if (0x30A1...0x30F6).contains(sc.value),
               let h = Unicode.Scalar(sc.value - 0x60) {
                return h
            }
            return sc
        }
        return converted.map { String(Character($0)) }.joined()
    }

    // MARK: 濁点・半濁点（変換表はエンジン内蔵の固定表。設計メモ5節）

    private static let dakutenTable: [Character: Character] = [
        "か": "が", "き": "ぎ", "く": "ぐ", "け": "げ", "こ": "ご",
        "さ": "ざ", "し": "じ", "す": "ず", "せ": "ぜ", "そ": "ぞ",
        "た": "だ", "ち": "ぢ", "つ": "づ", "て": "で", "と": "ど",
        "は": "ば", "ひ": "び", "ふ": "ぶ", "へ": "べ", "ほ": "ぼ",
        "う": "ゔ",
        "カ": "ガ", "キ": "ギ", "ク": "グ", "ケ": "ゲ", "コ": "ゴ",
        "サ": "ザ", "シ": "ジ", "ス": "ズ", "セ": "ゼ", "ソ": "ゾ",
        "タ": "ダ", "チ": "ヂ", "ツ": "ヅ", "テ": "デ", "ト": "ド",
        "ハ": "バ", "ヒ": "ビ", "フ": "ブ", "ヘ": "ベ", "ホ": "ボ",
        "ウ": "ヴ",
    ]

    private static let handakutenTable: [Character: Character] = [
        "は": "ぱ", "ひ": "ぴ", "ふ": "ぷ", "へ": "ぺ", "ほ": "ぽ",
        "ハ": "パ", "ヒ": "ピ", "フ": "プ", "ヘ": "ペ", "ホ": "ポ",
    ]

    /// 直前の塊の末尾文字を濁音化／半濁音化する。対象の文字が無い、
    /// または変換できない文字の時は読みを変えない（未決事項3の当面の扱い）
    private mutating func applyVoicing(handakuten: Bool) {
        guard let last = chunks.last, let tail = last.last else { return }
        let table = handakuten ? Self.handakutenTable : Self.dakutenTable
        guard let voiced = table[tail] else { return }
        chunks[chunks.count - 1] = String(last.dropLast()) + String(voiced)
    }

    // MARK: romaji-table の変換（最長一致＋先読みの保留）

    /// バッファ全体を規則表で変換し、（確定できたかな, 未確定の残り）を返す。
    /// 末尾がより長い規則の接頭辞になっている間は、その部分を残りとして
    /// 保留する（次の打鍵で決まる）。どの規則にも合わず、より長い規則の
    /// 接頭辞でもない部分は、そこで止めて残りとして返す（Romaji の
    /// v0.22 と同じ「決まらない綴りは残す」作法）
    static func convert(_ input: String, rules: [String: String]) -> (kana: String, rest: String) {
        let maxLen = rules.keys.map { $0.count }.max() ?? 0
        let chars = Array(input)
        var kana = ""
        var i = 0
        while i < chars.count {
            let remaining = Array(chars[i...])
            var fired = false
            for len in stride(from: min(maxLen, remaining.count), through: 1, by: -1) {
                let head = String(remaining.prefix(len))
                guard let out = rules[head] else { continue }
                if len == remaining.count, isProperPrefix(head, ofAnyIn: rules) {
                    // 全部を消費する一致だが、より長い規則の途中かもしれない
                    return (kana, String(remaining))
                }
                kana += out
                i += len
                fired = true
                break
            }
            if fired { continue }
            // 先頭でどの規則にも合わない：残り全部を未確定として返す
            return (kana, String(remaining))
        }
        return (kana, "")
    }

    private static func isProperPrefix(_ s: String, ofAnyIn rules: [String: String]) -> Bool {
        rules.keys.contains { $0.count > s.count && $0.hasPrefix(s) }
    }

    // MARK: 鍵盤パネル表示（設計メモ5節。JunpuModel の panelRequest への
    // 接続は段階計画の第4段として見送っていたが、詩風0.3a で接続した
    // （2026-12-25。mini 実機確認で TK-Code のガイド面が出なかった件）

    /// 現在の面の見出しとセル（物理層の段・列の順）。セルは、その面で
    /// そのキーを押したら何が出るか（未割当セルは基本面で処理し直される
    /// 既定まで解決した上で）
    func panelInfo() -> (title: String, cells: [String], styles: [FaceCellStyle]) {
        let faceID = faceStack.last ?? layout.baseFaceID
        let faceName = layout.face(faceID)?.name ?? faceID
        let title = faceStack.isEmpty ? layout.name : "\(layout.name)：\(faceName)"
        let ordered = layout.panelOrderedKeys
        let cells = ordered.map { panelLabel(faceID: faceID, posID: $0.id) }
        let styles = ordered.map { panelStyle(faceID: faceID, posID: $0.id) }
        return (title, cells, styles)
    }

    private func panelLabel(faceID: String, posID: String) -> String {
        guard let assignment = effectiveAssignment(faceID: faceID, posID: posID) else {
            return ""
        }
        switch assignment {
        case .output(let s), .commit(let s):
            return s
        case .shift(let to):
            return layout.face(to)?.name ?? "シフト"
        case .dakuten:
            return "゛"
        case .handakuten:
            return "゜"
        case .inert:
            return ""
        }
    }

    // MARK: 鍵盤パネルの配線（JunpuModel.panelRequest 用、詩風0.3a）

    /// 配列の表示名（入力メニューの「かな入力：配列（…）」の表示用）
    var layoutName: String { layout.name }

    /// 面を開いているか（面のスタックが空でない）
    var isFaceOpen: Bool { !faceStack.isEmpty }

    /// パネル表示用のキー順ラベル（段・列の順。FaceRequest.keyOrder 用）。
    /// ラベルはまずデータ側の種別ラベル欄（ansi／jis）から引き、
    /// 無い位置は論理位置から ANSI 配列で引く。論理位置の
    /// 無いキー（JIS 専用キー等）は位置 ID から補う。
    /// ANSI の時は keyCodeAnsi のラベルを優先する（詩風0.3e、
    /// スタック24）：花の JisYen は「=」、JisRo は「\」と出て、
    /// 実際に打てるキーと表示が一致する。JIS の時はデータ側の
    /// jis ラベルで出し分ける（スタック25 第2段）：花の Quote は
    /// 「:」、BracketLeft は「@」、JisYen は「￥」、JisRo は「ろ」
    /// と出て、実キーの印字と一致する
    var panelKeyOrder: [Character] {
        panelKeyLabels(keyboardKind: keyboardKind)
    }

    /// 種別を指定してのパネルラベル（単体テストの対象）
    func panelKeyLabels(keyboardKind kind: KeyboardKind) -> [Character] {
        layout.panelOrderedKeys.map { key in
            if let ch = dataLabel(for: key, kind: kind) {
                return ch
            }
            if kind == .ansi, let positionAnsi = key.positionAnsi,
               let ch = Self.ansiLabels[positionAnsi] {
                return ch
            }
            if let position = key.position, let ch = Self.ansiLabels[position] {
                return ch
            }
            switch key.id {
            case "JisYen": return "¥"
            case "JisRo": return "_"
            default: return key.id.lowercased().first ?? "?"
            }
        }
    }

    /// データ側の種別ラベル（ansi／jis 欄、設計メモ3.2）。JIS では
    /// jis 欄、ANSI と ISO では ansi 欄を見る（ISO は種別ラベルの
    /// 欄が無く、ansi 欄で受ける＝J4 決定の「準拠」の範囲）。
    /// 不明の時は nil（従来の論理位置引きへ落とす）。
    /// 英字は現行パネルの表記（小文字）にそろえて小文字化し、
    /// ラベルが複数文字なら先頭の1文字を取る（キーキャップは1文字）
    private func dataLabel(for key: LayoutKey, kind: KeyboardKind) -> Character? {
        let raw: String?
        switch kind {
        case .jis: raw = key.labelJis
        case .ansi, .iso: raw = key.labelAnsi
        case .unknown: raw = nil
        }
        guard let s = raw, !s.isEmpty else { return nil }
        return s.lowercased().first
    }

    /// パネル表示用の段ごとのキー数（FaceRequest.rowCounts 用）
    var panelRowCounts: [Int] {
        var counts: [Int] = []
        var lastRow: Int? = nil
        for key in layout.panelOrderedKeys {
            if key.row == lastRow {
                counts[counts.count - 1] += 1
            } else {
                counts.append(1)
                lastRow = key.row
            }
        }
        return counts
    }

    /// ANSI 配列の論理位置→キーラベル（小文字）
    private static let ansiLabels: [KeyPosition: Character] = [
        .digit1: "1", .digit2: "2", .digit3: "3", .digit4: "4", .digit5: "5",
        .digit6: "6", .digit7: "7", .digit8: "8", .digit9: "9", .digit0: "0",
        .keyQ: "q", .keyW: "w", .keyE: "e", .keyR: "r", .keyT: "t",
        .keyY: "y", .keyU: "u", .keyI: "i", .keyO: "o", .keyP: "p",
        .keyA: "a", .keyS: "s", .keyD: "d", .keyF: "f", .keyG: "g", .keyH: "h",
        .keyJ: "j", .keyK: "k", .keyL: "l", .semicolon: ";", .quote: "'",
        .keyZ: "z", .keyX: "x", .keyC: "c", .keyV: "v", .keyB: "b",
        .keyN: "n", .keyM: "m", .comma: ",", .period: ".", .slash: "/",
        .bracketLeft: "[", .bracketRight: "]", .backslash: "\\", .minus: "-", .equal: "=", .backquote: "`",
    ]

    /// 分類→FaceCellStyle の対応（設計メモ5節の写し）
    private func panelStyle(faceID: String, posID: String) -> FaceCellStyle {
        guard let category = layout.categories[faceID]?[posID] else { return .plain }
        switch category.name {
        case "vowel": return .vowel
        case "shift": return .shift
        case "yoon": return .yoon
        case "independent": return .independent
        case "consonant":
            switch category.voice {
            case "dakuon": return .dakuon
            case "paon": return .paon
            default: return .seion
            }
        case "ext", "function": return .extKey
        default: return .plain   // direct／small／symbol／empty 等
        }
    }
}

// MARK: - 配列の置き場所と読み込み（設計メモ5節）

extension JsonLayoutEngine {

    /// 配列名（同梱 ID またはファイルパス）からエンジンを読み込む。
    /// 置き場所は、利用者側（~/Library/Application Support/Utakaze/layouts/）
    /// を同梱（Resources/layouts/）より優先する。読めない・検証で弾かれた
    /// 場合は nil（呼び出し側がローマ字へ落として診断ログに残す）
    static func load(named name: String) -> JsonLayoutEngine? {
        if name.contains("/") || name.hasSuffix(".json") {
            let path = (name as NSString).expandingTildeInPath
            guard let layout = KanaLayout.load(url: URL(fileURLWithPath: path)) else {
                return nil
            }
            return JsonLayoutEngine(layout: layout)
        }
        // 利用者側
        let userURL = ResourceLocators.current.userLayoutsDirectory
            .appendingPathComponent("\(name).json")
        if let layout = KanaLayout.load(url: userURL) {
            return JsonLayoutEngine(layout: layout)
        }
        // 同梱
        if let url = ResourceLocators.current.bundledURL(name: name, ext: "json", subdirectory: "layouts"),
           let layout = KanaLayout.load(url: url) {
            return JsonLayoutEngine(layout: layout)
        }
        return nil
    }
}
