import Foundation

// 儘風モデル中核：モード遷移＋かな変換エンジン（InputMethodKit 非依存・単体テスト可能）
//
// 受け口 第C段 C1（2026-12-21）で、儘風の KanaEngine.swift をそのまま
// 移入したもの。ロジックは現行ソースのままで、変更は次の3点だけ：
//   * クラス名 KanaEngine → MamakazeEngine（詩風側の口1プロトコル
//     KanaEngine との衝突回避）
//   * my.rule の既定パスを詩風側のフォルダへ（本人の決定。下記 init）
//   * 基本表は詩風側の Romaji.table を使う（表の中身は両ツリーで
//     完全に一致することを diff で確認済み）
// 等価確認は tests-mamakaze（儘風の単体テスト168件の流用）で行う。
//
// モード：ひらがな／カタカナ／英字（半角）／全角英字
//   Ctrl+J … どのモードからもひらがなモードへ戻る基本キー
//   l      … かなモードで未確定が無い時に英字モードへ（SKK の作法）。
//            未確定がある時はローマ字の一部として扱う（my.rule の kl→今、
//            zl→→ のような綴りを壊さないため）
//   L      … 全角英字モードへ
//   q      … ひらがなモードからカタカナモードへの一方通行（PLAN 問題4）。
//            オプション qToggle=true でトグルに戻せる
//
// かな変換：基本表（擬風 Romaji の表から、l 始まりの小書き別綴りを除いたもの。
// l はモードキーなので SKK と同じく小書きは x 系を使う）に、AquaSKK 形式の
// ルールファイル（本人の my.rule）を重ねる。書式は
// 「入力,ひらがな,カタカナ,半角カナ,次入力」の CSV（EUC-JP）。
// 第4列（半角カナ出力）は儘風に半角カナモードが無いので読み捨てる。
// 第5列（次入力）は、規則が発火した後に押し戻される入力文字列。
// 撥音・促音などの手続き規則は擬風 v0.20 の規則（nn＝ん等）をそのまま継承する。

enum MamakazeMode {
    case hiragana, katakana, ascii, zenkaku
}

enum MamakazeKey {
    case char(Character)
    case ctrlJ
    case backspace
    case escape
    case enter
    case space
    case shiftSpace
}

/// エンジンからコントローラへの依頼（面を開く）
enum MamakazeAction {
    case none
    case openFaces(reading: String)
    case openSpecial(String)   // 特殊鍵盤（fj／jf／dk／kd／kf）
    case openAbbrevFaces(String)                 // Abbrev の候補面を開く（第4段）
    case registered(abbrev: String, word: String)  // 単語登録が確定した（保存はコントローラ、第4段）
    case openCodeAnnex                           // コード表の別表（記号表）の面を開く（スタック21）
    case beep                                    // ビープを鳴らす（行き止まりの打鍵など）
}

struct MamakazeKeyResult {
    var committed: String = ""
    var handled: Bool = true
    var action: MamakazeAction = .none
}

struct KanaRule {
    var hira: String
    var kata: String
    var next: String = ""
}

final class MamakazeEngine {
    private(set) var mode: MamakazeMode = .hiragana
    private(set) var pending = ""
    /// q をトグルにするオプション（既定は一方通行）
    var qToggle = false

    // ▽モード（第2段）。大文字で入り（風に入る。2026-12-03 改定、当初は Space）、
    // 読みを溜めて、Space で面を開く。送り仮名は読みの途中の大文字から始まる（SKK の基本形）
    private(set) var triangleActive = false
    private var triRomaji = ""        // 読みのローマ字
    private var triOkuriRomaji = ""   // 送り仮名のローマ字
    private var triOkuriStarted = false
    private var triAutoFaceDone = false  // 送り仮名の自動面出しは▽1回につき1度だけ

    // コード表由来の▽（詩風0.3b）。読みの構築方法は変換セッションの
    // 中でも維持される（普遍ルール）ため、コードモードから入った▽
    // では、読みもコード表の打鍵で組み立てる。▽に入った時点で、
    // 読みの構築をどちらの部品が担うかが決まる（triCode）
    private var triCode = false        // コード表の部品が読みを組む▽か
    private var triCodeStrokes = ""    // 構築中の打鍵列
    private var triCodeReading = ""    // 完成したエントリ出力の連結（読み）

    /// コード表由来の▽の最中か（モデルのガイド面表示用）
    var isCodeTriangle: Bool { triangleActive && triCode }
    /// コード表由来の▽で構築中の打鍵列（モデルのガイド面表示用）
    var codeTriangleStrokes: String { triCodeStrokes }

    // Abbrev モードと単語登録（第4段、2026-12-07）。「/」で入り、英数字の
    // 略語を貯めて Space でユーザー辞書の候補面を開く。候補が無い略語は
    // そのまま登録モードへ入る。登録はこのモードに全部任せる（本人決定、
    // PLAN 問題7）。登録中は通常の入力（▽変換や入れ子の Abbrev も）が
    // そのまま使え、入力した文字列が登録する単語になっていく（再帰的登録）
    private(set) var abbrevActive = false
    private var abbrevString = ""
    // Abbrev の候補が1個だけの時の単独候補プレビュー（0.31、本人の提案）。
    // 候補を ▽ 状態で見せ、Space＝登録へ、それ以外のキー＝確定＋持ち越し
    private(set) var abbrevPreview: (abbrev: String, word: String)? = nil
    private struct RegistrationContext {
        var abbrev: String
        var buffer: String
    }
    private var registrationStack: [RegistrationContext] = []
    var isRegistering: Bool { !registrationStack.isEmpty }
    var registrationDepth: Int { registrationStack.count }
    var registrationBuffer: String { registrationStack.last?.buffer ?? "" }

    /// 特殊鍵盤の呼び出し文字列。my.rule の同名エントリ（fj→風 など）は
    /// 読み込まず、特殊面の呼び出しに回す（2026-12-03 本人決定、当面の措置）
    static let specialCombos: Set<String> = ["fj", "jf", "dk", "kd", "kf"]

    // コード表（T-Code／TUT、スタック21）。コード表は通常の規則表とは
    // 別の辞書（CodeTable）に持ち、コードモードの間だけ効く。
    // 設計は ime/CODE-TABLE-DESIGN.md
    /// 選択中のコード表（nil の時はコードモードを持たない）
    private(set) var codeTable: CodeTable?
    /// コードモード中か。選択＝モードの形（2026-12-25 本人決定）：
    /// コード表が選択されている間は常時オンで、選択が外れたら畳む。
    /// 当初は入り口コンボ "cd" で入る方式だったが、設定で選んでも
    /// 打ち始めないと入らない分かりにくさから変更した
    /// （設計は ime/CODE-TABLE-DESIGN.md 1節）
    private(set) var codeMode = false
    /// コードモードで打った打鍵列（未確定分）
    private(set) var codeStrokes = ""
    /// 風呼び出し（コードモード中の大文字）で▽へ出ている間、
    /// ▽が終わったらコードモードへ戻るための印（選択＝モードの
    /// 形を保つため）
    private var codeResumeAfterTriangle = false

    private var rules: [String: KanaRule] = [:]
    private var prefixes: Set<String> = []
    private var maxKeyLength = 3
    private let ruleFilePath: String
    private var ruleFileModifiedAt: Date?

    /// AZIK ルールを使うか（2026-12-21 本人決定）。読み込みの層は
    /// 「基本表 →（有効時）azik.rule → my.rule」で、後が勝つ
    private(set) var azikEnabled: Bool
    /// azik.rule の場所（nil ならアプリ同梱の Resources から探す。
    /// テスト用に差し替えられるよう引数で受けられる）
    private let azikRulePath: String?

    // my.rule の既定パスは詩風側のフォルダ（2026-12-21 本人決定）。
    // 従来の AquaSKK 共有ファイル等を使いたい時は、呼び出し側
    // （MamakazeModel）が UserDefaults の mamakazeRuleFilePath を
    // 見て差し替える
    init(ruleFilePath: String = NSHomeDirectory() + "/Library/Application Support/Utakaze/my.rule",
         azikEnabled: Bool = false, azikRulePath: String? = nil,
         codeTable: CodeTable? = nil) {
        self.ruleFilePath = ruleFilePath
        self.azikEnabled = azikEnabled
        self.azikRulePath = azikRulePath
        self.codeTable = codeTable
        self.codeMode = codeTable != nil   // 選択＝モード（2026-12-25）
        buildBaseRules()
        loadAzikRules()
        reloadRuleFile()
    }

    /// コード表の選択を差し替える（モデルの activate 時の同期用）。
    /// 選択＝モード：表が選ばれたらコードモードに入り、選択が
    /// 外れたらコードモードも畳む。打鍵列はどちらでも空に戻す
    func setCodeTable(_ table: CodeTable?) {
        codeTable = table
        codeMode = table != nil
        codeStrokes = ""
        if table == nil {
            codeResumeAfterTriangle = false
        }
    }

    // MARK: - 規則表の構築

    private func buildBaseRules() {
        rules = [:]   // 作り直し：前回読み込んだ my.rule の規則を残さない
                      // （消した規則が再読み込み後も生き残る事故の対策、0.34a）
        for (key, hira) in Romaji.table {
            if key.hasPrefix("l") { continue }  // l はモードキー（SKK と同じ）
            rules[key] = KanaRule(hira: hira, kata: MamakazeEngine.toKatakana(hira))
        }
        // AquaSKK 標準表にあるが擬風の表に無い記号（my.rule 側にあればそちらが勝つ）
        // zh/zj/zk/zl の矢印も AquaSKK 基本表由来（2026-12-07 本人要望で追加）
        // 「<」（Shift+,）→ ・（擬風 0.31 と同じ割り当て、2026-12-02 本人決定）。
        // 本人の my.rule にも同じ規則がある（<fu 等の一族の起点も兼ねるため、
        // 単独では未確定で待つ。そちらが勝つので、この extra は保険）
        let extra: [String: String] = ["-": "ー", "[": "「", "]": "」", ";": "；", ":": "：",
                                       "zh": "←", "zj": "↓", "zk": "↑", "zl": "→", "<": "・"]
        for (k, v) in extra {
            rules[k] = KanaRule(hira: v, kata: v)
        }
        // ds→です／ms→ます は AZIK の特殊拡張なので、基本表には
        // 入れない（2026-12-21 本人決定）。除去は共有ファイル
        // Romaji.swift を書き換えず、このルール構築の層で行う
        // （純風モデル側の挙動は変わらない）。AZIK を有効にすると
        // azik.rule の層で戻ってくる。矢印 zh/zj/zk/zl は上記の
        // extra のとおり基本表に残す（同日の決定）
        rules["ds"] = nil
        rules["ms"] = nil
        rebuildIndex()
    }

    private func rebuildIndex() {
        prefixes = []
        maxKeyLength = 1
        for key in rules.keys {
            maxKeyLength = max(maxKeyLength, key.count)
            var p = ""
            for ch in key.dropLast() {
                p.append(ch)
                prefixes.insert(p)
            }
        }
    }

    /// ルールファイル（my.rule／azik.rule 共通の形式）のテキストを
    /// 規則表へ重ねる。特殊鍵盤の呼び出し文字列は規則にしない
    private func applyRuleText(_ text: String) {
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            if line.isEmpty || line.hasPrefix("#") { continue }
            let f = line.components(separatedBy: ",")
                .map { $0.replacingOccurrences(of: "&comma;", with: ",") }
            guard f.count >= 2, !f[0].isEmpty, !f[1].isEmpty else { continue }
            if MamakazeEngine.specialCombos.contains(f[0]) { continue }  // 特殊面の呼び出しに回す
            let kata = (f.count >= 3 && !f[2].isEmpty) ? f[2] : f[1]
            let next = f.count >= 5 ? f[4] : ""
            rules[f[0]] = KanaRule(hira: f[1], kata: kata, next: next)
        }
        rebuildIndex()
    }

    /// AZIK ルールの層（基本表と my.rule の間、2026-12-21 本人決定）。
    /// azik.rule は my.rule と同じ形式でアプリに同梱する
    private func loadAzikRules() {
        guard azikEnabled else { return }
        let path = azikRulePath
            ?? Bundle.main.path(forResource: "azik", ofType: "rule")
            ?? Bundle(for: MamakazeEngine.self).path(forResource: "azik", ofType: "rule")
        guard let path = path,
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let text = MamakazeEngine.decodeRuleText(data) else { return }
        applyRuleText(text)
    }

    /// AZIK の有効／無効を切り替えて規則を組み直す
    /// （入力メニューの切り替え用）
    func setAzikEnabled(_ on: Bool) {
        azikEnabled = on
        reloadAllRules()
    }

    /// ルールファイルを読み直す（起動時）
    func reloadRuleFile() {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: ruleFilePath)),
              let text = MamakazeEngine.decodeRuleText(data) else { return }
        ruleFileModifiedAt = (try? FileManager.default.attributesOfItem(atPath: ruleFilePath))?[.modificationDate] as? Date
        applyRuleText(text)
    }

    /// 規則を全部読み直す（入力メニューの「my.rule を再読み込み」用。
    /// 消した規則も消えるよう、基本表から作り直す）
    func reloadAllRules() {
        buildBaseRules()
        loadAzikRules()
        reloadRuleFile()
    }

    /// ファイルが更新されていたら読み直す（アクティブ化時に呼ばれる）
    func reloadRuleFileIfNeeded() {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: ruleFilePath))?[.modificationDate] as? Date
        if mtime != ruleFileModifiedAt {
            buildBaseRules()
            loadAzikRules()
            reloadRuleFile()
        }
    }

    /// ルールファイル（my.rule／コード表の .rule）のバイト列を文字列へ
    /// 解読する（CodeTable と共用するため internal）
    static func decodeRuleText(_ data: Data) -> String? {
        // my.rule は EUC-JP。まず EUC-JP、だめなら UTF-8 で読む
        let eucJP = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.EUC_JP.rawValue)))
        if let s = String(data: data, encoding: eucJP) { return s }
        return String(data: data, encoding: .utf8)
    }

    static func toKatakana(_ hira: String) -> String {
        var out = ""
        for scalar in hira.unicodeScalars {
            if scalar.value >= 0x3041 && scalar.value <= 0x3096 {
                out += String(UnicodeScalar(scalar.value + 0x60)!)
            } else {
                out += String(scalar)
            }
        }
        return out
    }

    // MARK: - 変換

    /// ローマ字列を変換する。finalize=true の時は「より長い規則の接頭辞」でも
    /// 発火させ、末尾の n は「ん」にする（確定用の変換）。
    /// 戻り値の rest は未変換の残り（finalize 時は生文字として確定すべき残り）。
    func convert(_ input: String, finalize: Bool) -> (committed: String, rest: String) {
        return convertImpl(input, finalize: finalize, katakana: mode == .katakana)
    }

    /// ローマ字→かな変換だけを行う（絞り込み読みの表示・適用用）
    func kanaFromRomaji(_ s: String, finalize: Bool) -> (committed: String, rest: String) {
        return convertImpl(s, finalize: finalize, katakana: false)
    }

    /// 今の変換セッションに合った読み構築部品を返す（普遍ルール：
    /// 入力方式は、通常入力の時と漢字の読みを入力する時とで変わら
    /// ない。詩風0.3b）。コードモード由来の▽ではコード表の部品、
    /// それ以外はローマ字の部品。モデルは戻ってきた部品だけを使い、
    /// 方式の種類を聞かない。方式が増えても、部品の実装とここでの
    /// 振り分けが増えるだけで、モデル側の変更は要らない
    func makeSessionReadingBuilder() -> any SessionReadingBuilder {
        if codeResumeAfterTriangle, let table = codeTable {
            return CodeSessionReadingBuilder(table: table)
        }
        return RomajiSessionReadingBuilder(engine: self)
    }

    private func convertImpl(_ input: String, finalize: Bool, katakana: Bool) -> (committed: String, rest: String) {
        var chars = Array(input)
        var out = ""
        var steps = 0
        while !chars.isEmpty {
            steps += 1
            if steps > 200 { break }
            let remaining = chars.count
            // 1) 規則の最長一致
            var fired = false
            for len in stride(from: min(maxKeyLength, remaining), through: 1, by: -1) {
                let head = String(chars[0..<len])
                guard let rule = rules[head] else { continue }
                // 残り全部を消費する一致で、より長い規則の接頭辞でもある場合は
                // 次の打鍵を待つ（確定時を除く）。例：bbq→倍 があるため bb で待つ
                if len == remaining && !finalize && prefixes.contains(head) { continue }
                out += (katakana ? rule.kata : rule.hira)
                let restPart = len < remaining ? String(chars[len...]) : ""
                chars = Array(rule.next + restPart)
                fired = true
                break
            }
            if fired { continue }
            let c = chars[0]
            let kata = katakana
            // 2) 撥音 n（擬風 v0.20 の規則：nn は2文字で「ん」、n＋子音は「ん」、
            //    末尾の n は保留、n＋母音・y は な行として規則に任せる）
            if c == "n" {
                if remaining == 1 {
                    if finalize {
                        out += kata ? "ン" : "ん"
                        chars = []
                        continue
                    }
                    break
                }
                let d = chars[1]
                if d == "n" {
                    out += kata ? "ン" : "ん"
                    chars.removeFirst(2)
                    continue
                }
                if !"aiueoy".contains(d) {
                    out += kata ? "ン" : "ん"
                    chars.removeFirst(1)
                    continue
                }
                break  // na 行は規則で処理されるはず。来たら綴りが規則に無い
            }
            // 3) 促音：同じ子音の重なり（ただし残り全体がより長い規則の
            //    接頭辞なら待つ。bbq→倍 のような my.rule 規則のため）
            if !"aiueon".contains(c) && remaining >= 2 && chars[1] == c {
                if !finalize && prefixes.contains(String(chars)) { break }
                out += kata ? "ッ" : "っ"
                chars.removeFirst(1)
                continue
            }
            // 4) 促音：tch（"tc" で終わっていたら保留）
            if c == "t" && remaining >= 2 && chars[1] == "c" {
                if remaining == 2 {
                    if !finalize { break }
                } else if chars[2] == "h" {
                    out += kata ? "ッ" : "っ"
                    chars.removeFirst(1)
                    continue
                }
            }
            // 5) 撥音：m の後が b／p／m なら「ん」
            if c == "m" && remaining >= 2 && "bpm".contains(chars[1]) {
                out += kata ? "ン" : "ん"
                chars.removeFirst(1)
                continue
            }
            // 6) 残り全体が規則の接頭辞なら保留
            if !finalize && prefixes.contains(String(chars)) { break }
            // 7) これ以上進めない先頭文字のうち、英小文字だけは生文字として
            //    吐き出して残りを続ける（行き止まりで残り全部が未確定のまま
            //    詰まるのを防ぐ。ジャムの対象はローマ字の綴りだけ）
            //    制御文字・数字・記号・句読点は従来どおり rest に残し、
            //    feedKana 側の作法（アプリへ渡す／、。に確定する）に任せる。
            //    確定時も rest として返す
            if finalize || !MamakazeEngine.isAsciiLower(c) { break }
            out += String(c)
            chars.removeFirst()
        }
        return (out, String(chars))
    }

    /// 未確定分を全部確定する（かなにできる分はかな、残りは生文字）
    func flush() -> String {
        if codeMode {
            // コードの打鍵列はローマ字ではないので、確定文字列としては
            // 出さずに捨てる（コードモード自体は残す）
            codeStrokes = ""
            return ""
        }
        if let p = abbrevPreview {
            abbrevPreview = nil
            return p.word
        }
        let f = convert(pending, finalize: true)
        pending = ""
        return f.committed + f.rest
    }

    /// 未確定表示用の文字列（変換できる所まで変換した姿＋残り）
    func markedText() -> String {
        if isRegistering {
            // 登録中は「【登録 略語】できあがった分＋今打っている分」の姿
            var s = "【登録 " + (registrationStack.last?.abbrev ?? "") + "】"
                + (registrationStack.last?.buffer ?? "")
            if triangleActive {
                s += "▽" + triMarkedText()
            } else if let p = abbrevPreview {
                s += "▽" + p.word
            } else if abbrevActive {
                s += "▽" + abbrevString
            } else if !pending.isEmpty {
                let r = convert(pending, finalize: false)
                s += r.committed + r.rest
            }
            return s
        }
        if codeMode, let table = codeTable {
            // コードモード中は「【表名】打鍵列」の姿（登録表示と同じ流儀）
            return "【" + table.displayName + "】" + codeStrokes
        }
        if triangleActive {
            return "▽" + triMarkedText()
        }
        if let p = abbrevPreview {
            return "▽" + p.word
        }
        if abbrevActive {
            return "▽" + abbrevString
        }
        if pending.isEmpty { return "" }
        let r = convert(pending, finalize: false)
        return r.committed + r.rest
    }

    // MARK: - Abbrev モードと単語登録（第4段）

    private func cancelAbbrev() {
        abbrevActive = false
        abbrevString = ""
    }

    /// Abbrev の面で選ばれた単語を確定して Abbrev を抜ける
    func commitAbbrevFromFace(_ word: String) -> String {
        cancelAbbrev()
        return word
    }

    /// Abbrev に候補が無い時、コントローラから呼ばれる：
    /// その略語をキーにして登録モードを始める
    func beginRegistration(abbrev: String) {
        cancelAbbrev()
        abbrevPreview = nil
        registrationStack.append(RegistrationContext(abbrev: abbrev, buffer: ""))
    }

    /// Abbrev の候補が1個だけの時、コントローラから呼ばれる：
    /// 面は開かず、その候補をプレビュー（▽候補）状態にする（0.31）
    func beginAbbrevPreview(abbrev: String, word: String) {
        cancelAbbrev()
        abbrevPreview = (abbrev: abbrev, word: word)
    }

    /// 単独候補プレビュー中のキー処理（0.31、本人の設計）：
    /// Space＝その略語の登録へ、Enter／Ctrl+J＝候補を確定、
    /// Esc／BS＝略語入力に戻る、それ以外の文字キー＝候補を確定したうえで
    /// その文字を通常入力として処理する（持ち越し）
    private func handleAbbrevPreview(_ key: MamakazeKey) -> MamakazeKeyResult {
        guard let preview = abbrevPreview else {
            return MamakazeKeyResult(committed: "", handled: true)
        }
        switch key {
        case .space, .shiftSpace:
            abbrevPreview = nil
            beginRegistration(abbrev: preview.abbrev)
            return MamakazeKeyResult(committed: "", handled: true)
        case .enter:
            abbrevPreview = nil
            return MamakazeKeyResult(committed: preview.word, handled: true)
        case .ctrlJ:
            abbrevPreview = nil
            mode = .hiragana
            return MamakazeKeyResult(committed: preview.word, handled: true)
        case .escape, .backspace:
            abbrevPreview = nil
            abbrevActive = true
            abbrevString = preview.abbrev
            return MamakazeKeyResult(committed: "", handled: true)
        case .char:
            abbrevPreview = nil
            let r = handleInner(key)
            return MamakazeKeyResult(committed: preview.word + r.committed,
                                     handled: r.handled, action: r.action)
        }
    }

    /// 登録バッファへ文字列を足す（コントローラが面の選択結果などを流し込む）
    func appendToRegistration(_ text: String) {
        guard !registrationStack.isEmpty else { return }
        registrationStack[registrationStack.count - 1].buffer += text
    }

    /// 登録の確定（一番外側なら単語を文書へ、入れ子なら外側のバッファへ）
    private func confirmRegistration() -> MamakazeKeyResult {
        let flushed = flush()
        guard let ctx = registrationStack.popLast() else {
            return MamakazeKeyResult(committed: "", handled: true)
        }
        let word = ctx.buffer + flushed
        if word.isEmpty {
            // 空の登録はしない（取り消しと同じ扱い）
            return MamakazeKeyResult(committed: "", handled: true)
        }
        if registrationStack.isEmpty {
            return MamakazeKeyResult(committed: word, handled: true,
                                     action: .registered(abbrev: ctx.abbrev, word: word))
        }
        appendToRegistration(word)
        return MamakazeKeyResult(committed: "", handled: true,
                                 action: .registered(abbrev: ctx.abbrev, word: word))
    }

    private func handleAbbrev(_ key: MamakazeKey) -> MamakazeKeyResult {
        switch key {
        case .char(let ch):
            // 略語は印字可能な ASCII をそのまま貯める（大文字もそのまま）
            if ch.isASCII && !ch.isWhitespace {
                abbrevString.append(ch)
            }
            return MamakazeKeyResult(committed: "", handled: true)
        case .space, .shiftSpace:
            if abbrevString.isEmpty {
                return MamakazeKeyResult(committed: "", handled: true)
            }
            return MamakazeKeyResult(committed: "", handled: true,
                                     action: .openAbbrevFaces(abbrevString))
        case .enter:
            let s = abbrevString
            cancelAbbrev()
            return MamakazeKeyResult(committed: s, handled: true)
        case .ctrlJ:
            let s = abbrevString
            cancelAbbrev()
            mode = .hiragana
            return MamakazeKeyResult(committed: s, handled: true)
        case .escape:
            cancelAbbrev()
            return MamakazeKeyResult(committed: "", handled: true)
        case .backspace:
            if abbrevString.isEmpty {
                cancelAbbrev()
            } else {
                abbrevString.removeLast()
            }
            return MamakazeKeyResult(committed: "", handled: true)
        }
    }

    // MARK: - ▽モード

    private func triDisplay(_ romaji: String) -> String {
        let r = convertImpl(romaji, finalize: false, katakana: false)
        return r.committed + r.rest
    }

    /// ▽の未確定表示の中身（読みの構築部品ごとに姿が違う：
    /// ローマ字は変換途中の姿、コード表は読み＋構築中の打鍵列）
    private func triMarkedText() -> String {
        if triCode { return triCodeReading + triCodeStrokes }
        return triDisplay(triRomaji) + triDisplay(triOkuriRomaji)
    }

    /// 面を引くための読み（確定形のかな。未変換の残りは落とす）
    var triangleReading: String {
        if triCode { return triCodeReading }
        return convertImpl(triRomaji, finalize: true, katakana: false).committed
    }

    /// ▽をやめる（内容は捨てる）
    func cancelTriangle() {
        triangleActive = false
        triRomaji = ""
        triOkuriRomaji = ""
        triOkuriStarted = false
        triAutoFaceDone = false
        triCode = false
        triCodeStrokes = ""
        triCodeReading = ""
        // 風呼び出しでコードモードから来ていたら、コードモードへ戻る
        // （▽の終了経路は全てここを通る：commitTriangleAsKana／
        // commitFromFace／Esc／BS の空打ち）
        if codeResumeAfterTriangle {
            codeResumeAfterTriangle = false
            if codeTable != nil {
                codeMode = true
                codeStrokes = ""
            }
        }
    }

    /// ▽の内容をかなのまま確定して▽を抜ける
    func commitTriangleAsKana() -> String {
        if triCode {
            // コード表で組んだ読みをそのまま確定する（構築中の
            // 打鍵列は読みになっていないので捨てる）
            let text = triCodeReading
            cancelTriangle()
            return text
        }
        let r = convertImpl(triRomaji, finalize: true, katakana: false)
        let o = convertImpl(triOkuriRomaji, finalize: true, katakana: false)
        let text = r.committed + r.rest + o.committed + o.rest
        cancelTriangle()
        return text
    }

    /// 面で選ばれた漢字＋送り仮名を確定して▽を抜ける
    func commitFromFace(_ kanji: String) -> String {
        let o = convertImpl(triOkuriRomaji, finalize: true, katakana: false)
        let text = kanji + o.committed + o.rest
        cancelTriangle()
        return text
    }

    /// ▽の中の BS（送り仮名→読みの順に削り、空になったら▽を抜ける）
    func triangleBackspace() {
        if triCode {
            // コード表の▽では、構築中の打鍵列→読みの末尾の順に削る
            if !triCodeStrokes.isEmpty {
                triCodeStrokes.removeLast()
            } else if !triCodeReading.isEmpty {
                triCodeReading.removeLast()
            } else {
                cancelTriangle()
            }
            return
        }
        if triOkuriStarted {
            if !triOkuriRomaji.isEmpty {
                triOkuriRomaji.removeLast()
            } else {
                triOkuriStarted = false
            }
        } else if !triRomaji.isEmpty {
            triRomaji.removeLast()
        } else {
            cancelTriangle()
        }
    }

    /// 読みが母音1仮名だけで、その母音と同音の大文字が来たか（案2の判定）。
    /// 読みの変換済み部分がちょうどその母音仮名と一致する時だけ true
    private func isSameVowelContinuation(lower: Character) -> Bool {
        let vowelKana: [Character: String] = ["a": "あ", "i": "い", "u": "う", "e": "え", "o": "お"]
        guard let kana = vowelKana[lower] else { return false }
        return convertImpl(triRomaji, finalize: false, katakana: false).committed == kana
    }

    /// コードモードから▽へ入る（風呼び出し、詩風0.3b で読みの構築を
    /// コード表へ切り替えた形）。最初の大文字は小文字化して最初の
    /// 打鍵として投入する（Shift はコード表の打鍵の一部として扱う）
    private func startCodeTriangle(first ch: Character) -> MamakazeKeyResult {
        triangleActive = true
        triCode = true
        triCodeStrokes = ""
        triCodeReading = ""
        let action = feedCodeTriangle(ch)
        return MamakazeKeyResult(committed: "", handled: true, action: action)
    }

    /// コード表の部品へ1打鍵入れる。エントリが完成したら、その出力を
    /// 読みへ連結する。行き止まりはビープで知らせて打鍵列を捨てる
    private func feedCodeTriangle(_ ch: Character) -> MamakazeAction {
        guard let table = codeTable else { return .none }
        let lowered = ch.lowercased()
        guard lowered.count == 1, let c = lowered.first else { return .none }
        let s = triCodeStrokes + String(c)
        switch table.stroke(s) {
        case .entry(let out):
            triCodeReading += out
            triCodeStrokes = ""
        case .prefix:
            triCodeStrokes = s
        case .dead:
            triCodeStrokes = ""
            return .beep
        }
        return .none
    }

    /// ▽の中へ1文字入れる。送り仮名の最初のかなが確定した瞬間に、
    /// 面を自動で出す依頼（.openFaces）を返す（2026-12-03 本人の要望）。
    /// 子音始まりの送り仮名（Ku の k 等）では、かなになるまで依頼は出ない。
    /// 自動面出しは▽1回につき1度だけ（面を閉じて続きを打つ時は Space で開く）
    private func feedTriangle(_ ch: Character) -> MamakazeAction {
        if ch == ":" {
            // 「:」＝送り仮名の合図＋「っ」（2026-12-03 本人提案）。
            // 本人の my.rule では ":" も ";" も「っ」になるので、読み側の
            // 「っ」は ";" に残し、":" は送り仮名専用の合図として使う。
            // 「っ」を貯めたら、その場で面を出す
            if !triOkuriStarted { triOkuriStarted = true }
            triOkuriRomaji.append(";")  // convert では「;」の規則で「っ」になる
            triAutoFaceDone = true
            let reading = triangleReading
            if !reading.isEmpty {
                return .openFaces(reading: reading)
            }
            return .none
        }
        if ch.isUppercase {
            let lowered = ch.lowercased()
            guard lowered.count == 1, let lower = lowered.first else { return .none }
            if triOkuriStarted {
                triOkuriRomaji.append(lower)
            } else if triRomaji.isEmpty
                        || convertImpl(triRomaji, finalize: false, katakana: false).committed.isEmpty {
                // 読みがまだ仮名になっていない間は、大文字でも読みの続きとして受ける。
                // Shift を離し遅れて2文字目も大文字になった場合（ToRi の O 等）に、
                // その文字が送り仮名へ落ちて読みが壊れるのを防ぐ（2026-12-04 本人報告）。
                // 読みが仮名になっていない以上、送り仮名の始まりようがない
                triRomaji.append(lower)
            } else if isSameVowelContinuation(lower: lower) {
                // 読みが母音1仮名だけの時、同音母音の大文字は読みの続きとして
                // 受ける（案2、2026-12-04 本人決定。「OOI」で おお＋送り い）。
                // 代償として「言い」（語幹 い＋送り い）の打ち方が変わることは了承済み
                triRomaji.append(lower)
            } else {
                triOkuriStarted = true
                triOkuriRomaji.append(lower)
            }
        } else if triOkuriStarted {
            // ▽の中では l／q もモードキーにしない（PLAN 問題3：▽中の q は設計対象外）
            triOkuriRomaji.append(ch)
        } else {
            triRomaji.append(ch)
        }
        if triOkuriStarted && !triAutoFaceDone {
            let okuri = convertImpl(triOkuriRomaji, finalize: false, katakana: false)
            if !okuri.committed.isEmpty {
                let reading = triangleReading
                if !reading.isEmpty {
                    triAutoFaceDone = true
                    return .openFaces(reading: reading)
                }
            }
        }
        return .none
    }

    private func handleTriangle(_ key: MamakazeKey) -> MamakazeKeyResult {
        switch key {
        case .char(let ch):
            // 読みの構築は、▽に入った時点で決まった部品が担う
            // （普遍ルール。モデル側はこの振り分けを知らない）
            let action = triCode ? feedCodeTriangle(ch) : feedTriangle(ch)
            return MamakazeKeyResult(committed: "", handled: true, action: action)
        case .space, .shiftSpace:
            let reading = triangleReading
            if reading.isEmpty {
                return MamakazeKeyResult(committed: "", handled: true)
            }
            return MamakazeKeyResult(committed: "", handled: true, action: .openFaces(reading: reading))
        case .backspace:
            triangleBackspace()
            return MamakazeKeyResult(committed: "", handled: true)
        case .escape:
            cancelTriangle()
            return MamakazeKeyResult(committed: "", handled: true)
        case .enter:
            return MamakazeKeyResult(committed: commitTriangleAsKana(), handled: true)
        case .ctrlJ:
            let text = commitTriangleAsKana()
            mode = .hiragana
            return MamakazeKeyResult(committed: text, handled: true)
        }
    }

    // MARK: - キー処理

    func handle(_ key: MamakazeKey) -> MamakazeKeyResult {
        // my.rule の更新時刻チェックを、未確定が何も無い打鍵の合間にも行う
        // （2026-12-17 積み、0.34）。エンジンは入力欄ごとに写しを持つため、
        // アクティブ化時のチェックだけでは、パネル等の入力欄に古い規則が
        // アプリ再起動まで残ることがあった（CotEditor 検索窓の実例）。
        // どの入力欄でも、次の打鍵で最新の規則に追いつくようにする
        if pending.isEmpty && !triangleActive && !abbrevActive
            && registrationStack.isEmpty && abbrevPreview == nil {
            reloadRuleFileIfNeeded()
        }
        // 登録の最上位レベル（▽でも Abbrev でもプレビューでもない所）では、
        // Enter＝登録の確定、Esc＝その段の取り消し、BS＝登録バッファを削る
        // （プレビュー中は Enter／Esc／BS がプレビュー側の意味を持つので除く）
        if isRegistering && !triangleActive && !abbrevActive && abbrevPreview == nil {
            if case .enter = key {
                return confirmRegistration()
            }
            if case .escape = key, pending.isEmpty {
                registrationStack.removeLast()
                return MamakazeKeyResult(committed: "", handled: true)
            }
            if case .backspace = key, pending.isEmpty {
                if !registrationBuffer.isEmpty {
                    registrationStack[registrationStack.count - 1].buffer.removeLast()
                }
                return MamakazeKeyResult(committed: "", handled: true)
            }
        }
        var result = handleInner(key)
        if isRegistering {
            // 登録中は、確定文字列も変換できなかった生文字も、文書でなく
            // 登録バッファへ回す（英字モードの素通し文字も同様に拾う）
            if !result.committed.isEmpty {
                appendToRegistration(result.committed)
                result.committed = ""
            }
            if !result.handled, case .char(let ch) = key {
                appendToRegistration(String(ch))
                result.handled = true
            }
        }
        return result
    }

    private func handleInner(_ key: MamakazeKey) -> MamakazeKeyResult {
        if abbrevPreview != nil {
            return handleAbbrevPreview(key)
        }
        if abbrevActive {
            return handleAbbrev(key)
        }
        if triangleActive {
            return handleTriangle(key)
        }
        if codeMode {
            return handleCode(key)
        }
        switch mode {
        case .ascii:
            if case .ctrlJ = key {
                mode = .hiragana
                return MamakazeKeyResult(committed: "", handled: true)
            }
            return MamakazeKeyResult(committed: "", handled: false)

        case .zenkaku:
            switch key {
            case .ctrlJ:
                mode = .hiragana
                return MamakazeKeyResult(committed: "", handled: true)
            case .char(let ch):
                if let fw = MamakazeEngine.fullwidth(ch) {
                    return MamakazeKeyResult(committed: fw, handled: true)
                }
                return MamakazeKeyResult(committed: "", handled: false)
            case .space:
                return MamakazeKeyResult(committed: " ", handled: true)
            case .shiftSpace:
                return MamakazeKeyResult(committed: "　", handled: true)
            default:
                return MamakazeKeyResult(committed: "", handled: false)
            }

        case .hiragana, .katakana:
            switch key {
            case .ctrlJ:
                let flushed = flush()
                mode = .hiragana
                return MamakazeKeyResult(committed: flushed, handled: true)
            case .backspace:
                if pending.isEmpty { return MamakazeKeyResult(committed: "", handled: false) }
                pending.removeLast()
                return MamakazeKeyResult(committed: "", handled: true)
            case .escape:
                if pending.isEmpty { return MamakazeKeyResult(committed: "", handled: false) }
                pending = ""
                return MamakazeKeyResult(committed: "", handled: true)
            case .enter:
                if pending.isEmpty { return MamakazeKeyResult(committed: "", handled: false) }
                return MamakazeKeyResult(committed: flush(), handled: false)
            case .space:
                // Space は解放された（2026-12-03 本人決定）：かなモードでは
                // 打ちかけを確定してから半角空白を入れる。▽への入口は大文字
                let flushed = flush()
                return MamakazeKeyResult(committed: flushed + " ", handled: true)
            case .shiftSpace:
                // Shift+Space は全角空白（2026-12-03 本人決定）
                let flushed = flush()
                return MamakazeKeyResult(committed: flushed + "　", handled: true)
            case .char(let ch):
                return feedKana(ch)
            }
        }
    }

    // MARK: - コードモード（スタック21。設計は ime/CODE-TABLE-DESIGN.md）

    /// コードモード中のキー処理。打鍵列をコード表のトライで引き、
    /// 一致したら即確定する（モードは継続）。選択＝モードの形のため、
    /// Esc／Enter／Ctrl+J／BS はモードを抜けず、打鍵列の扱いだけが
    /// 変わる。大文字は「風呼び出し」：▽へ出て、▽が終わったら
    /// コードモードへ戻る
    private func handleCode(_ key: MamakazeKey) -> MamakazeKeyResult {
        guard let table = codeTable else {
            codeMode = false
            codeStrokes = ""
            return handleInner(key)
        }
        switch key {
        case .ctrlJ:
            // かな側のモードのまま居続ける。打鍵列だけ捨てる
            codeStrokes = ""
            mode = .hiragana
            return MamakazeKeyResult(committed: "", handled: true)
        case .escape:
            // 打鍵列を捨てるだけ（モードは抜けない）
            codeStrokes = ""
            return MamakazeKeyResult(committed: "", handled: true)
        case .backspace:
            if codeStrokes.isEmpty {
                // 削る打鍵列が無ければアプリへ素通しする（確定済みの
                // 文字を消せるように。かなモードの BS と同じ作法）
                return MamakazeKeyResult(committed: "", handled: false)
            }
            codeStrokes.removeLast()
            return MamakazeKeyResult(committed: "", handled: true)
        case .enter:
            // 打鍵列を捨ててアプリへ素通しする（モードは抜けない）
            codeStrokes = ""
            return MamakazeKeyResult(committed: "", handled: false)
        case .space, .shiftSpace:
            // 打鍵列が空で別表がある時だけ、別表の面を開く
            if codeStrokes.isEmpty && !table.annex.isEmpty {
                return MamakazeKeyResult(committed: "", handled: true, action: .openCodeAnnex)
            }
            return MamakazeKeyResult(committed: "", handled: true, action: .beep)
        case .char(let ch):
            if ch.isUppercase {
                // 風呼び出し：コードモードから▽へ出る。読みの構築は
                // コード表のまま（普遍ルール、詩風0.3b。当初は▽の中で
                // ローマ字に切り替わっていた）。▽が終わったらコード
                // モードへ戻る（cancelTriangle）
                codeResumeAfterTriangle = true
                codeMode = false
                codeStrokes = ""
                if pending.isEmpty {
                    return startCodeTriangle(first: ch)
                }
                // 打ちかけのローマ字が残っている時だけは、それを
                // 確定してからコード表の▽へ入る（モード自体が外から
                // 切り替えられた直後の端のケース）
                let flushed = flush()
                var result = startCodeTriangle(first: ch)
                result.committed = flushed
                return result
            }
            let s = codeStrokes + String(ch)
            switch table.stroke(s) {
            case .entry(let out):
                codeStrokes = ""
                return MamakazeKeyResult(committed: out, handled: true)
            case .prefix:
                codeStrokes = s
                return MamakazeKeyResult(committed: "", handled: true)
            case .dead:
                codeStrokes = ""
                return MamakazeKeyResult(committed: "", handled: true, action: .beep)
            }
        }
    }

    private func feedKana(_ ch: Character) -> MamakazeKeyResult {
        // 「/」は Abbrev モードの入口（SKK と同じ）。打ちかけは確定してから入る
        if ch == "/" {
            let flushed = flush()
            abbrevActive = true
            abbrevString = ""
            return MamakazeKeyResult(committed: flushed, handled: true)
        }
        // 大文字：L は全角英字モードへ（SKK と同じ例外）。
        // それ以外の大文字は▽に入る合図（2026-12-03 本人決定。SKK の本来の入り方）。
        // 打ちかけのローマ字は読みのバッファへ移し、大文字自身が読みの始まりになる
        if ch.isUppercase {
            if ch == "L" {
                let flushed = flush()
                mode = .zenkaku
                return MamakazeKeyResult(committed: flushed, handled: true)
            }
            triangleActive = true
            triRomaji += pending
            pending = ""
            let action = feedTriangle(ch)
            return MamakazeKeyResult(committed: "", handled: true, action: action)
        }
        // モードキー（未確定が無い時だけ横取りする）
        if pending.isEmpty {
            if ch == "l" {
                mode = .ascii
                return MamakazeKeyResult(committed: "", handled: true)
            }
            if ch == "q" {
                if mode == .hiragana {
                    mode = .katakana
                } else if qToggle {
                    mode = .hiragana
                }
                return MamakazeKeyResult(committed: "", handled: true)
            }
        }
        let combo = pending + String(ch)
        // 特殊鍵盤の呼び出し（fj／jf／dk／kd／kf）。ローマ字としても
        // my.rule の漢直としても成立しない組み合わせを横取りする
        if MamakazeEngine.specialCombos.contains(combo) {
            pending = ""
            return MamakazeKeyResult(committed: "", handled: true, action: .openSpecial(combo))
        }
        let buf = pending + String(ch)
        let attempt = convert(buf, finalize: false)
        var committed = attempt.committed
        var rest = attempt.rest
        // 変換の残りが句読点だけになったら、その場で確定する（n, → ん、 など）
        if rest == "," { committed += "、"; rest = "" }
        if rest == "." { committed += "。"; rest = "" }
        let viable = rest.isEmpty || prefixes.contains(rest)
            || (!rest.isEmpty && prefixes.contains(String(rest.prefix(1))))
        if !committed.isEmpty || viable {
            pending = rest
            return MamakazeKeyResult(committed: committed, handled: true)
        }
        // 進展なし：旧い未確定を確定してから、この文字を単独で処理する
        let flushed = flush()
        if ch == "," { return MamakazeKeyResult(committed: flushed + "、", handled: true) }
        if ch == "." { return MamakazeKeyResult(committed: flushed + "。", handled: true) }
        let solo = convert(String(ch), finalize: false)
        if !solo.committed.isEmpty && solo.rest.isEmpty {
            return MamakazeKeyResult(committed: flushed + solo.committed, handled: true)
        }
        if solo.rest == String(ch) && prefixes.contains(solo.rest) {
            pending = solo.rest
            return MamakazeKeyResult(committed: flushed, handled: true)
        }
        // どうにもならない文字（数字など）はアプリに渡して半角のまま入れる
        return MamakazeKeyResult(committed: flushed, handled: false)
    }

    /// 英小文字（a〜z）かどうか。変換の行き止まりで生で吐いてよいのは
    /// ローマ字の綴りを構成する文字だけ（0.30c。制御文字等は吐かない）
    static func isAsciiLower(_ c: Character) -> Bool {
        let scalars = c.unicodeScalars
        guard scalars.count == 1, let v = scalars.first else { return false }
        return v.value >= 0x61 && v.value <= 0x7A
    }

    static func fullwidth(_ ch: Character) -> String? {
        let scalars = ch.unicodeScalars
        guard scalars.count == 1, let v = scalars.first else { return nil }
        if v == " " { return "　" }
        if v.value >= 0x21 && v.value <= 0x7E {
            return String(UnicodeScalar(v.value + 0xFEE0)!)
        }
        return nil
    }
}

// MARK: - 変換セッションの読み構築部品（普遍ルール、詩風0.3b）

/// 面の絞り込み等、変換セッションの中で読みを組み立てる部品の口。
/// モデル（MamakazeModel）は方式を意識せずこの口だけを使う
/// （設計の正本は ime/MODEL-INTERFACE-DESIGN.md 第8節）
protocol SessionReadingBuilder {
    /// 打鍵を1つ受ける。raw は Shift を含む元の文字、normalized は
    /// 小文字化済みの文字（方式ごとにどちらを使うかが違う）
    mutating func feed(raw: Character, normalized: Character)
    /// 1単位消す。消すものが無ければ false（入力自体をやめる合図）
    mutating func backspace() -> Bool
    /// 適用に使う読み（確定形）
    var kana: String { get }
    /// 入力中の表示文字列（未変換の残りを含む）
    var displayText: String { get }
    /// 何も入力されていないか
    var isEmpty: Bool { get }
}

/// ローマ字の部品：打鍵列を貯めて、エンジンの規則で変換する
/// （従来の kanaFromRomaji の経路そのもの）
struct RomajiSessionReadingBuilder: SessionReadingBuilder {
    let engine: MamakazeEngine
    private(set) var raw = ""

    mutating func feed(raw: Character, normalized: Character) {
        self.raw.append(normalized)
    }

    mutating func backspace() -> Bool {
        if raw.isEmpty { return false }
        raw.removeLast()
        return true
    }

    var kana: String { engine.kanaFromRomaji(raw, finalize: true).committed }
    var displayText: String {
        let r = engine.kanaFromRomaji(raw, finalize: false)
        return r.committed + r.rest
    }
    var isEmpty: Bool { raw.isEmpty }
}

/// コード表の部品：打鍵をトライで引き、完成したエントリの出力を
/// 読みとして連結する（▽のコード構築と同じ作法）
struct CodeSessionReadingBuilder: SessionReadingBuilder {
    let table: CodeTable
    private(set) var strokes = ""
    private(set) var built = ""

    mutating func feed(raw: Character, normalized: Character) {
        let lowered = raw.lowercased()
        guard lowered.count == 1, let c = lowered.first else { return }
        let s = strokes + String(c)
        switch table.stroke(s) {
        case .entry(let out):
            built += out
            strokes = ""
        case .prefix:
            strokes = s
        case .dead:
            strokes = ""
        }
    }

    mutating func backspace() -> Bool {
        if !strokes.isEmpty { strokes.removeLast(); return true }
        if !built.isEmpty { built.removeLast(); return true }
        return false
    }

    var kana: String { built }
    var displayText: String { built + strokes }
    var isEmpty: Bool { built.isEmpty && strokes.isEmpty }
}
