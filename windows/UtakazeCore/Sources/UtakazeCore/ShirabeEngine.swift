import Foundation

// 調（しらべ）かな入力部（KanaEngine の裏側、第2段の実装）。
//
// 仕様の正本は research_notes/kana-pattern1-20261130-0708/engine-spec.md
// （状態遷移・S4 出力表・特殊かな面）と同フォルダ report.md の配置表。
// 実装上の決め事は ime/STAGE2-REVIEW.md の「実装対応」に従う：
//   * 判定は文字でなく EngineKey.position（論理位置）で行う
//   * 保留中の子音・シフトは文字にならないので reading.rest は常に空。
//     読みは「既に足されたかな」だけが返る
//   * hasInput は「状態が S0 でない、または読みが空でない」
//   * シフト対シーケンスは「直前のキー」でなく状態（S2／S3／S4）で判定する
//   * 無効な継続の共通原則の再帰は1段だけ（破棄後は S0 の処理を直接呼ぶ）
//   * 指示（backspace／enter／cancel／switchToRomaji）を返した時、
//     エンジンは保留状態だけを S0 に戻し、読みは保持する。読みの確定・
//     取消・BS の実動作はコントローラの作法に任せる（フラッシュ時の
//     「コントローラが reading.kana を読んでから reset() を呼ぶ」形と揃える）
//
// 読みは「足した単位（モーラ等）」ごとの塊で保持し、backspace() の
// 「1単位」はその塊1つ分とする（てぃ・きゃ のような2文字の単位も
// 丸ごと消える）。

struct ShirabeEngine: KanaEngine {

    // MARK: - 状態

    private enum State: Equatable {
        case s0             // 待機（保留なし）
        case s1(row: Int)   // 子音保留
        case s2             // ◇左待機
        case s3             // ◇右待機
        case s4(row: Int)   // 子音＋◇左（後置シフト）
        case s6(row: Int)   // 特殊かな保留（◇左→子音）
    }

    private var state: State = .s0
    private var chunks: [String] = []   // 読み（足した単位ごとの塊）

    // MARK: - KanaEngine の読み取り

    var reading: (kana: String, rest: String) {
        (chunks.joined(), "")
    }

    var hasInput: Bool {
        state != .s0 || !chunks.isEmpty
    }

    /// 調では未変換の生入力を持たないので、読み全体がそのまま固定分になる
    var sealedKana: String { chunks.joined() }

    /// 調では未変換の生入力を持たない
    var pendingInput: String { "" }

    // MARK: - キーの分類（論理位置で判定）

    private enum KeyKind {
        case vowel(col: Int)    // 母音キー。col は 0=あ 1=い 2=う 3=え 4=お
        case single(String)     // 左手の単独キー っ・ん・ー
        case yoon(String)       // 左手の単独キー ゃ・ゅ・ょ（S1 では拗音として扱う）
        case consonant(row: Int)
        case shiftLeft          // ◇左＝D
        case shiftRight         // ◇右＝K
        case ext                // 拡張キー Q（何もしない。表示トグルは本体側）
        case specialKey(z: Bool) // Z・X＝特殊鍵盤の入口（v0.30、スタック6）
        case unknown            // 分類に無いキー（何もしない）
    }

    /// 論理位置→ キーの分類
    private static func classify(position: KeyPosition) -> KeyKind {
        switch position {
        // 母音キー（左手）
        case .keyF: return .vowel(col: 0)   // F あ
        case .keyR: return .vowel(col: 1)   // R い
        case .keyE: return .vowel(col: 2)   // E う
        case .keyT: return .vowel(col: 3)   // T え
        case .keyG: return .vowel(col: 4)   // G お
        // 左手の単独キー
        case .keyA: return .single("っ")    // A
        case .keyS: return .single("ん")    // S
        case .keyB: return .single("ー")    // B
        case .keyC: return .yoon("ゃ")      // C
        case .keyV: return .yoon("ゅ")      // V
        case .keyW: return .yoon("ょ")      // W
        // シフトキー（専用キー、単独文字なし）
        case .keyD: return .shiftLeft       // D ◇左
        case .keyK: return .shiftRight      // K ◇右
        // 拡張キー Q（未定義）と、特殊鍵盤の入口 Z・X（v0.30）
        case .keyQ: return .ext             // Q
        case .keyZ: return .specialKey(z: true)   // Z
        case .keyX: return .specialKey(z: false)  // X
        // 子音キー（右手14キー＝14行）
        case .keyH: return .consonant(row: Row.ka)
        case .keyO: return .consonant(row: Row.ga)
        case .keyM: return .consonant(row: Row.sa)
        case .keyY: return .consonant(row: Row.za)
        case .keyJ: return .consonant(row: Row.ta)
        case .keyN: return .consonant(row: Row.da)
        case .keyU: return .consonant(row: Row.na)
        case .keyI: return .consonant(row: Row.ha)
        case .slash: return .consonant(row: Row.ba)
        case .keyP: return .consonant(row: Row.pa)
        case .comma: return .consonant(row: Row.ma)
        case .period: return .consonant(row: Row.ya)
        case .keyL: return .consonant(row: Row.ra)
        case .semicolon: return .consonant(row: Row.wa)
        default: return .unknown
        }
    }

    /// 子音の行の番号（表の添字）
    private enum Row {
        static let ka = 0, ga = 1, sa = 2, za = 3, ta = 4, da = 5, na = 6
        static let ha = 7, ba = 8, pa = 9, ma = 10, ya = 11, ra = 12, wa = 13
    }

    // MARK: - 表（並びは あ・い・う・え・お の順。nil は「なし」）

    /// 通常の音節（子音行×段）。や行のい段・え段は存在しない段
    private static let syllables: [[String?]] = [
        ["か", "き", "く", "け", "こ"],   // か
        ["が", "ぎ", "ぐ", "げ", "ご"],   // が
        ["さ", "し", "す", "せ", "そ"],   // さ
        ["ざ", "じ", "ず", "ぜ", "ぞ"],   // ざ
        ["た", "ち", "つ", "て", "と"],   // た
        ["だ", "ぢ", "づ", "で", "ど"],   // だ
        ["な", "に", "ぬ", "ね", "の"],   // な
        ["は", "ひ", "ふ", "へ", "ほ"],   // は
        ["ば", "び", "ぶ", "べ", "ぼ"],   // ば
        ["ぱ", "ぴ", "ぷ", "ぺ", "ぽ"],   // ぱ
        ["ま", "み", "む", "め", "も"],   // ま
        ["や", nil, "ゆ", nil, "よ"],     // や
        ["ら", "り", "る", "れ", "ろ"],   // ら
        ["わ", "ゐ", "ゔ", "ゑ", "を"],   // わ（ゔ はう段への暫定配置）
    ]

    /// 母音キー単独のかな
    private static let vowels = ["あ", "い", "う", "え", "お"]

    /// 小書き母音（S2：◇左→母音）
    private static let smallVowels = ["ぁ", "ぃ", "ぅ", "ぇ", "ぉ"]

    /// 拗音が成立する行（や行・わ行には拗音がない）
    private static let yoonRows: Set<Int> = [Row.ka, Row.ga, Row.sa, Row.za,
        Row.ta, Row.da, Row.na, Row.ha, Row.ba, Row.pa, Row.ma, Row.ra]

    /// S4 出力表（子音＋◇左→母音）。engine-spec の表そのまま
    private static let s4Table: [[String?]] = [
        ["くぁ", "くぃ", nil, "くぇ", "くぉ"],   // か
        ["ぐぁ", "ぐぃ", nil, "ぐぇ", "ぐぉ"],   // が
        ["すぁ", "すぃ", nil, "しぇ", "すぉ"],   // さ
        ["ずぁ", "ずぃ", nil, "じぇ", "ずぉ"],   // ざ
        ["つぁ", "てぃ", "とぅ", "ちぇ", "つぉ"], // た
        ["づぁ", "でぃ", "どぅ", "づぇ", "づぉ"], // だ
        ["なぁ", "にぃ", "ぬぅ", "ねぇ", "のぉ"], // な
        ["ふぁ", "ふぃ", nil, "ふぇ", "ふぉ"],   // は
        ["ぶぁ", "ぶぃ", nil, "ぶぇ", "ぶぉ"],   // ば
        ["ぷぁ", "ぷぃ", nil, "ぷぇ", "ぷぉ"],   // ぱ
        ["まぁ", "みぃ", "むぅ", "めぇ", "もぉ"], // ま
        ["やぁ", nil, "ゆぅ", "いぇ", "よぉ"],   // や
        ["らぁ", "りぃ", "るぅ", "れぇ", "ろぉ"], // ら
        ["うぁ", "うぃ", nil, "うぇ", "うぉ"],   // わ
    ]

    /// 特殊かな面（S6：◇左→子音→母音）。か行とわ行だけに収録がある
    private static let specialTable: [[String?]] = [
        ["ゕ", nil, nil, "ゖ", nil],       // か
        [nil, nil, nil, nil, nil],          // が
        [nil, nil, nil, nil, nil],          // さ
        [nil, nil, nil, nil, nil],          // ざ
        [nil, nil, nil, nil, nil],          // た
        [nil, nil, nil, nil, nil],          // だ
        [nil, nil, nil, nil, nil],          // な
        [nil, nil, nil, nil, nil],          // は
        [nil, nil, nil, nil, nil],          // ば
        [nil, nil, nil, nil, nil],          // ぱ
        [nil, nil, nil, nil, nil],          // ま
        [nil, nil, nil, nil, nil],          // や
        [nil, nil, nil, nil, nil],          // ら
        ["ヷ", "ヸ", nil, "ヹ", "ヺ"],     // わ（カタカナのまま出す）
    ]

    /// S3（◇右）の句読点の面。母音キーの段→句読点（う段は面に無い）。
    /// B（ー）キーの 〜 と合わせた5つは、選んだら読みごとその場で
    /// 確定する（v0.32、スタック10。本体へは commit 指示で伝える）
    private static let punctByCol: [Int: String] = [0: "、", 1: "・", 3: "…", 4: "。"]

    // MARK: - キー処理

    mutating func keyDown(_ key: EngineKey) -> [EngineInstruction] {
        let kind = Self.classify(position: key.position ?? .unknown)

        // Z・X＝特殊鍵盤の入口（v0.30、スタック6。engine-spec「拡張キー Z・X」節）：
        //   Z 単独＝fj／X 単独＝dk／◇右→Z＝jf／◇右→X＝kd／物理Shift＋Z＝kf。
        //   S3 では句読点の面より優先。S1・S4・S6 では保留中の子音だけを
        //   解除し、S2 では ◇左を破棄する（いずれも読みは引き継ぎ、状態は
        //   S0 へ戻す）。物理Shift＋Z の判定は押下の瞬間の Shift で行い、
        //   どの状態でも kf を開く。開く種別は openSpecial 指示で本体へ渡す
        if case .specialKey(let isZ) = kind {
            if isZ && key.shift {
                state = .s0
                return [.openSpecial("kf")]
            }
            switch state {
            case .s3:
                state = .s0
                return [.openSpecial(isZ ? "jf" : "kd")]
            case .s0, .s1, .s2, .s4, .s6:
                state = .s0
                return [.openSpecial(isZ ? "fj" : "dk")]
            }
        }

        // 拡張キーと分類に無いキーは、どの状態でも何もせず状態も変えない
        switch kind {
        case .ext, .unknown: return []
        default: break
        }

        // シフト対シーケンス（状態で判定し、状態固有の規則より優先する）。
        // 指示を返したら保留状態だけを S0 に戻し、読みは保持する
        switch (state, kind) {
        case (.s2, .shiftLeft), (.s4, .shiftLeft):
            // ◇左の直後に ◇左 → BS 指示
            state = .s0
            return [.backspace]
        case (.s2, .shiftRight), (.s4, .shiftRight):
            // ◇左の直後に ◇右 → 鍵盤呼び出し（ローマ字モードへ移行）。
            // S4 経由では保留中の子音だけが解除され、読みは引き継がれる
            state = .s0
            return [.switchToRomaji]
        case (.s3, .shiftRight):
            // ◇右の直後に ◇右 → Enter 指示
            state = .s0
            return [.enter]
        case (.s3, .shiftLeft):
            // ◇右の直後に ◇左 → 取消指示
            state = .s0
            return [.cancel]
        default:
            break
        }

        // 状態固有の規則。S3 で句読点を選んだら確定指示を添えて返す
        // （v0.32、スタック10）
        var commitRequested = false
        switch state {
        case .s0:
            processAsS0(kind)

        case .s1(let row):
            switch kind {
            case .vowel(let col):
                if let kana = Self.syllables[row][col] {
                    chunks.append(kana)
                    state = .s0
                } else {
                    // 存在しない段（や行のい段・え段）：共通原則どおり
                    state = .s0
                    processAsS0(kind)
                }
            case .yoon(let small):
                if Self.yoonRows.contains(row), let base = Self.syllables[row][1] {
                    chunks.append(base + small)
                    state = .s0
                } else {
                    // や行・わ行に拗音はない：共通原則どおり単独化
                    state = .s0
                    processAsS0(kind)
                }
            case .consonant(let next):
                // 保留を新しい子音に置き換える（前の子音は読みに残らない）
                state = .s1(row: next)
            case .shiftLeft:
                state = .s4(row: row)
            case .shiftRight:
                // ★仮決定(2)：◇右に後置シフトの役はないので、保留を破棄して S3 へ
                state = .s3
            case .single:
                // っ・ん・ー：共通原則どおり
                state = .s0
                processAsS0(kind)
            case .ext, .specialKey, .unknown:
                break // 到達しない（冒頭で処理済み）
            }

        case .s2:
            switch kind {
            case .vowel(let col):
                chunks.append(Self.smallVowels[col])
                state = .s0
            case .consonant(let row):
                state = .s6(row: row)
            case .single, .yoon:
                // 共通原則どおり（シフトを破棄し、その文字を足す）
                state = .s0
                processAsS0(kind)
            case .shiftLeft, .shiftRight:
                break // 到達しない（シフト対で処理済み）
            case .ext, .specialKey, .unknown:
                break
            }

        case .s3:
            switch kind {
            case .vowel(let col):
                if let punct = Self.punctByCol[col] {
                    chunks.append(punct)
                    state = .s0
                    commitRequested = true
                } else {
                    // 面に無い段（う）：共通原則どおり母音単独として処理
                    state = .s0
                    processAsS0(kind)
                }
            case .single(let ch):
                if ch == "ー" {
                    // B（ー）キーは面の上では 〜
                    chunks.append("〜")
                    state = .s0
                    commitRequested = true
                } else {
                    // 面にない左手キー：共通原則どおり
                    state = .s0
                    processAsS0(kind)
                }
            case .yoon:
                // 面にない左手キー：共通原則どおり
                state = .s0
                processAsS0(kind)
            case .consonant:
                // 共通原則どおり（シフトを破棄し、S1 へ）
                state = .s0
                processAsS0(kind)
            case .shiftLeft, .shiftRight:
                break // 到達しない（シフト対で処理済み）
            case .ext, .specialKey, .unknown:
                break
            }

        case .s4(let row):
            switch kind {
            case .vowel(let col):
                // 「なし」の段は何も出力せず S0 へ戻る
                if let out = Self.s4Table[row][col] {
                    chunks.append(out)
                }
                state = .s0
            case .consonant, .single, .yoon:
                // 共通原則どおり（保留を破棄して処理）
                state = .s0
                processAsS0(kind)
            case .shiftLeft, .shiftRight:
                break // 到達しない（シフト対で処理済み）
            case .ext, .specialKey, .unknown:
                break
            }

        case .s6(let row):
            switch kind {
            case .vowel(let col):
                // 面にない（行，段）は ★仮決定(4)：何も出力せず S0 へ戻る
                if let out = Self.specialTable[row][col] {
                    chunks.append(out)
                }
                state = .s0
            case .shiftLeft:
                // S6 の固有規則：◇左は S2 へ（シフト対は状態で判定するため、
                // ここでの ◇左は「子音の直後」であり BS にはならない）
                state = .s2
            case .shiftRight:
                // S6 の固有規則：◇右は S3 へ。続けて ◇左が来れば S3 の
                // シフト対（取消）が優先される
                state = .s3
            case .consonant, .single, .yoon:
                // 共通原則どおり（保留を破棄して処理）
                state = .s0
                processAsS0(kind)
            case .ext, .specialKey, .unknown:
                break
            }
        }
        return commitRequested ? [.commit] : []
    }

    mutating func keyUp(_ key: EngineKey) -> [EngineInstruction] {
        // 調は逐次シフトで、離す動作は使わない（口だけ用意）
        []
    }

    /// 変換セッション（絞り込み）の中でも調のまま読みを組むための
    /// 専用入力部（普遍ルール。v0.28 で先行導入した形を、詩風0.3b で
    /// 口1の共通の口へ移した）
    func makeSessionEngine() -> (any KanaEngine)? {
        ShirabeEngine()
    }

    /// S0 で押されたものとしての処理。共通原則の「破棄して S0 で処理」は
    /// この関数を直接呼ぶことで行い、再帰は1段だけに留める
    private mutating func processAsS0(_ kind: KeyKind) {
        switch kind {
        case .vowel(let col):
            chunks.append(Self.vowels[col])
        case .single(let ch), .yoon(let ch):
            chunks.append(ch)
        case .consonant(let row):
            state = .s1(row: row)
        case .shiftLeft:
            state = .s2
        case .shiftRight:
            state = .s3
        case .ext, .specialKey, .unknown:
            break
        }
    }

    // MARK: - KanaEngine の操作

    mutating func backspace() {
        // 保留中の状態があれば、まず保留だけを取り消す。なければ読みの
        // 最後の1単位（塊）を消す
        if state != .s0 {
            state = .s0
        } else if !chunks.isEmpty {
            chunks.removeLast()
        }
    }

    mutating func reset() {
        chunks = []
        state = .s0
    }

    mutating func sealPendingN() {
        // 調には「n の保留」は無い（ん は単独キー）。何もしない
    }

    mutating func sealReading(appending suffix: String) {
        // 読みを固定し、末尾に文字列を足して区間を閉じる。保留中の
        // 子音・シフトは文字になっていないので破棄される
        if !suffix.isEmpty {
            chunks.append(suffix)
        }
        state = .s0
    }

    mutating func replace(sealed: String, pending: String) {
        // 調では rest（未確定の残り）は常に空なので、与えられた読みを
        // そのまま1つの塊として置く。状態は S0 から始める
        let all = sealed + pending
        chunks = all.isEmpty ? [] : [all]
        state = .s0
    }

    // MARK: - 鍵盤パネル表示（v0.28。常時表示の切り替えは詩風0.3b で
    // 「ガイド面を表示」guidePanelVisible に一本化）

    /// 行の名前（パネルの見出しと、子音キーのラベル用）
    private static let rowNames = ["か行", "が行", "さ行", "ざ行", "た行", "だ行",
                                   "な行", "は行", "ば行", "ぱ行", "ま行", "や行",
                                   "ら行", "わ行"]

    /// パネルのセル並び（コントローラの keyOrder と同じ順の論理位置）
    private static let panelKeyCodes: [KeyPosition] = [
        .keyQ, .keyW, .keyE, .keyR, .keyT, .keyY, .keyU, .keyI, .keyO, .keyP,        // q w e r t y u i o p
        .keyA, .keyS, .keyD, .keyF, .keyG, .keyH, .keyJ, .keyK, .keyL, .semicolon,   // a s d f g h j k l ;
        .keyZ, .keyX, .keyC, .keyV, .keyB, .keyN, .keyM, .comma, .period, .slash,    // z x c v b n m , . /
    ]

    /// パネルに出す見出しとセル（30キー分）。いまの状態でそのキーを
    /// 押したら何が出るかを見せる（保留中の子音が画面に出ない問題への
    /// 受け皿。本人の希望でオプション表示、v0.28）。
    /// v0.30（スタック4）：セルの色分け分類（styles）も一緒に返す
    func panelInfo() -> (title: String, cells: [String], styles: [FaceCellStyle]) {
        let title: String
        switch state {
        case .s0: title = "調"
        case .s1(let row): title = "調：\(Self.rowNames[row])"
        case .s2: title = "調：◇左"
        case .s3: title = "調：◇右"
        case .s4(let row): title = "調：\(Self.rowNames[row])＋◇左"
        case .s6(let row): title = "調：特殊かな（\(Self.rowNames[row])）"
        }
        let cells = Self.panelKeyCodes.map { code -> String in
            panelLabel(for: Self.classify(position: code), position: code)
        }
        let styles = Self.panelKeyCodes.map { code -> FaceCellStyle in
            panelStyle(for: Self.classify(position: code))
        }
        return (title, cells, styles)
    }

    /// 子音行→色分け分類（清音＞濁音＞ぱ行の順に目立たなくする、スタック4）
    private static func rowStyle(_ row: Int) -> FaceCellStyle {
        switch row {
        case Row.ga, Row.za, Row.da, Row.ba: return .dakuon
        case Row.pa: return .paon
        default: return .seion
        }
    }

    /// セルの色分け分類。母音キーは、子音保留中（S1・S4・S6）はその行の
    /// 分類にし、S3（句読点の面）では無地にする
    private func panelStyle(for kind: KeyKind) -> FaceCellStyle {
        switch kind {
        case .vowel:
            switch state {
            case .s1(let row), .s4(let row), .s6(let row):
                return Self.rowStyle(row)
            case .s3:
                return .plain
            case .s0, .s2:
                return .vowel
            }
        case .single:
            return .independent
        case .yoon:
            return .yoon
        case .consonant(let row):
            return Self.rowStyle(row)
        case .shiftLeft, .shiftRight:
            return .shift
        case .ext, .specialKey:
            return .extKey
        case .unknown:
            return .plain
        }
    }

    private func panelLabel(for kind: KeyKind, position: KeyPosition) -> String {
        // Z・X は特殊鍵盤の入口（v0.30、スタック6）。S3 では ◇右との
        // 組み合わせ（jf／kd）になる。Q は鍵盤表示のトグル（本体側の横取り）
        if case .specialKey(let isZ) = kind {
            if case .s3 = state { return isZ ? "JF" : "KD" }
            return isZ ? "FJ" : "DK"
        }
        if case .ext = kind {
            return "表示"
        }
        switch state {
        case .s1(let row):
            switch kind {
            case .vowel(let col):
                return Self.syllables[row][col] ?? ""
            case .yoon(let small):
                // 拗音＝い段＋小書き。成立しない行では小書きだけ出る
                guard Self.yoonRows.contains(row), let base = Self.syllables[row][1] else {
                    return small
                }
                return base + small
            default:
                break
            }
        case .s2:
            switch kind {
            case .vowel(let col): return Self.smallVowels[col]
            case .shiftLeft: return "BS"
            case .shiftRight: return "鍵盤"
            default: break
            }
        case .s3:
            switch kind {
            case .vowel(let col): return Self.punctByCol[col] ?? ""
            case .shiftLeft: return "取消"
            case .shiftRight: return "Enter"
            default: break
            }
        case .s4(let row):
            switch kind {
            case .vowel(let col): return Self.s4Table[row][col] ?? ""
            case .shiftLeft: return "BS"
            case .shiftRight: return "鍵盤"
            default: break
            }
        case .s6(let row):
            switch kind {
            case .vowel(let col): return Self.specialTable[row][col] ?? ""
            default: break
            }
        case .s0:
            break
        }
        // 既定のラベル（S0、および各状態で特別扱いしないキー）
        switch kind {
        case .vowel(let col): return Self.vowels[col]
        case .single(let kana): return kana
        case .yoon(let small): return small
        case .consonant(let row): return Self.rowNames[row]
        case .shiftLeft: return "◇左"
        case .shiftRight: return "◇右"
        case .ext, .specialKey, .unknown: return ""
        }
    }
}
