import Foundation

// 純風モデル（第B段、v0.34）：読みを未確定で抱えて面で選ぶ、現行の
// 確定モデル。v0.33 まで GifuInputController の中にあった状態と判断を、
// 確定モデルの受け口（DeterminationModel）の裏側へそのまま移したもの。
// 挙動は移行前と完全に同じであることが第B段の条件。
//
// 移行の対応（元の関数との対応は ime/MODEL-INTERFACE-DESIGN.md 第6節）：
//   * client.insertText → ModelInstruction.insertText として返す
//   * postKeyEvent → ModelInstruction.postKeyEvent として返す
//   * refreshComposing／showFace → 状態の変更だけを行い、表示は本体が
//     markedText／faceRequest を読み直して行う。refreshComposing の
//     呼び出し箇所では markRefreshed() を呼び、「未確定表示を（空でも）
//     セットした」という事実だけを残す
//   * 辞書・属性表・記号表は ModelServices 越しに本体へ頼む

final class JunpuModel: DeterminationModel {

    weak var services: ModelServices?

    // MARK: - 状態（元はコントローラの変数）

    // かな入力部（差し替え口 KanaEngine の裏側）
    private var engine: any KanaEngine = RomajiEngine()
    private var currentEngineKind = "romaji"
    // JSON 配列エンジンが差さっている時に読み込んだ配列名（kanaLayout の値。
    // 配列の切り替え検出に使う。配列 JSON の第2段）
    private var currentLayoutName: String? = nil
    // 読み込みに失敗した配列名。同じ名前の間は再試行しない
    // （打鍵のたびに読み込み直して診断ログが溢れるのを防ぐ）
    private var failedLayoutName: String? = nil
    // 調から鍵盤呼び出しで一時的にローマ字へ移っている間は true
    private var inRomajiExcursion = false
    /// いま調エンジンが差さっているか（キー配線の切り替え用）
    private var isShirabeActive: Bool { engine is ShirabeEngine }
    /// いま JSON 配列エンジンが差さっているか（キー配線の切り替え用。
    /// 物理キーで判定するエンジンなので、記号キーの配線は調と同じに扱う）
    private var isJsonLayoutActive: Bool { engine is JsonLayoutEngine }
    /// キーボード種別の上書き（単体テスト用。詩風0.3e、スタック24）。
    /// JSON 配列エンジンを読み込む時にエンジン側へ渡す。実運用では
    /// nil のままで、エンジンが実効の種別（KeyboardKind.effective：
    /// 設定の手動上書き→自動判別）に従う（スタック25）
    var keyboardKindOverride: KeyboardKind? = nil

    /// このモデルが従う実効のキーボード種別（スタック25）
    private var effectiveKeyboardKind: KeyboardKind {
        keyboardKindOverride ?? .effective()
    }

    /// 記号の特殊キーの作法を文字でも引いてよいか。ANSI（と自動判別が
    /// 引けない不明）の時だけ true。JIS／ISO では作法は位置だけで引き、
    /// 文字ベースの振り分けはしない（J1：位置で統一。例：JIS の
    /// Shift+7 で出る「'」を長音として拾わないため）
    private var charSpecialKeysAllowed: Bool {
        switch effectiveKeyboardKind {
        case .ansi, .unknown: return true
        case .jis, .iso: return false
        }
    }

    private var faceReading = ""           // 面表示中の読み
    private var faces: [[String]] = []     // 現在の読みの面一覧（面→キー分の文字列）
    private var faceIndex: Int? = nil      // 面表示中ならその番号
    private var currentEntries: [(Int, String, String)] = []  // 絞り込みの作業対象（候補の実体）
    // 適用済みの絞り込み指定（読み「:」と部品「/」を、適用した順に混ぜて保持。v0.31 で統合）
    private enum AppliedTerm {
        case reading(String)               // 別読み（「:」）
        case component(ComponentFilter)    // 部品・部首（「/」）
    }
    private var appliedTerms: [AppliedTerm] = []
    // 入力中の絞り込み指定の種類（「:」で始めれば読み、「/」で始めれば部品。v0.31）
    private enum NarrowKind { case reading, component }
    private var narrowKind: NarrowKind = .reading
    private var narrowRomaji: String? = nil                   // 絞り込み読みの入力中なら、そのローマ字
    private var narrowEngine: (any KanaEngine)? = nil         // 絞り込み読みの専用入力部（今の入力方式が makeSessionEngine で出す。v0.28 で調用に新設、詩風0.3b で口1の共通の口へ）
    private var pendingBaseReading: String? = nil             // スペース前の絞り込みの基底読み（面を開く前）
    private var specialTitle: String? = nil                   // 特殊鍵盤表示中ならその見出し
    private var specialKind = ""                              // 特殊鍵盤の種類（fj／jf／dk／kd／kf）
    // 調の Z・X から特殊鍵盤を開いた時に引き継いだ読み（v0.30）
    private var specialBaseReading: String? = nil
    private var specialKeyOrders: [[Character]] = []          // 特殊鍵盤の面ごとのキー順
    private var alphabetMode = false                          // 英字モード中か（v0.23）

    // 処理中のキーの情報（元の currentShift／currentKeyCode）
    private var currentShift = false
    private var currentKeyCode: UInt16 = 0

    // 本体への指示の積み上げ（keyDown の間だけ有効）
    private var pendingInstructions: [ModelInstruction] = []
    // 直前に確定したため、未確定表示には触らない（元の commit() が
    // setMarkedText を呼ばなかったことの写し）
    private var suppressMarked = false
    // refreshComposing が呼ばれた（未確定表示を空でもセットした）
    private var markedRefreshed = false

    private func emit(_ instruction: ModelInstruction) {
        pendingInstructions.append(instruction)
    }

    private func markRefreshed() {
        markedRefreshed = true
        suppressMarked = false
    }

    // MARK: - 小物

    /// 現在の読み（変換できた分）と、未確定の残り。かな入力部から引く
    private var parsed: (kana: String, rest: String) {
        engine.reading
    }

    private var hasComposition: Bool {
        engine.hasInput
    }

    /// Enter で確定した時に、改行もアプリへ送るか（v0.23）。
    /// オプション enterSendsNewline（既定オン）
    private var enterSendsNewline: Bool {
        let d = UserDefaults.standard
        return d.object(forKey: "enterSendsNewline") == nil || d.bool(forKey: "enterSendsNewline")
    }

    private func toKatakana(_ s: String) -> String {
        let t = s.applyingTransform(.hiraganaToKatakana, reverse: false) ?? s
        // ゕ→ヵ・ゖ→ヶ は applyingTransform では変換されないため特例で足す
        // （2026-12-02 本人決定 (a)。ゐ→ヰ・ゑ→ヱ は変換される）
        return t.replacingOccurrences(of: "ゕ", with: "ヵ")
            .replacingOccurrences(of: "ゖ", with: "ヶ")
    }

    private func toFullwidthAscii(_ s: String) -> String {
        var out = ""
        for ch in s {
            if let v = ch.unicodeScalars.first?.value, (0x21 ... 0x7E).contains(v) {
                out += String(UnicodeScalar(v + 0xFEE0)!)
            } else {
                out.append(ch)
            }
        }
        return out
    }

    /// 保留中の「n」を「ん」に確定して区間を閉じる（かな入力部側の都合）
    private func sealPendingN() {
        engine.sealPendingN()
    }

    /// 字が適用済みの絞り込み指定を全部満たすか（読み・部品の AND）
    private func satisfiesTerms(_ ch: String) -> Bool {
        guard let services = services else { return false }
        return appliedTerms.allSatisfy { term in
            switch term {
            case .reading(let r):
                return services.readings(for: ch)?.contains(r) == true
            case .component(let f):
                return services.matches(ch, filter: f)
            }
        }
    }

    // MARK: - DeterminationModel：表示の読み出し

    var markedText: String? {
        if suppressMarked { return nil }
        if specialTitle != nil { return specialBaseReading ?? "" }
        if faceIndex != nil { return readingDisplay(base: faceReading) }
        if let base = pendingBaseReading { return readingDisplay(base: base) }
        if hasComposition { return parsed.kana + parsed.rest }
        if markedRefreshed { return "" }
        return nil
    }

    var faceRequest: FaceRequest? {
        guard let idx = faceIndex, let services = services else { return nil }
        // 分類はどちらも漢字面（詩風0.3b）：辞書の漢字面も特殊鍵盤も
        // 「漢字面を表示」の対象。表示の振り分けは本体のゲートが行い、
        // モデルの面セッション自体は表示の有無に影響されない
        if let title = specialTitle {
            let order = specialKeyOrders.indices.contains(idx) ? specialKeyOrders[idx] : services.keyOrder30
            return FaceRequest(title: title, cells: faces, keyOrder: order,
                               faceIndex: idx, totalFaces: faces.count,
                               cellStyles: nil, showsCloseButton: true,
                               specialKind: specialKind, category: .kanji)
        }
        return FaceRequest(title: readingDisplay(base: faceReading), cells: faces,
                           keyOrder: services.keyOrder,
                           faceIndex: idx, totalFaces: faces.count,
                           cellStyles: nil, showsCloseButton: false,
                           specialKind: nil, category: .kanji)
    }

    var panelRequest: FaceRequest? {
        guard faceIndex == nil, let services = services else { return nil }
        // JSON 配列エンジンのガイド面（配列 JSON の段階計画の第4段として
        // 見送っていた接続分。詩風0.3a で接続、2026-12-25。mini 実機確認で
        // TK-Code のガイド面が出なかった件への対処）。面が開いている間は
        // 常に出し、閉じている間は常時表示（ガイド面を表示）の
        // 時だけ基本面を出す
        if let json = engine as? JsonLayoutEngine {
            guard !alphabetMode, pendingBaseReading == nil else { return nil }
            guard json.isFaceOpen
                    || SettingsModel.guidePanelVisible(in: UserDefaults.standard)
            else { return nil }
            let info = json.panelInfo()
            return FaceRequest(title: info.title, cells: [info.cells],
                               keyOrder: json.panelKeyOrder,
                               faceIndex: 0, totalFaces: 1,
                               cellStyles: info.styles, showsCloseButton: false,
                               specialKind: nil, rowCounts: json.panelRowCounts,
                               category: .guide)
        }
        // 元の updateShirabePanel の条件（v0.28／v0.29）。常時表示の
        // 切り替えは詩風0.3b で「ガイド面を表示」（guidePanelVisible）
        // に一本化した（旧 shirabePanel は廃止）
        guard SettingsModel.guidePanelVisible(in: UserDefaults.standard),
              let shirabe = engine as? ShirabeEngine,
              !alphabetMode, pendingBaseReading == nil
        else { return nil }
        let info = shirabe.panelInfo()
        return FaceRequest(title: info.title, cells: [info.cells],
                           keyOrder: services.keyOrder30,
                           faceIndex: 0, totalFaces: 1,
                           cellStyles: info.styles, showsCloseButton: false,
                           specialKind: nil, category: .guide)
    }

    var isIdle: Bool {
        faceIndex == nil && narrowRomaji == nil && pendingBaseReading == nil
            && !hasComposition && !alphabetMode && !inRomajiExcursion
    }

    // MARK: - DeterminationModel：入口

    func keyDown(_ key: ModelKey) -> (consumed: Bool, instructions: [ModelInstruction]) {
        pendingInstructions = []
        suppressMarked = false
        markedRefreshed = false
        currentShift = key.shift
        currentKeyCode = key.keyCode
        syncEngineKind()
        let consumed = dispatch(key)
        return (consumed, pendingInstructions)
    }

    func flushAsKana() -> String? {
        // 元の Option+記号／Shift+' の分岐の「未確定を確定する」部分。
        // 確定の挿入は本体が行うため、ここでは取り出して初期化だけする
        if faceIndex != nil {
            let text = faceReading
            performCommit(text: text, emit: false)
            return text
        }
        if let base = pendingBaseReading {
            performCommit(text: base, emit: false)
            return base
        }
        if hasComposition {
            sealPendingN()
            let text = parsed.kana
            performCommit(text: text, emit: false)
            return text
        }
        return nil
    }

    func panelCloseRequested() -> [ModelInstruction] {
        pendingInstructions = []
        if specialTitle != nil {
            closeSpecial()
        }
        return pendingInstructions
    }

    func activate() {
        syncEngineKind()
    }

    func deactivate() -> [ModelInstruction] {
        // 英字モードは文書をまたいで持ち越さない（元の deactivateServer の
        // モデル側の部分）
        alphabetMode = false
        restoreEngineAfterExcursion()
        return []
    }

    // MARK: - キーの振り分け（元の handle() の Ctrl 以降）

    private func dispatch(_ key: ModelKey) -> Bool {
        // Ctrl+J 系の確定操作
        if key.control {
            return handleControl(key: key)
        }
        // 英字モード中は、かな変換を通さず打った文字をそのまま入れる（v0.23）
        if alphabetMode {
            return handleAlphabetMode(key: key)
        }
        // Shift+' ＝ 全角の「〜」（v0.18、本人の割り当て）
        if key.keyCode == 39 && key.shift {
            _ = commitPendingAsKana()
            emit(.insertText("〜"))
            return true
        }
        // 英数キー（102）＝ひらがな確定、かなキー（104）＝カタカナ確定
        if key.keyCode == 102 || key.keyCode == 104 {
            return commitAsKana(katakana: key.keyCode == 104)
        }
        let k = key.char

        if faceIndex != nil {
            // Shift+Space は1面戻る（面送りの逆向き）
            if k == " " && key.shift && narrowRomaji == nil {
                faceIndex = (faceIndex! + faces.count - 1) % faces.count
                return true
            }
            return handleWhileShowingFace(key: resolvedKeyChar(key))
        }

        // スペース前の絞り込み読みの入力中
        if narrowRomaji != nil {
            return handleComposingNarrowInput(key: resolvedKeyChar(key))
        }

        // スペースの半角／全角（v0.18a）。鍵盤が出ていない時だけ働く
        if key.keyCode == 49 {
            let swap = UserDefaults.standard.bool(forKey: "swapSpaceWidth")
            let wide = key.shift != swap
            if !hasComposition && pendingBaseReading == nil {
                // 未確定なし：半角／全角を自分で入れる
                emit(.insertText(wide ? "　" : " "))
                return true
            }
            if key.shift {
                // 入力中の Shift+Space：読みを確定してからスペースを入れる
                _ = commitPendingAsKana()
                emit(.insertText(wide ? "　" : " "))
                return true
            }
            // 入力中の単なる Space は従来どおり面を開く（下の switch へ）
        }

        // Shift+英字（v0.20）：オプション shiftAsAlphabet=true の時だけ、
        // 大文字をそのまま確定入力する（未確定があれば先に確定する）
        let chars = key.rawChars
        if UserDefaults.standard.bool(forKey: "shiftAsAlphabet"),
           chars.count == 1 && chars != k && chars.first!.isLetter {
            _ = commitPendingAsKana()
            emit(.insertText(chars))
            return true
        }

        // 部品指定の開始（v0.31）
        if k == "/" {
            if pendingBaseReading != nil {
                beginNarrowInput(kind: .component)
                markRefreshed()
                return true
            }
            if !isShirabeActive && !isJsonLayoutActive {
                let p = parsed
                if !p.kana.isEmpty && (p.rest.isEmpty || p.rest == "n") {
                    pendingBaseReading = p.kana + (p.rest == "n" ? "ん" : "")
                    engine.reset()
                    appliedTerms = []
                    beginNarrowInput(kind: .component)
                    markRefreshed()
                    return true
                }
                if !hasComposition {
                    pendingBaseReading = ""
                    appliedTerms = []
                    beginNarrowInput(kind: .component)
                    markRefreshed()
                    return true
                }
            }
        }

        // 記号の特殊キー（絞り込み「:」・促音「;」・長音「'」）は、
        // 文字ではなく位置（keyCode＋Shift）で引く（スタック25、
        // J1：位置で統一）。種別ごとの表で解決できた時は、その作法を
        // 先に処理する。解決できない時だけ従来の文字ベースの switch
        // へ進む（ANSI では従来どおり。JIS／ISO では文字ベースの
        // 特殊キーは引かない：charSpecialKeysAllowed の説明を参照）
        if let action = SymbolKeys.specialAction(kind: effectiveKeyboardKind,
                                                  keyCode: key.keyCode,
                                                  shift: key.shift) {
            switch action {
            case .narrowStart: return narrowColonAction()
            case .semicolonKey: return semicolonKeyAction()
            case .quoteKey: return quoteKeyAction(toEngine: true)
            }
        }

        switch k {
        case " ":
            // 多段シフト呼び出し（絞り込み指定があればそれも反映する）
            return openFace()
        case "\u{7F}": // BS
            return handleBackspaceKey()
        case "\r":
            // 絞り込み指定中は基底読みをひらがなで確定する
            if let base = pendingBaseReading {
                commitText(base)
                return enterSendsNewline ? false : true
            }
            // 未確定の文字が無い時はアプリへ返す
            if !hasComposition { return false }
            if !isShirabeActive && !isJsonLayoutActive {
                // 詩風（公開版）のローマ字では、Enter は本家「風」に倣って
                // 半角（英字）確定とする（2026-12-17 本人決定）。作法は
                // Ctrl+L の英字確定と同じで、打ったローマ字をそのまま確定
                // する。「ー」等で読みの区間が閉じている（sealedKana が
                // ある）場合は読みで確定する。改行は送らない。
                // 開発版の「ひらがな確定＋改行」は本人の個人仕様として
                // 開発版にだけ残る。公開版のこの経路では enterSendsNewline
                // は効かない（同オプションは面表示中・絞り込み指定中・
                // 英字モードの出口・調の Enter では従来どおり働く）。
                // JSON 配列エンジン使用中は対象外とし、開発版と同じ
                // ひらがな確定の経路に落とす（0.2 の決定はローマ字入力に
                // ついてのものだったため）
                let text = engine.sealedKana.isEmpty ? engine.pendingInput : parsed.kana
                commitText(text)
                return true
            }
            sealPendingN()
            let p = parsed
            // 変換できない文字だけの時は、何もしない（v0.23）
            if p.kana.isEmpty { return true }
            if !p.rest.isEmpty {
                // かな部分だけ確定して残りを残す。この場合は改行は送らない
                emit(.insertText(p.kana))
                engine.replace(sealed: "", pending: p.rest)
                markRefreshed()
                return true
            }
            commitText(p.kana)
            // 確定に加えて改行も送るかはオプション（enterSendsNewline、既定オン）
            return enterSendsNewline ? false : true
        case "\u{1B}":
            // 絞り込み指定の全取り消し（基底読みの入力に戻る）。
            // 指定が無ければアプリへ返す
            if let base = pendingBaseReading {
                engine.replace(sealed: base, pending: "")
                pendingBaseReading = nil
                appliedTerms = []
                markRefreshed()
                return true
            }
            return false
        case ":" where charSpecialKeysAllowed:
            // 文字ベースの絞り込み開始（ANSI だけ。位置ベースで解決
            // できた時は switch の前に処理済み。スタック25）
            return narrowColonAction()
        case ";" where charSpecialKeysAllowed:
            // 文字ベースの「;」（ANSI だけ。位置ベースで解決できた
            // 時は switch の前に処理済み。スタック25）
            return semicolonKeyAction()
        case "-":
            // 「-」は既定で半角マイナス（v0.18）。オプション
            // minusAsLongVowel=true で従来の音引きに戻る
            if !UserDefaults.standard.bool(forKey: "minusAsLongVowel") {
                _ = commitPendingAsKana()
                emit(.insertText("-"))
                return true
            }
            return quoteKeyAction(toEngine: false)
        case "'" where charSpecialKeysAllowed:
            // 文字ベースの長音（ANSI だけ。位置ベースで解決できた
            // 時は switch の前に処理済み。スタック25）
            return quoteKeyAction(toEngine: true)
        default:
            // 開発版にある本人の個人設定（入力中の q でカタカナ確定）は、詩風
            // （公開版）では 2026-12-01 の本人決定により外してある。ローマ字の
            // q は通常の文字として下の処理でエンジンへ渡る（開発版には残る）
            if k == "q", isShirabeActive, !currentShift,
               !engine.hasInput, narrowRomaji == nil, pendingBaseReading == nil {
                // 調の Q キー：「ガイド面を表示」のトグル（v0.30 で
                // shirabePanel のトグルとして導入し、詩風0.3b で
                // guidePanelVisible へ一本化）。状態はオプションに書く
                // だけで、表示は本体が panelRequest を読み直して行う
                let d = UserDefaults.standard
                d.set(!SettingsModel.guidePanelVisible(in: d),
                      forKey: SettingsModel.keyGuidePanelVisible)
                return true
            }
            if (k.count == 1 && k.first!.isLetter)
                || ((isShirabeActive || isJsonLayoutActive) && [";", ",", ".", "/"].contains(k))
                || (isJsonLayoutActive && k == "[")
                || (isJsonLayoutActive
                    && (engine as? JsonLayoutEngine)?.hasAnsiAssignment(forKeyCode: key.keyCode) == true)
                || (isJsonLayoutActive
                    && (engine as? JsonLayoutEngine)?.hasJisAssignment(forKeyCode: key.keyCode) == true) {
                // かな入力部へキーを渡す。特殊鍵盤の呼び出しの検出は
                // エンジン側の仕事で、指示として返ってくる（v0.26）。
                // JSON 配列では「[」（BracketLeft 位置）もかなキーになりうる。
                // 最後の2条件は種別専用の割り当て（keyCodeAnsi／
                // keyCodeJis。詩風0.3e スタック24／スタック25 第2段）：
                // 花の JisRo／JisYen へ ANSI の \ と = を割り当てる等
                // のためのもの。エンジン側で「いまの種別でそのキー
                // コードに種別割当が効く」時だけ回すので、JIS の
                // ］（42）や ＾（24）は従来どおり記号として処理される
                return sendToEngine(key: k, keyCode: key.keyCode)
            }
            if let symbol = services?.fullwidthSymbol(keyCode: key.keyCode,
                                                       shift: key.shift,
                                                       char: k) {
                // 記号・括弧：未確定分を確定してから全角で入れる
                _ = commitPendingAsKana()
                emit(.insertText(symbol))
                return true
            }
            if k.count == 1, k.first!.isNumber, hasComposition || pendingBaseReading != nil {
                // 数字（v0.20）：未確定がある時に数字を押したら、未確定分を
                // 確定してから数字をそのまま入れる
                _ = commitPendingAsKana()
                emit(.insertText(k))
                return true
            }
            return false
        }
    }

    /// 面表示中・絞り込み入力中のハンドラへ渡す文字。位置ベースで
    /// 特殊キーが解決できた時は、その作法の代表文字（":"／";"／"'"）
    /// を返す（ハンドラ側の文字ベースの振り分けに乗せるため）。
    /// 解決できず、かつ特殊文字が ANSI と違う位置から来た時は
    /// （JIS／ISO で ANSI の印字表と違う文字が来た時）、ANSI の
    /// 位置の文字へ読み替える。それ以外は来た文字のまま（スタック25）
    private func resolvedKeyChar(_ key: ModelKey) -> String {
        let kind = effectiveKeyboardKind
        if let action = SymbolKeys.specialAction(kind: kind,
                                                 keyCode: key.keyCode,
                                                 shift: key.shift) {
            switch action {
            case .narrowStart: return ":"
            case .semicolonKey: return ";"
            case .quoteKey: return "'"
            }
        }
        let k = key.char
        if (k == ":" || k == ";" || k == "'"),
           let ansi = SymbolKeys.ansiChar(keyCode: key.keyCode, shift: key.shift),
           ansi != k {
            return ansi
        }
        return k
    }

    /// 「:」の作法（スペース前の絞り込み開始）。dispatch の文字ベース
    /// の case から切り出したもの（スタック25で位置ベースと共通化）
    private func narrowColonAction() -> Bool {
        // スペース前の絞り込み開始。すでに基底読みがある時は読みの追加に回す
        if pendingBaseReading != nil {
            beginNarrowInput()
            markRefreshed()
            return true
        }
        let p = parsed
        if !p.kana.isEmpty && (p.rest.isEmpty || p.rest == "n") {
            pendingBaseReading = p.kana + (p.rest == "n" ? "ん" : "")
            engine.reset()
            appliedTerms = []
            beginNarrowInput()
            markRefreshed()
            return true
        }
        if hasComposition {
            sealPendingN()
            commitText(parsed.kana)
        }
        emit(.insertText("："))
        return true
    }

    /// 「;」の作法（促音「っ」）。dispatch の文字ベースの case から
    /// 切り出したもの（スタック25で位置ベースと共通化）
    private func semicolonKeyAction() -> Bool {
        // 調エンジン使用中は「;」はワ行の子音キー（エンジン側で処理する、v0.27）。
        // JSON 配列エンジンも物理キーで判定するので同じに扱う
        if isShirabeActive || isJsonLayoutActive {
            return sendToEngine(key: ";", keyCode: currentKeyCode)
        }
        // 「;」は既定で促音「っ」（v0.19）。オプション
        // semicolonAsSokuon=false で従来の全角セミコロン「；」に戻る
        if UserDefaults.standard.object(forKey: "semicolonAsSokuon") as? Bool ?? true {
            if let base = pendingBaseReading {
                commitText(base)
                emit(.insertText("っ"))
            } else if hasComposition {
                // 長音と同じ扱い：読みの一部として「っ」を足す
                engine.sealReading(appending: "っ")
                markRefreshed()
            } else {
                emit(.insertText("っ"))
            }
            return true
        }
        _ = commitPendingAsKana()
        emit(.insertText("；"))
        return true
    }

    /// 「'」の作法（長音「ー」）。dispatch の文字ベースの case から
    /// 切り出したもの（スタック25で位置ベースと共通化）。
    /// toEngine が true の時は、JSON 配列エンジン使用中に物理キー
    /// （Quote 位置）としてエンジン側で処理する（花の「リ」等）。
    /// 「-」（オプション minusAsLongVowel=true の時）からは
    /// toEngine=false で呼ばれる
    private func quoteKeyAction(toEngine: Bool) -> Bool {
        if toEngine, isJsonLayoutActive {
            return sendToEngine(key: "'", keyCode: currentKeyCode)
        }
        // 長音は読みの一部として扱う。未入力なら「ー」をそのまま入れる
        if !hasComposition {
            emit(.insertText("ー"))
            return true
        }
        engine.sealReading(appending: "ー")
        markRefreshed()
        return true
    }

    /// 未確定をひらがなで確定する（元の各分岐の「commit してから入れる」
    /// の共通部分）。確定したら true
    @discardableResult
    private func commitPendingAsKana() -> Bool {
        if faceIndex != nil {
            commitText(faceReading)
            return true
        }
        if let base = pendingBaseReading {
            commitText(base)
            return true
        }
        if hasComposition {
            sealPendingN()
            commitText(parsed.kana)
            return true
        }
        return false
    }

    /// 確定の実行（元の commit() のモデル側）。セッション状態を初期化する。
    /// 鍵盤のアンカーや表示の後片付けは本体の表示側が行う
    private func commitText(_ text: String) {
        performCommit(text: text, emit: true)
    }

    private func performCommit(text: String, emit shouldEmit: Bool) {
        if shouldEmit && !text.isEmpty {
            emit(.insertText(text))
        }
        engine.reset()
        restoreEngineAfterExcursion()
        faceReading = ""
        faces = []
        faceIndex = nil
        currentEntries = []
        appliedTerms = []
        narrowRomaji = nil
        pendingBaseReading = nil
        specialTitle = nil
        specialKind = ""
        specialBaseReading = nil
        specialKeyOrders = []
        alphabetMode = false
        suppressMarked = true
        markedRefreshed = false
    }

    // MARK: - 面を開く・絞り込み（スペース前）

    /// 面を開く。スペース前の絞り込み指定（pendingBaseReading）があれば、
    /// 基底読みの候補を適用済みの指定（読み・部品の AND）で絞ってから開く。
    /// 絞ると空になる場合は、絞らずに開いて指定を取り消す（行き止まりにしない）。
    /// 基底読みが空の時は「/」から始めた合成の入口で、候補は全字になる（v0.31）
    private func openFace() -> Bool {
        guard let services = services else { return false }
        if let base = pendingBaseReading {
            let all: [(Int, String, String)]
            if base.isEmpty {
                all = services.allEntries
            } else {
                guard let entries0 = services.entries(for: base), !entries0.isEmpty else { return false }
                all = entries0
            }
            var entries = all
            if !appliedTerms.isEmpty {
                let filtered = all.filter { satisfiesTerms($0.2) }
                if filtered.isEmpty {
                    appliedTerms = []
                } else {
                    entries = filtered
                }
            }
            currentEntries = entries
            faces = services.buildFaces(entries: entries)
            faceIndex = 0
            faceReading = base
            pendingBaseReading = nil
            narrowRomaji = nil
            return true
        }
        // 通常の呼び出し。保留中の「n」は「ん」に確定してから引く
        sealPendingN()
        let reading = parsed.kana
        if let entries = services.entries(for: reading), !entries.isEmpty {
            currentEntries = entries
            appliedTerms = []
            narrowRomaji = nil
            faces = services.buildFaces(entries: entries)
            faceIndex = 0
            faceReading = reading
            return true
        }
        return false
    }

    /// 絞り込み指定の入力を始める。kind は「:」で始めた読み指定か、
    /// 「/」で始めた部品指定か（v0.31）。専用の入力部は、今の入力
    /// 方式（かな入力部）に用意してもらう（普遍ルール：入力方式は
    /// 変換セッションの中でも変わらない。詩風0.3b）。モデルは方式の
    /// 種類を聞かず、返ってきた入力部（無ければローマ字の従来経路）
    /// だけを使うので、方式が増えてもモデル側の変更は要らない
    private func beginNarrowInput(kind: NarrowKind = .reading) {
        narrowKind = kind
        narrowRomaji = ""
        narrowEngine = engine.makeSessionEngine()
    }

    /// 入力中の絞り込み指定を取り出す（かな文字列）。入力中でなければ nil
    private func narrowInputKana() -> String? {
        guard let nr = narrowRomaji else { return nil }
        if let ne = narrowEngine { return ne.reading.kana }
        var (kana, rest) = Romaji.toKana(nr)
        if rest == "n" { kana += "ん"; rest = "" }
        return kana
    }

    /// 入力中の絞り込み指定を適用する。適用できたら true
    private func applyNarrowTerm() -> Bool {
        guard let kana = narrowInputKana() else { return false }
        narrowRomaji = nil
        narrowEngine = nil
        if kana.isEmpty { return false }
        switch narrowKind {
        case .reading:
            appliedTerms.append(.reading(kana))
            return true
        case .component:
            guard let filter = services?.resolveComponent(kana) else { return false }
            appliedTerms.append(.component(filter))
            return true
        }
    }

    /// スペース前の絞り込み読みの入力中のキー処理
    private func handleComposingNarrowInput(key: String) -> Bool {
        guard let nr = narrowRomaji else { return false }
        switch key {
        case " ":
            _ = applyNarrowTerm()
            return openFace()
        case "\r":
            commitText(pendingBaseReading ?? "")
            return enterSendsNewline ? false : true
        case ":":
            // 入力が空の時は、指定の種類を読みへ切り替えるだけ（v0.31）
            if narrowInputKana()?.isEmpty == true {
                beginNarrowInput()
            } else if applyNarrowTerm() {
                beginNarrowInput()
            }
            markRefreshed()
            return true
        case "/":
            // 部品指定への切り替え（v0.31）
            if narrowInputKana()?.isEmpty == true {
                beginNarrowInput(kind: .component)
            } else if applyNarrowTerm() {
                beginNarrowInput(kind: .component)
            }
            markRefreshed()
            return true
        case "\u{7F}":
            if var ne = narrowEngine {
                if ne.hasInput {
                    ne.backspace()
                    narrowEngine = ne
                } else {
                    narrowRomaji = nil
                    narrowEngine = nil
                }
                markRefreshed()
                return true
            }
            if nr.isEmpty {
                narrowRomaji = nil
            } else {
                narrowRomaji = String(nr.dropLast())
            }
            markRefreshed()
            return true
        case "\u{1B}":
            narrowRomaji = nil
            narrowEngine = nil
            markRefreshed()
            return true
        default:
            switch feedNarrowEngine(key: key, apply: {
                _ = applyNarrowTerm()
                return openFace()
            }) {
            case .applied(let r):
                return r
            case .fed:
                markRefreshed()
                return true
            case .notFed:
                break
            }
            if key.count == 1, key.first!.isLetter {
                narrowRomaji = nr + key
                markRefreshed()
            }
            // それ以外のキーは飲み込む
            return true
        }
    }

    /// 絞り込み読みの専用入力部へキーを渡した結果
    private enum NarrowFeedResult {
        case notFed          // 調の入力部が無い（ローマ字の従来処理へ）
        case fed             // エンジンが受けた（呼び出し側は表示を更新して返す）
        case applied(Bool)   // Enter 指示で適用まで進んだ（結果をそのまま返す）
    }

    /// 絞り込み読みを専用入力部で打っている時、キーをそちらへ渡し、返ってきた
    /// 指示を絞り込みの操作に読み替える
    private func feedNarrowEngine(key: String, apply: () -> Bool) -> NarrowFeedResult {
        guard var ne = narrowEngine else { return .notFed }
        let instructions = ne.keyDown(EngineKey(char: key, shift: currentShift, keyCode: currentKeyCode))
        narrowEngine = ne
        for instruction in instructions {
            switch instruction {
            case .backspace:
                if ne.hasInput {
                    ne.backspace()
                    narrowEngine = ne
                } else {
                    narrowRomaji = nil
                    narrowEngine = nil
                }
            case .cancel:
                narrowRomaji = nil
                narrowEngine = nil
            case .enter, .commit:
                return .applied(apply())
            case .openSpecial, .switchToRomaji:
                break
            }
        }
        return .fed
    }

    // MARK: - 面表示中のキー処理

    private func handleWhileShowingFace(key: String) -> Bool {
        guard let idx = faceIndex else { return false }
        // 特殊鍵盤が開いている時はそちらを優先する
        if specialTitle != nil {
            return handleSpecialKey(key: key)
        }
        // 絞り込み読みの入力中はそちらを優先する
        if narrowRomaji != nil {
            return handleNarrowInput(key: key)
        }
        guard let services = services else { return false }
        switch key {
        case " ":
            faceIndex = (idx + 1) % faces.count
            return true
        case "x":
            // 「x」は戻るキー（v0.21）だが、今の面の x のマスに文字が
            // 配されている時は、その文字の入力を優先する（v0.23）
            if let pos = services.keyOrder.firstIndex(of: Character("x")),
               faces[idx].indices.contains(pos), !faces[idx][pos].isEmpty {
                commitText(faces[idx][pos])
                return true
            }
            fallthrough
        case "\u{7F}":
            // 面表示中の BS：2面目以降では1面戻る。1面目では読みの末尾を
            // 消して未変換に戻る
            if idx > 0 {
                faceIndex = idx - 1
                return true
            }
            faceIndex = nil
            faces = []
            // 読みを未確定に戻して、末尾を1字消す（従来の動作）
            engine.replace(sealed: String(faceReading.dropLast()), pending: "")
            faceReading = ""
            currentEntries = []
            appliedTerms = []
            markRefreshed()
            return true
        case "\u{1B}":
            faceIndex = nil
            faces = []
            faceReading = ""
            currentEntries = []
            appliedTerms = []
            markRefreshed()
            return true
        case "\r":
            // 面表示中の Enter：読みをひらがなのまま確定する
            commitText(faceReading)
            return enterSendsNewline ? false : true
        case ":":
            // 複合読み（絞り込み）開始
            beginNarrowInput()
            return true
        case "/":
            // 部品指定の開始（v0.31）。ただし今の面の「/」のマスに文字が
            // 配されている時は、その文字の入力を優先する（v0.33、スタック12）
            if let pos = services.keyOrder.firstIndex(of: Character("/")),
               faces[idx].indices.contains(pos), !faces[idx][pos].isEmpty {
                commitText(faces[idx][pos])
                return true
            }
            beginNarrowInput(kind: .component)
            return true
        case "?":
            // Shift+/ ＝ いつでも部品指定を開始（v0.33、スタック12）
            beginNarrowInput(kind: .component)
            return true
        default:
            if key.count == 1, let pos = services.keyOrder.firstIndex(of: Character(key)),
               faces[idx].indices.contains(pos) {
                let ch = faces[idx][pos]
                if !ch.isEmpty {
                    commitText(ch)
                    return true
                }
            }
            // 面に無いキーはアプリへ漏らさず飲み込む
            if key.count == 1 { return true }
            return false
        }
    }

    /// 絞り込み指定の入力中（面表示中）のキー処理
    private func handleNarrowInput(key: String) -> Bool {
        guard let nr = narrowRomaji else { return false }
        switch key {
        case " ", "\r":
            _ = applyFaceTerm()
            return true
        case ":", "/":
            // 指定の連鎖（v0.31）
            let nextKind: NarrowKind = key == "/" ? .component : .reading
            if narrowInputKana()?.isEmpty == true {
                beginNarrowInput(kind: nextKind)
            } else if applyFaceTerm() {
                beginNarrowInput(kind: nextKind)
            }
            return true
        case "\u{7F}":
            if var ne = narrowEngine {
                if ne.hasInput {
                    ne.backspace()
                    narrowEngine = ne
                } else {
                    narrowRomaji = nil
                    narrowEngine = nil
                }
                return true
            }
            if nr.isEmpty {
                narrowRomaji = nil
            } else {
                narrowRomaji = String(nr.dropLast())
            }
            return true
        case "\u{1B}":
            narrowRomaji = nil
            narrowEngine = nil
            return true
        default:
            switch feedNarrowEngine(key: key, apply: { _ = applyFaceTerm(); return true }) {
            case .applied(let r):
                return r
            case .fed:
                return true
            case .notFed:
                break
            }
            if key.count == 1, key.first!.isLetter {
                narrowRomaji = nr + key
            }
            // それ以外のキーは飲み込む（面の選択等に漏らさない）
            return true
        }
    }

    /// 面表示中の絞り込み指定を適用する。戻り値は「入力が終わったか」。
    /// 絞ると空になる指定と、部品へ解釈できない言葉は適用せず、
    /// 入力中のままにする（打ち直せる）
    private func applyFaceTerm() -> Bool {
        guard narrowRomaji != nil, let kana = narrowInputKana() else { return true }
        guard let services = services else { return true }
        if kana.isEmpty {
            // 読みが無いまま確定したら、絞り込みの入力自体をやめる
            narrowRomaji = nil
            narrowEngine = nil
            return true
        }
        switch narrowKind {
        case .reading:
            let kept = currentEntries.filter { services.readings(for: $0.2)?.contains(kana) == true }
            if kept.isEmpty { return false }   // 空になる読みは適用しない
            currentEntries = kept
            appliedTerms.append(.reading(kana))
        case .component:
            guard let filter = services.resolveComponent(kana) else { return false }
            let kept = currentEntries.filter { services.matches($0.2, filter: filter) }
            if kept.isEmpty { return false }   // 空になる指定は適用しない
            currentEntries = kept
            appliedTerms.append(.component(filter))
        }
        faces = services.buildFaces(entries: currentEntries)
        faceIndex = 0
        narrowRomaji = nil
        narrowEngine = nil
        return true
    }

    /// 読みの表示文字列：基底読み＋適用済みの指定＋入力中の指定（v0.31）
    private func readingDisplay(base: String) -> String {
        var text = base
        for term in appliedTerms {
            switch term {
            case .reading(let r): text += ":" + r
            case .component(let f): text += "/" + f.label
            }
        }
        if let nr = narrowRomaji {
            let separator = narrowKind == .component ? "/" : ":"
            if let ne = narrowEngine {
                text += separator + ne.reading.kana
            } else {
                let (kana, rest) = Romaji.toKana(nr)
                text += separator + kana + rest
            }
        }
        return text
    }

    // MARK: - Ctrl 系・英字モード・Esc

    // Ctrl+文字のキーコード対応（US 配列）。確定操作に使う文字だけを載せる
    private static let ctrlKeycodeLetters: [UInt16: String] = [
        32: "u", 34: "i", 31: "o", 35: "p",
        38: "j", 40: "k", 37: "l", 41: ";", 5: "g",
    ]

    /// Ctrl+J 系の確定操作（SPEC 2.5）：
    ///   Ctrl+J = ひらがな確定、Ctrl+K = カタカナ確定、
    ///   Ctrl+L = 英字確定（打ったローマ字そのまま）、Ctrl+Shift+L = 全角英字確定。
    ///   面表示中の Ctrl+L はひらがな確定として扱う。
    /// v0.21：上の段（Ctrl+U／I／O／P）でも同じ変換が利く。オプション ctrlRowMode で
    ///   "both"（両方、既定）／"jkl"（下段のみ）／"uiop"（上段のみ）を選ぶ
    private func handleControl(key: ModelKey) -> Bool {
        // v0.22：Ctrl+文字の判定はキーコード基準が主。表に無い文字だけ
        // 修飾なし文字に落とす
        let c = Self.ctrlKeycodeLetters[key.keyCode] ?? key.rawIgnoringModifiers
        services?.diagLog("ctrl keyCode=\(key.keyCode) chars=\(key.rawIgnoringModifiers) -> c=\(c)")
        let d = UserDefaults.standard
        // 英字モード中（v0.23）：Ctrl+J で抜ける。Ctrl+G は Esc 相当へ
        if alphabetMode {
            if c == "j" {
                alphabetMode = false
                return true
            }
            if c != "g" { return false }
        }
        // Ctrl+G＝Esc 相当（v0.22）。オプション ctrlGAsEscape（既定オン）
        if c == "g" {
            let on = d.object(forKey: "ctrlGAsEscape") == nil || d.bool(forKey: "ctrlGAsEscape")
            return on ? handleEscapeKey() : false
        }
        var action: String? = nil
        for (defaultsKey, canonical) in [("ctrlFnHiragana", "j"), ("ctrlFnKatakana", "k"),
                                         ("ctrlFnAlpha", "l"), ("ctrlFnFullAlpha", ";")] {
            if let assigned = d.string(forKey: defaultsKey), assigned.count == 1, assigned == c {
                action = canonical
                break
            }
        }
        if action == nil {
            let mode = d.string(forKey: "ctrlRowMode") ?? "both"
            let uiopMap: [String: String] = ["u": "j", "i": "k", "o": "l", "p": ";"]
            if let mapped = uiopMap[c] {
                if mode != "jkl" { action = mapped }
            } else if ["j", "k", "l", ";"].contains(c) {
                if mode != "uiop" { action = c }
            }
        }
        switch action {
        case "j":
            return commitAsKana(katakana: false)
        case "k":
            return commitAsKana(katakana: true)
        case "l":
            if faceIndex != nil {
                return commitAsKana(katakana: false)
            }
            if let base = pendingBaseReading {
                // 絞り込みの基底読みがある時は、ひらがなで確定してから英字モードへ（v0.23）
                commitText(base)
                alphabetMode = true
                return true
            }
            if !hasComposition {
                // 英字モードへ入る（v0.23）
                alphabetMode = true
                return true
            }
            var text = engine.sealedKana.isEmpty ? engine.pendingInput : parsed.kana
            if key.shift {
                text = toFullwidthAscii(text)
            }
            commitText(text)
            return true
        case ";":
            // Ctrl+; = 全角英字確定（2026-11-28 本人希望）
            if faceIndex != nil {
                return commitAsKana(katakana: false)
            }
            if let base = pendingBaseReading {
                commitText(base)
                return true
            }
            if !hasComposition { return false }
            let text = engine.sealedKana.isEmpty ? engine.pendingInput : parsed.kana
            commitText(toFullwidthAscii(text))
            return true
        default:
            return false
        }
    }

    /// 英字モード中のキー処理（v0.23）。かな変換を通さず、打った文字を
    /// そのまま確定文字として入れる。BS はアプリへ返す。
    /// Esc で抜け、Enter で抜ける（改行は enterSendsNewline に従う）。
    /// Ctrl+J でも抜ける（handleControl 側）
    private func handleAlphabetMode(key: ModelKey) -> Bool {
        switch key.keyCode {
        case 51: // BS：確定済み文字の削除はアプリへ
            return false
        case 53: // Esc：モードを抜ける
            alphabetMode = false
            return true
        case 36, 76: // Enter：モードを抜ける。改行はオプションに従う
            alphabetMode = false
            return enterSendsNewline ? false : true
        default:
            break
        }
        let chars = key.rawChars
        if chars.count == 1, let v = chars.unicodeScalars.first?.value,
           (0x20 ... 0x7E).contains(v) {
            emit(.insertText(chars))
            return true
        }
        return false
    }

    /// Esc と同じ働きを、現在の状態に合わせて行う（Ctrl+G の受け口、v0.22）
    private func handleEscapeKey() -> Bool {
        if alphabetMode {
            alphabetMode = false
            return true
        }
        if specialTitle != nil {
            closeSpecial()
            return true
        }
        if narrowRomaji != nil {
            narrowRomaji = nil
            if faceIndex == nil {
                markRefreshed()
            }
            return true
        }
        if faceIndex != nil {
            faceIndex = nil
            faces = []
            faceReading = ""
            currentEntries = []
            appliedTerms = []
            markRefreshed()
            return true
        }
        if let base = pendingBaseReading {
            engine.replace(sealed: base, pending: "")
            pendingBaseReading = nil
            appliedTerms = []
            markRefreshed()
            return true
        }
        return false
    }

    /// ひらがな／カタカナでの確定。Ctrl+J／K と英数／かなキーで共用する。
    /// 未確定が無い時は何もせずアプリへ返す。
    /// 変換できないローマ字が混ざっていても、表示されている文字列のまま
    /// 全部確定する（v0.29、スタック2）
    private func commitAsKana(katakana: Bool) -> Bool {
        if faceIndex != nil {
            let text = katakana ? toKatakana(faceReading) : faceReading
            commitText(text)
            return true
        }
        if !hasComposition { return false }
        sealPendingN()
        let p = parsed
        if p.kana.isEmpty && p.rest.isEmpty { return true }
        let kanaText = katakana ? toKatakana(p.kana) : p.kana
        commitText(kanaText + p.rest)
        return true
    }

    // MARK: - かな入力部の差し替えとエンジンからの指示

    /// オプション kanaEngine の選択にエンジンを合わせる。未確定や面が
    /// ある間は差し替えず、素の状態の打鍵で切り替わる。
    /// "json" の時は kanaLayout（配列名。既定は花）で選んだ JSON 配列を
    /// 読み込む。読めない・検証で弾かれた場合はローマ字に落として
    /// 診断ログに残す（ime/LAYOUT-JSON-DESIGN.md 5節）
    private func syncEngineKind() {
        let raw = UserDefaults.standard.string(forKey: "kanaEngine")
        let want = raw == "shirabe" ? "shirabe" : (raw == "json" ? "json" : "romaji")
        let wantLayout = UserDefaults.standard.string(forKey: "kanaLayout") ?? "hana"
        if want == currentEngineKind {
            // JSON 配列のまま配列名だけが変わった時も、切り替えの対象にする
            guard want == "json", wantLayout != currentLayoutName else { return }
        }
        if want == "json", wantLayout == failedLayoutName {
            return   // 読み込み失敗済みの配列は、名前が変わるまで再試行しない
        }
        guard faceIndex == nil, narrowRomaji == nil, pendingBaseReading == nil,
              !hasComposition, !alphabetMode, !inRomajiExcursion else { return }
        if want == "json" {
            if var loaded = JsonLayoutEngine.load(named: wantLayout) {
                loaded.keyboardKindOverride = keyboardKindOverride
                engine = loaded
                currentEngineKind = "json"
                currentLayoutName = wantLayout
                failedLayoutName = nil
            } else {
                services?.diagLog("JsonLayoutEngine: 配列「\(wantLayout)」を読み込めず、ローマ字に落とした")
                engine = RomajiEngine()
                currentEngineKind = "romaji"
                currentLayoutName = nil
                failedLayoutName = wantLayout
            }
            return
        }
        currentEngineKind = want
        currentLayoutName = nil
        failedLayoutName = nil
        if want == "shirabe" {
            engine = ShirabeEngine()
        } else {
            engine = RomajiEngine()
        }
    }

    /// かな入力部へキーを渡し、返ってきた指示を処理する
    private func sendToEngine(key: String, keyCode: UInt16) -> Bool {
        let instructions = engine.keyDown(EngineKey(char: key, shift: currentShift, keyCode: keyCode))
        for instruction in instructions {
            switch instruction {
            case .openSpecial(let kind):
                // 絞り込みの基底読みがある間は、従来どおり呼び出しに使わない。
                // 調の Z・X から開く時は、読みを引き継ぐ（fromShirabe、v0.30）
                if pendingBaseReading == nil {
                    openSpecial(kind: kind, fromShirabe: isShirabeActive)
                    return true
                }
            case .backspace:
                // 未確定側で消せるものが無い時は、確定済みの文字を消す
                // BS を合成して送る（v0.28 修正）
                if !handleBackspaceKey() {
                    emit(.postKeyEvent(keyCode: 51))
                }
                return true
            case .enter:
                return handleEngineEnter()
            case .commit:
                return handleEngineCommit()
            case .cancel:
                // 取り消すものが無い時も打鍵は飲み込む
                _ = handleEngineCancel()
                return true
            case .switchToRomaji:
                switchToRomajiEngine()
            }
        }
        markRefreshed()
        return true
    }

    /// BS キーの処理（物理キーと、調の ◇左→◇左 の指示で共用）
    private func handleBackspaceKey() -> Bool {
        // 絞り込み指定の取り消し：適用済みがあれば最後の1つを外し、
        // 無ければ基底読みの入力に戻る
        if let base = pendingBaseReading {
            if !appliedTerms.isEmpty {
                appliedTerms.removeLast()
            } else {
                engine.replace(sealed: base, pending: "")
                pendingBaseReading = nil
            }
            markRefreshed()
            return true
        }
        // 未確定の文字が無い時はアプリへ返す
        if !hasComposition { return false }
        engine.backspace()
        markRefreshed()
        return true
    }

    /// 調の ◇右→◇右（Enter 指示）：読みを確定し、改行は共通オプションに従う。
    /// 改行は合成イベントで送る（v0.28 修正）
    private func handleEngineEnter() -> Bool {
        if let base = pendingBaseReading {
            commitText(base)
            if enterSendsNewline { emit(.postKeyEvent(keyCode: 36)) }
            return true
        }
        if !hasComposition {
            // 打つものが無い時は、改行そのものを送る
            if enterSendsNewline { emit(.postKeyEvent(keyCode: 36)) }
            return true
        }
        let p = parsed
        if p.kana.isEmpty {
            // 保留中の子音だけの時は、保留を捨てて改行を送る
            engine.reset()
            markRefreshed()
            if enterSendsNewline { emit(.postKeyEvent(keyCode: 36)) }
            return true
        }
        // 調では変換できない残り（rest）は常に空なので、かなをそのまま確定する
        commitText(p.kana)
        if enterSendsNewline { emit(.postKeyEvent(keyCode: 36)) }
        return true
    }

    /// 調の S3 で句読点を選んだ時（commit 指示、v0.32 スタック10）：
    /// 読みを句読点まで含めてそのまま確定する。改行は送らない
    private func handleEngineCommit() -> Bool {
        if let base = pendingBaseReading {
            commitText(base)
            return true
        }
        if !hasComposition { return true }
        let p = parsed
        if p.kana.isEmpty {
            // 句読点が足された後なので通常は来ない。保留だけの状態なら
            // 捨てて表示を戻す
            engine.reset()
            markRefreshed()
            return true
        }
        commitText(p.kana)
        return true
    }

    /// 調の ◇右→◇左（取消指示）：本体の Esc と同じ作法で取り消す
    private func handleEngineCancel() -> Bool {
        if let base = pendingBaseReading {
            engine.replace(sealed: base, pending: "")
            pendingBaseReading = nil
            appliedTerms = []
            markRefreshed()
            return true
        }
        if !hasComposition { return false }
        engine.reset()
        markRefreshed()
        return true
    }

    /// 調の ◇左→◇右（鍵盤呼び出し）：読みを引き継いでローマ字へ一時移行する
    private func switchToRomajiEngine() {
        guard currentEngineKind == "shirabe", !inRomajiExcursion else { return }
        let kana = engine.reading.kana
        var romaji = RomajiEngine()
        romaji.replace(sealed: kana, pending: "")
        engine = romaji
        inRomajiExcursion = true
        markRefreshed()
    }

    /// 鍵盤呼び出しの一時移行から調へ戻る（鍵盤が閉じた時・確定した時）
    private func restoreEngineAfterExcursion() {
        guard inRomajiExcursion else { return }
        inRomajiExcursion = false
        engine = ShirabeEngine()
    }

    // MARK: - 特殊鍵盤（FJ／JF／DK／KD／KF）

    /// 特殊鍵盤を開く。配置の実体は本体が用意する（ModelServices）。
    /// fromShirabe（調の Z・X から開く、v0.30）は、エンジンをリセットせず
    /// 読みを引き継ぐ
    private func openSpecial(kind: String, fromShirabe: Bool = false) {
        guard let services = services,
              let spec = services.specialFaces(kind: kind) else { return }
        specialKind = kind
        if fromShirabe {
            let kana = engine.reading.kana
            specialBaseReading = kana.isEmpty ? nil : kana
        } else {
            specialBaseReading = nil
        }
        faces = spec.faces
        specialKeyOrders = spec.keyOrders
        specialTitle = spec.title
        if !fromShirabe {
            engine.reset()
        }
        faceReading = ""
        faceIndex = 0
    }

    private func closeSpecial() {
        faceIndex = nil
        faces = []
        specialTitle = nil
        specialKind = ""
        specialBaseReading = nil
        specialKeyOrders = []
        restoreEngineAfterExcursion()
        markRefreshed()
    }

    /// 特殊鍵盤の面が「選んでも開いたまま」かどうか（v0.21 で面ごとに分けた）。
    /// DK は 1〜3面目が連続入力、4面目以降は1文字入れたら閉じる。
    /// オプション specialKeepOpen=true が全ての特殊鍵盤に効く（呼び出し側で判定）
    private func specialStaysOpen(kind: String, face: Int) -> Bool {
        switch kind {
        case "dk": return face < 3
        default: return false
        }
    }

    /// 特殊鍵盤表示中のキー処理。Space は面送り、BS／ESC／Enter で閉じる
    /// （DK は BS・Enter・Tab をアプリへ通す、v0.24）。
    /// KD では Shift+キーで大文字になる
    private func handleSpecialKey(key: String) -> Bool {
        guard let idx = faceIndex else { return false }
        switch key {
        case " ":
            faceIndex = (idx + 1) % faces.count
            return true
        case "\u{1B}":
            closeSpecial()
            return true
        case "\u{7F}", "\r", "\t":
            if specialKind == "dk" {
                // DK 表示中は BS・Enter・Tab をアプリへそのまま通す（v0.24）
                return false
            }
            if key == "\t" { return true }   // DK 以外では Tab は従来どおり無反応
            closeSpecial()
            return true
        default:
            if specialKind == "dk", idx == 0 {
                // DK テンキー面の動作マス（v0.24）：E＝Enter、T＝BS、Y＝Tab。
                // 文字として入れるのではなく、キーイベントを送ってアプリに
                // 処理させる
                switch key {
                case "e": emit(.postKeyEvent(keyCode: 36)); return true
                case "t": emit(.postKeyEvent(keyCode: 51)); return true
                case "y": emit(.postKeyEvent(keyCode: 48)); return true
                default: break
                }
            }
            if specialKind == "dk", key.count == 1, key.first?.isNumber == true {
                // DK 表示中は最上段の数字キーでもその数字がそのまま入る（v0.24）。
                // 調から読みを引き継いでいる時は、読みごと確定する（v0.30）
                var digit = key
                if let base = specialBaseReading {
                    digit = base + digit
                    specialBaseReading = nil
                    engine.reset()   // 読みは確定済み。エンジン側も空にする
                }
                emit(.insertText(digit))
                return true
            }
            guard let services = services else { return false }
            let order = specialKeyOrders.indices.contains(idx) ? specialKeyOrders[idx] : services.keyOrder30
            if key.count == 1, let pos = order.firstIndex(of: Character(key)),
               faces[idx].indices.contains(pos) {
                var s = faces[idx][pos]
                if !s.isEmpty {
                    if specialKind == "kd", currentShift {
                        s = s.uppercased()
                    }
                    if let base = specialBaseReading {
                        // 調から読みを引き継いで開いた特殊鍵盤（v0.30）：
                        // 未確定表示の読みを、選んだ文字と一緒に確定する
                        s = base + s
                        specialBaseReading = nil
                        engine.reset()   // 読みは確定済み。エンジン側も空にする
                    }
                    emit(.insertText(s))
                    if !specialStaysOpen(kind: specialKind, face: idx),
                       !UserDefaults.standard.bool(forKey: "specialKeepOpen") {
                        closeSpecial()
                    }
                    return true
                }
            }
            if key.count == 1 { return true }
            return false
        }
    }
}
