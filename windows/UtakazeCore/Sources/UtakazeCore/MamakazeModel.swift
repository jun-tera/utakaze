import Foundation

// 儘風モデル（受け口 第C段）：SKK 式の確定モデル。かなは打つそばから
// 即確定し、漢字変換は ▽モードだけが面を使う（中核＝MamakazeEngine）。
// 純風モデル（JunpuModel）と同じ受け口（DeterminationModel）に差さる
// 第2のモデルで、切り替えは UserDefaults の determinationModel キー
// （C6 で配線。本体はコントローラ生成時に読む）。
//
// 純風モデルとの作法の違い：
//   * 未確定表示は中核の markedText() をそのまま返す（儘風.app が
//     毎打鍵 refreshMarked していた写し。nil は返さない）
//   * かな入力部（口1）は使わない。中核が自前の変換（基本表＋
//     my.rule）を内蔵するため、kanaEngine オプションは効かない
//     （第C段の前提。STAGE-C-ANALYSIS 第3節4）
//   * モデル固有の設定（my.rule のパス等）はモデルが自分で読む
//
// 段階：C1＝中核の移入、C2＝骨格（キー変換・委譲・即確定・markedText）
//       C3＝漢字面と絞り込み、C4＝Abbrev と登録、C5＝特殊鍵盤、
//       C6＝切り替え配線と本体の小改修。C1〜C6 は 2026-12-21 に
//       実装済み（詩風 0.3 への積み。実施記録は
//       STAGE-C-ANALYSIS.md の末尾）

final class MamakazeModel: DeterminationModel {

    weak var services: ModelServices?

    private var engine: MamakazeEngine
    private var userDictionary: MamakazeUserDictionary

    // 引数で明示された設定は、activate 時の UserDefaults 同期の対象外
    // （テスト・組み込み側の指定を、設定画面の変更で上書きしないため）
    private let explicitPaths: Bool
    private let explicitAzik: Bool
    private let explicitCodeTable: Bool
    private var ruleFilePathUsed: String
    private var userDictionaryPathUsed: String
    private let settings: SettingsStore

    /// パスの解決順：引数（テスト用）→ 設定 → 既定
    /// （~/Library/Application Support/Utakaze/、2026-12-21 本人決定。
    /// 従来の AquaSKK 共有 my.rule 等を使いたい時は UserDefaults の
    /// mamakazeRuleFilePath／mamakazeUserDictionaryPath で指す）
    private static func resolveRuleFilePath(_ arg: String?, in store: SettingsStore) -> String {
        arg ?? store.string(forKey: "mamakazeRuleFilePath")
            ?? ResourceLocators.current.userDataDirectory.appendingPathComponent("my.rule").path
    }

    private static func resolveUserDictionaryPath(_ arg: String?, in store: SettingsStore) -> String {
        arg ?? store.string(forKey: "mamakazeUserDictionaryPath")
            ?? ResourceLocators.current.userDataDirectory.appendingPathComponent("user-dictionary.txt").path
    }

    /// AZIK の有効／無効は UserDefaults の mamakaze.azikEnabled
    /// （2026-12-21 本人決定。切り替えは入力メニューからも行う）。
    /// コード表（スタック21）の選択は UserDefaults の mamakaze.codeTable
    /// （"tcode"／"tut"。未設定＝なし）
    init(ruleFilePath: String? = nil, userDictionaryPath: String? = nil,
         azikEnabled: Bool? = nil, azikRulePath: String? = nil,
         codeTable: CodeTable? = nil,
         settings: SettingsStore = SettingsStores.current) {
        self.settings = settings
        let d = settings
        let azik = azikEnabled ?? d.bool(forKey: "mamakaze.azikEnabled")
        explicitPaths = ruleFilePath != nil || userDictionaryPath != nil
        explicitAzik = azikEnabled != nil
        explicitCodeTable = codeTable != nil
        ruleFilePathUsed = Self.resolveRuleFilePath(ruleFilePath, in: settings)
        userDictionaryPathUsed = Self.resolveUserDictionaryPath(userDictionaryPath, in: settings)
        let table = codeTable
            ?? d.string(forKey: "mamakaze.codeTable").flatMap { CodeTable.load(name: $0, settings: settings) }
        engine = MamakazeEngine(ruleFilePath: ruleFilePathUsed,
                                azikEnabled: azik, azikRulePath: azikRulePath,
                                codeTable: table)
        userDictionary = MamakazeUserDictionary(filePath: userDictionaryPathUsed)
    }

    /// AZIK の切り替えを設定から読み直して反映する
    /// （入力メニューの項目から呼ばれる）
    func applyAzikSetting() {
        let on = settings.bool(forKey: "mamakaze.azikEnabled")
        if on != engine.azikEnabled {
            engine.setAzikEnabled(on)
        }
    }

    /// コード表の選択を設定から読み直して反映する
    /// （入力メニューの項目から呼ばれる。詩風0.3c）。設定画面の配列
    /// リストと同じ保存キー（mamakaze.codeTable）を読み、activate の
    /// syncSettings と同じ適用をその場で行う。引数で明示された
    /// コード表（単体テスト用）は defaults に引きずられない
    func applyCodeTableSetting() {
        guard !explicitCodeTable else { return }
        let want = settings.string(forKey: "mamakaze.codeTable")
        if want != engine.codeTable?.name {
            engine.setCodeTable(want.flatMap { CodeTable.load(name: $0, settings: settings) })
        }
    }

    /// 入力メニューの「my.rule を再読み込み」の実装
    /// （DeterminationModel の任意要件）
    func reloadModelResources() {
        engine.reloadAllRules()
    }

    // MARK: - 面セッションの状態（儘風コントローラから移した作法、C3〜C5）

    private var faces: [[String]] = []
    private var faceIndex: Int? = nil
    private var faceReading = ""

    // Abbrev 候補面の状態（C4）。見出し（"/略語"）が入っている間は Abbrev 面
    private var abbrevTitle: String? = nil
    private var abbrevDeleteMode = false   // Abbrev 面の削除モード

    // 特殊鍵盤の状態（C5）
    private var specialTitle: String? = nil
    private var specialKind = ""
    private var specialKeyOrders: [[Character]] = []

    // コード表の別表（スタック21）。見出しが入っている間は別表の面
    private var codeAnnexTitle: String? = nil
    private var codeAnnexKeyOrder: [Character] = []

    // コードモードでキーをアプリへ素通しする回だけ、バナー
    // （【表名】）の未確定表示を空にする（詩風0.3b）。素通しの瞬間に
    // 未確定文字列が残っていると、アプリ側がバナーを確定文字列と
    // して取り込んでしまう（TUT で BS を打つと文字化けする、という
    // mini 実機報告への対処）。keyDown の入口で毎回落とす一回限り
    private var suppressMarked = false

    // 絞り込みの状態（C3。面表示中に「:」＝読み、「/」「?」＝部品で開始）
    private var currentEntries: [(Int, String, String)] = []  // 絞り込みの作業対象
    private enum AppliedTerm {
        case reading(String)               // 読み（「:」）
        case component(ComponentFilter)    // 部品・部首（「/」）
    }
    private var appliedTerms: [AppliedTerm] = []  // 適用済みの指定（適用順に保持）
    private enum NarrowKind { case reading, component }
    private var narrowKind: NarrowKind = .reading  // 入力中の指定の種類
    // 絞り込みの入力中なら、その読み構築部品（普遍ルール：読みの構築は
    // 変換セッションの中でも今の入力方式が担う。エンジンが
    // makeSessionReadingBuilder で出し、モデルは方式を聞かない。詩風0.3b）
    private var narrowBuilder: (any SessionReadingBuilder)? = nil

    // MARK: - 本体への指示の積み上げ（keyDown／deactivate の間だけ有効）

    private var pendingInstructions: [ModelInstruction] = []

    private func emit(_ instruction: ModelInstruction) {
        pendingInstructions.append(instruction)
    }

    /// 確定文字列の出口（儘風コントローラの emitText の写し）。
    /// 登録中は文書でなく登録バッファへ回す。中核の handle() は
    /// 登録中の committed を自分でバッファへ回して空にするので、
    /// ここを通るのは面の選択結果などモデル側が出す文字列が主
    private func emitText(_ text: String) {
        if text.isEmpty { return }
        if engine.isRegistering {
            engine.appendToRegistration(text)
        } else {
            emit(.insertText(text))
        }
    }

    // MARK: - DeterminationModel：表示の読み出し

    var markedText: String? {
        // 素通しの回は未確定表示を空にして組成を解く（suppressMarked）
        if suppressMarked { return "" }
        // 特殊鍵盤の表示中は文書側に未確定を出さない（儘風の作法）
        if specialTitle != nil { return "" }
        return engine.markedText()
    }

    var faceRequest: FaceRequest? {
        guard let services = services else { return nil }
        guard let idx = faceIndex else {
            // 面セッションが無い間は、コードモードのガイド面を出す
            // （表示専用。キーは打鍵列として流れ続ける。スタック21）
            return codeGuideFaceRequest()
        }
        if let title = codeAnnexTitle {
            // コード表の別表はガイド面の分類（詩風0.3b）
            return FaceRequest(title: title, cells: faces,
                               keyOrder: codeAnnexKeyOrder,
                               faceIndex: idx, totalFaces: faces.count,
                               cellStyles: nil, showsCloseButton: false,
                               specialKind: nil, category: .guide)
        }
        if let title = abbrevTitle {
            // Abbrev 面：セルは「大」（46pt、横だけ1.5倍＝69pt。
            // 候補の文字が小さくて読めないための本人の指示）
            return FaceRequest(title: abbrevDeleteMode ? "【削除】" + title : title,
                               cells: faces, keyOrder: services.keyOrder,
                               faceIndex: idx, totalFaces: faces.count,
                               cellStyles: nil, showsCloseButton: false,
                               specialKind: nil, cellSize: 46, cellWidth: 69)
        }
        if let title = specialTitle {
            // 特殊鍵盤は漢字面の分類（詩風0.3b、2026-12-25 本人決定）
            let order = specialKeyOrders.indices.contains(idx) ? specialKeyOrders[idx] : services.keyOrder30
            return FaceRequest(title: title, cells: faces, keyOrder: order,
                               faceIndex: idx, totalFaces: faces.count,
                               cellStyles: nil, showsCloseButton: true,
                               specialKind: specialKind, category: .kanji)
        }
        // 変換面（と上の Abbrev 面）は分類なし（.other）：変換の操作
        // そのものに要る面なので、表示の切り替えの対象にしない
        // （詩風0.3b）
        return FaceRequest(title: faceDisplayText, cells: faces,
                           keyOrder: services.keyOrder,
                           faceIndex: idx, totalFaces: faces.count,
                           cellStyles: nil, showsCloseButton: false,
                           specialKind: nil)
    }

    var panelRequest: FaceRequest? {
        nil   // 儘風モデルに常時表示パネルは無い
    }

    var isIdle: Bool {
        // コードモードは「表が選択されている間は常時オン」が仕様
        // （選択＝モード、2026-12-25）のため、モード自体では idle を
        // 妨げない。打鍵列を抱えている間だけ非 idle とする
        faceIndex == nil && narrowBuilder == nil
            && engine.pending.isEmpty && !engine.triangleActive && !engine.abbrevActive
            && !engine.isRegistering && engine.abbrevPreview == nil && engine.codeStrokes.isEmpty
    }

    // MARK: - DeterminationModel：入口

    func keyDown(_ key: ModelKey) -> (consumed: Bool, instructions: [ModelInstruction]) {
        pendingInstructions = []
        suppressMarked = false
        let consumed = dispatch(key)
        if !consumed && engine.codeMode {
            // コードモードからアプリへ素通しするキー（打鍵列が空の
            // BS・Enter など）は、バナーの組成を解いてから渡す
            suppressMarked = true
        }
        return (consumed, pendingInstructions)
    }

    func flushAsKana() -> String? {
        // 本体の逃げ道（Option+記号）用。面が出ている間は、まず面を
        // 閉じてから、儘風コントローラの flushAndPass と同じ取り出し
        // 方をする（▽の読みは中核側に残っている）
        if faceIndex != nil {
            closeFace()
        }
        // 登録中は文書へ出さず登録バッファへ回す（deactivate と同じ）
        if engine.isRegistering {
            // 登録中は文書へ出さず登録バッファへ回す（deactivate と同じ）
            if engine.triangleActive {
                engine.appendToRegistration(engine.commitTriangleAsKana())
            } else if !engine.pending.isEmpty {
                engine.appendToRegistration(engine.flush())
            }
            return nil
        }
        if engine.triangleActive {
            let text = engine.commitTriangleAsKana()
            return text.isEmpty ? nil : text
        }
        let text = engine.flush()
        return text.isEmpty ? nil : text
    }

    func panelCloseRequested() -> [ModelInstruction] {
        pendingInstructions = []
        // 鍵盤の「閉じる」ボタン（特殊鍵盤の時だけ本体が呼ぶ）
        if specialTitle != nil {
            closeFace()
        }
        return pendingInstructions
    }

    func activate() {
        // 儘風コントローラの activateServer のモデル側の写し
        engine.qToggle = settings.bool(forKey: "mamakaze.qToggle")
        syncSettings()
        engine.reloadRuleFileIfNeeded()
    }

    /// 設定（UserDefaults）の変更を、入力先が有効になるたびに
    /// モデルへ合わせる（設定画面・入力メニューからの変更の反映経路。
    /// プロセスの再起動は要らない）。引数で明示された設定は触らない
    private func syncSettings() {
        let d = settings
        if !explicitAzik {
            applyAzikSetting()
        }
        // コード表の適用は applyCodeTableSetting に一本化する
        // （入力メニューからの即時反映と同じ経路。詩風0.3c）
        applyCodeTableSetting()
        if !explicitPaths {
            let rulePath = Self.resolveRuleFilePath(nil, in: settings)
            let dictPath = Self.resolveUserDictionaryPath(nil, in: settings)
            if rulePath != ruleFilePathUsed || dictPath != userDictionaryPathUsed {
                // パスが変わったら、エンジンとユーザー辞書を作り直す
                ruleFilePathUsed = rulePath
                userDictionaryPathUsed = dictPath
                engine = MamakazeEngine(ruleFilePath: rulePath,
                                        azikEnabled: engine.azikEnabled,
                                        codeTable: engine.codeTable)
                engine.qToggle = d.bool(forKey: "mamakaze.qToggle")
                userDictionary = MamakazeUserDictionary(filePath: dictPath)
            }
        }
    }

    func deactivate() -> [ModelInstruction] {
        pendingInstructions = []
        // 儘風コントローラの deactivateServer のモデル側の写し：
        // ▽の途中でも面だけは閉じ（読みは中核に残り、戻れば続きから）、
        // 未確定があれば flush する（登録中なら登録バッファへ）。
        // 登録スタックと▽の読みは保持する（2026-12-21 本人決定：
        // 現行の儘風どおり等価優先）
        closeFace()
        if !engine.pending.isEmpty {
            let flushed = engine.flush()
            if !flushed.isEmpty {
                if engine.isRegistering {
                    engine.appendToRegistration(flushed)
                } else {
                    emit(.insertText(flushed))
                }
            }
        }
        return pendingInstructions
    }

    // MARK: - キーの振り分け（儘風コントローラの handle() の写し）

    /// Ctrl+J の判定（論理位置 .keyJ＋Control のみ。儘風は修飾が
    /// Control だけの時だけ受ける）
    private func isCtrlJ(_ key: ModelKey) -> Bool {
        key.control && !key.shift && key.position == .keyJ
    }

    /// 確定操作の受け口（Ctrl+J と、その鏡の Ctrl+U）。
    /// Ctrl+U はオプション ctrlUiopMirror（既定オフ）が有効な時だけ
    /// Ctrl+J と同じ働きをする（スタック40）。儘風には Ctrl+K／L／; の
    /// 確定操作が無いため、鏡になるのは U だけで、I／O／P は従来どおり
    /// Control 付きキーとして素通し側へ落ちる（K／L／; と同じ扱い）
    private func isCtrlJFamily(_ key: ModelKey) -> Bool {
        if isCtrlJ(key) { return true }
        return key.control && !key.shift && key.position == .keyU
            && settings.bool(forKey: SettingsModel.keyCtrlUiopMirror)
    }

    private func dispatch(_ key: ModelKey) -> Bool {
        // 面表示中は面のキー処理を優先する（儘風コントローラの
        // handle() 冒頭の写し）
        if faceIndex != nil {
            if isCtrlJFamily(key) {
                closeFace()
                return applyEngine(.ctrlJ)
            }
            // Shift+Space は1面戻る（面送りの逆向き。絞り込み入力中は除く）
            if key.position == .space && key.shift && !key.control
                && narrowBuilder == nil && !faces.isEmpty {
                faceIndex = (faceIndex! + faces.count - 1) % faces.count
                return true
            }
            return handleWhileFace(key)
        }
        // Ctrl+J（ひらがなモードへ戻る基本キー。鏡が有効な時は Ctrl+U も）
        if isCtrlJFamily(key) {
            return applyEngine(.ctrlJ)
        }
        // 特殊キーは論理位置で判定する（儘風コントローラと同じ順序：
        // 修飾の検査より先に受ける）
        switch key.position {
        case .backspace: // Delete（BS）
            return applyEngine(.backspace)
        case .escape: // Escape
            return applyEngine(.escape)
        case .enter, .numpadEnter: // Return／テンキー Enter
            return applyEngine(.enter)
        case .space: // Space（かなモード＝半角空白／Shift+Space＝全角空白／▽中＝面）
            if key.shift && !key.control {
                return applyEngine(.shiftSpace)
            }
            if !key.shift && !key.control {
                return applyEngine(.space)
            }
            return flushAndPass()
        default:
            break
        }
        // Control 付きのキー（Ctrl+J と、鏡が有効な時の Ctrl+U を除く）は
        // アプリへ。Command／Option 付きは本体が先に処理するので
        // ここへは来ない
        if key.control {
            return flushAndPass()
        }
        // 文字キー。大文字の判定（▽入場・L の全角英字）が要るので、
        // 小文字化済みの char でなく rawChars を渡す
        // （STAGE-C-ANALYSIS 第2.1節）
        guard key.rawChars.count == 1, let ch = key.rawChars.first else {
            // 文字を持たないキー（無変換・変換・F18 等）：▽の中では飲み込む
            if engine.triangleActive { return true }
            return flushAndPass()
        }
        return applyEngine(.char(ch))
    }

    /// 未確定を確定してからアプリへ返す（儘風コントローラの
    /// flushAndPass の写し）
    private func flushAndPass() -> Bool {
        if engine.triangleActive {
            emitText(engine.commitTriangleAsKana())
            return false
        }
        if !engine.pending.isEmpty {
            emitText(engine.flush())
        }
        return false
    }

    /// 中核へキーを渡し、結果を本体への指示へ写す
    private func applyEngine(_ key: MamakazeKey) -> Bool {
        let result = engine.handle(key)
        if !result.committed.isEmpty {
            emitText(result.committed)
        }
        switch result.action {
        case .none:
            break
        case .openFaces(let reading):
            tryOpenFaces(reading: reading)
        case .openSpecial(let kind):
            openSpecial(kind: kind)   // C5
        case .openAbbrevFaces(let abbrev):
            tryOpenAbbrevFaces(abbrev: abbrev)   // C4
        case .registered(let abbrev, let word):
            // 登録の保存はモデル内部で完結させる（第1.3節）
            userDictionary.register(key: abbrev, word: word)
        case .openCodeAnnex:
            openCodeAnnex()   // スタック21：コード表の別表
        case .beep:
            emit(.beep)
        }
        return result.handled
    }

    // MARK: - 面セッション（儘風コントローラの写し、C3）

    /// 漢字面を開く。候補が無い読みでは開かず、ビープを鳴らす
    /// （単体儘風の tryOpenFaces の作法。第C段の差異2の解消として
    /// ModelInstruction に .beep の口を足した）
    private func tryOpenFaces(reading: String) {
        guard let services = services,
              let entries = services.entries(for: reading), !entries.isEmpty else {
            emit(.beep)
            return
        }
        currentEntries = entries
        appliedTerms = []
        narrowBuilder = nil
        faces = services.buildFaces(entries: entries)
        faceIndex = 0
        faceReading = reading
    }

    private func closeFace() {
        faceIndex = nil
        faces = []
        faceReading = ""
        abbrevTitle = nil
        abbrevDeleteMode = false
        specialTitle = nil
        specialKind = ""
        specialKeyOrders = []
        codeAnnexTitle = nil
        codeAnnexKeyOrder = []
        currentEntries = []
        appliedTerms = []
        narrowBuilder = nil
    }

    // MARK: - コード表のガイド面と別表（スタック21）

    /// コードモードのガイド面（表示専用）。打鍵列が1打鍵以上ある間は
    /// その位置のガイド面を出す。コード表由来の▽で読みを構築している
    /// 間も、構築中の打鍵列に対して同じガイドを出す（詩風0.3b）。
    /// 打鍵列が空のアイドル時は、TUT のコードモード本体だけ
    /// 第1ストロークの面（ひらがなの割当を持つ行だけに絞った面）を
    /// 出す（詩風0.3d、本人要望）。T-Code は従来どおりアイドルでは
    /// 出さない。面セッションではないので、キーは通常の打鍵として
    /// エンジンへ流れ続ける
    private func codeGuideFaceRequest() -> FaceRequest? {
        let strokes: String
        if engine.codeMode {
            strokes = engine.codeStrokes
        } else if engine.isCodeTriangle {
            strokes = engine.codeTriangleStrokes
        } else {
            return nil
        }
        guard let table = engine.codeTable else { return nil }
        if strokes.isEmpty {
            // アイドル時：第1ストロークの面は TUT のコードモード
            // 本体だけ（▽の構築中で打鍵列が空の間は従来どおり出さない）
            guard engine.codeMode, table.name == "tut",
                  let face = table.firstStrokeFace() else { return nil }
            return FaceRequest(title: face.title, cells: [face.cells],
                               keyOrder: face.keyOrder,
                               faceIndex: 0, totalFaces: 1,
                               cellStyles: face.styles, showsCloseButton: false,
                               specialKind: nil, rowCounts: face.rowCounts,
                               category: .guide)
        }
        guard let guide = table.guideFace(forStrokes: strokes) else {
            return nil
        }
        return FaceRequest(title: guide.title, cells: [guide.cells],
                           keyOrder: guide.keyOrder,
                           faceIndex: 0, totalFaces: 1,
                           cellStyles: nil, showsCloseButton: false,
                           specialKind: nil, category: .guide)
    }

    /// コード表の別表（記号表）の面を開く
    private func openCodeAnnex() {
        guard let table = engine.codeTable,
              let annex = table.annexFace() else { return }
        codeAnnexTitle = annex.title
        codeAnnexKeyOrder = annex.keyOrder
        faces = [annex.cells]
        faceReading = ""
        faceIndex = 0
    }

    /// 別表の面のキー処理：位置キー＝その記号を確定して面を閉じる
    /// （コードモードは継続）、Esc／BS＝面だけ閉じる
    private func handleCodeAnnexKey(_ key: ModelKey) -> Bool {
        guard let idx = faceIndex else { return false }
        switch key.position {
        case .escape, .backspace: // Esc・BS：面だけ閉じる
            closeFace()
            return true
        default:
            break
        }
        guard key.rawChars.count == 1,
              let pos = codeAnnexKeyOrder.firstIndex(of: Character(key.char)),
              faces[idx].indices.contains(pos) else {
            return true // 別表表示中は飲み込む
        }
        let symbol = faces[idx][pos]
        if !symbol.isEmpty {
            closeFace()
            emitText(symbol)
        }
        return true
    }

    /// 面の見出し（読み＋適用済み・入力中の絞り込み。部品指定は
    /// 「/当たった部品」の形で出す）
    private var faceDisplayText: String {
        var text = faceReading
        for term in appliedTerms {
            switch term {
            case .reading(let kana): text += ":" + kana
            case .component(let filter): text += "/" + filter.label
            }
        }
        if let builder = narrowBuilder {
            text += (narrowKind == .component ? "/" : ":") + builder.displayText
        }
        return text
    }

    /// 面表示中のキー処理（漢字面）
    private func handleWhileFace(_ key: ModelKey) -> Bool {
        guard let idx = faceIndex else { return false }
        if codeAnnexTitle != nil {
            return handleCodeAnnexKey(key)   // スタック21：別表
        }
        if abbrevTitle != nil {
            return handleAbbrevFaceKey(key)   // C4
        }
        if specialTitle != nil {
            return handleSpecialKey(key)   // C5
        }
        if narrowBuilder != nil {
            return handleNarrowInput(key)
        }
        guard let services = services else { return true }
        switch key.position {
        case .space: // Space：面を送る（Shift+Space の逆送りは dispatch 側）
            if !key.shift {
                faceIndex = (idx + 1) % faces.count
            }
            return true
        case .backspace: // BS：2面目以降は1面戻る。1面目では面を閉じて読みの末尾を消す
            if idx > 0 {
                faceIndex = idx - 1
            } else {
                closeFace()
                engine.triangleBackspace()
            }
            return true
        case .escape: // Esc：面を閉じて▽の読みに戻る
            closeFace()
            return true
        case .enter, .numpadEnter: // Enter：読みをかなのまま確定して▽を抜ける
            let text = engine.commitTriangleAsKana()
            closeFace()
            emitText(text)
            return true
        default:
            break
        }
        guard key.rawChars.count == 1, let ch = key.rawChars.first else {
            return true // 面表示中は飲み込む
        }
        let c = key.char   // 小文字化済み（選択キーは小文字側で照合する）
        // 「:」＝読みの絞り込み開始（面表示中は「っ」にしない）
        if c == ":" {
            narrowKind = .reading
            narrowBuilder = engine.makeSessionReadingBuilder()
            return true
        }
        // 「?」（Shift+/）＝部品・部首の絞り込み開始
        if c == "?" {
            narrowKind = .component
            narrowBuilder = engine.makeSessionReadingBuilder()
            return true
        }
        // 「/」＝部品・部首の絞り込み開始。ただし「/」のマスに漢字が
        // ある面では選択を優先する（辞書には「/」キーの漢字があるため）
        if c == "/" {
            let slashOccupied = services.keyOrder.firstIndex(of: "/").map {
                faces[idx].indices.contains($0) && !faces[idx][$0].isEmpty
            } ?? false
            if !slashOccupied {
                narrowKind = .component
                narrowBuilder = engine.makeSessionReadingBuilder()
                return true
            }
            // マスに漢字がある時は、下の選択処理へ落とす
        }
        // 「x」は戻るキー。ただし x のマスに文字がある時はその文字を優先する
        if c == "x", let pos = services.keyOrder.firstIndex(of: "x"),
           faces[idx].indices.contains(pos), faces[idx][pos].isEmpty {
            if idx > 0 {
                faceIndex = idx - 1
            } else {
                closeFace()
                engine.triangleBackspace()
            }
            return true
        }
        if let pos = services.keyOrder.firstIndex(of: Character(c)), faces[idx].indices.contains(pos) {
            let kanji = faces[idx][pos]
            if !kanji.isEmpty {
                let text = engine.commitFromFace(kanji)
                closeFace()
                emitText(text)
                return true
            }
        }
        _ = ch
        return true // 面に無いキーは飲み込む（文字として混入させない）
    }

    /// 入力中の絞り込み指定を適用する。適用できたら true。
    /// 絞った結果が空になる指定は適用しない（入力中のまま打ち直せる）
    private func applyNarrowTerm() -> Bool {
        guard let builder = narrowBuilder, let services = services else { return false }
        let kana = builder.kana
        if kana.isEmpty { return false }
        let filtered: [(Int, String, String)]
        switch narrowKind {
        case .reading:
            filtered = currentEntries.filter { services.readings(for: $0.2)?.contains(kana) == true }
            if filtered.isEmpty { return false }
            appliedTerms.append(.reading(kana))
        case .component:
            guard let filter = services.resolveComponent(kana) else { return false }
            filtered = currentEntries.filter { services.matches($0.2, filter: filter) }
            if filtered.isEmpty { return false }
            appliedTerms.append(.component(filter))
        }
        currentEntries = filtered
        faces = services.buildFaces(entries: filtered)
        faceIndex = 0
        return true
    }

    /// 絞り込みの入力中（面表示中に「:」か「/」を押した後）のキー処理。
    /// 英字＝指定の言葉の入力（読みの構築は部品が担う。モデルは方式を
    /// 知らない）、Space／Enter＝適用、「:」「/」「?」＝適用して次の
    /// 指定へ、BS＝1単位消し（消すものが無ければ入力をやめる）、
    /// ESC＝入力をやめる
    private func handleNarrowInput(_ key: ModelKey) -> Bool {
        guard var builder = narrowBuilder else { return false }
        switch key.position {
        case .space, .enter, .numpadEnter: // Space・Enter：適用する
            if builder.kana.isEmpty {
                // 言葉が無いまま確定したら、絞り込みの入力自体をやめる
                narrowBuilder = nil
            } else if applyNarrowTerm() {
                narrowBuilder = nil
            }
            return true
        case .backspace: // BS：1単位消し（消すものが無ければ入力をやめる）
            if builder.backspace() {
                narrowBuilder = builder
            } else {
                narrowBuilder = nil
            }
            return true
        case .escape: // Esc：入力をやめる
            narrowBuilder = nil
            return true
        default:
            break
        }
        if key.rawChars.count == 1 {
            let c = key.char
            if c == ":" || c == "/" || c == "?" {
                // 指定の連鎖：入力中の指定を適用してから、次の指定を受ける
                let next: NarrowKind = c == ":" ? .reading : .component
                if builder.kana.isEmpty {
                    narrowKind = next  // 入力が空の時は種類の切り替えだけ
                } else if applyNarrowTerm() {
                    narrowBuilder = engine.makeSessionReadingBuilder()
                    narrowKind = next
                }
            } else if key.rawChars.first!.isLetter {
                builder.feed(raw: key.rawChars.first!, normalized: Character(c))
                narrowBuilder = builder
            }
        }
        return true  // 入力中は飲み込む（面の選択等に漏らさない）
    }

    // MARK: - Abbrev と登録（C4）

    /// Abbrev の候補面を開く。候補が無い略語は、そのまま単語登録へ
    /// 入る（SKK と同じ）。候補が1個だけの時は面を開かず、
    /// 単独候補プレビューにする
    private func tryOpenAbbrevFaces(abbrev: String) {
        let cands = userDictionary.candidates(for: abbrev)
        if cands.isEmpty {
            engine.beginRegistration(abbrev: abbrev)
            return
        }
        if cands.count == 1 {
            engine.beginAbbrevPreview(abbrev: abbrev, word: cands[0])
            return
        }
        abbrevTitle = "/" + abbrev
        faceReading = abbrev
        faces = buildAbbrevFaces(cands: cands)
        faceIndex = 0
    }

    /// Abbrev の候補リストを面の並びに組む（候補は運指の楽なキーから
    /// 順に割り当てる）
    private func buildAbbrevFaces(cands: [String]) -> [[String]] {
        guard let services = services else { return [] }
        let order = services.keyOrder
        var built: [[String]] = []
        var i = 0
        while i < cands.count {
            var face = [String](repeating: "", count: order.count)
            for (n, cand) in cands[i..<min(i + order.count, cands.count)].enumerated() {
                if let pos = order.firstIndex(of: Self.abbrevKeyOrder[n]) {
                    face[pos] = cand
                }
            }
            built.append(face)
            i += order.count
        }
        return built
    }

    /// Abbrev 面のキー優先順（運指の楽な順。本人承認 2026-12-07）：
    /// ホーム段 → 人差し指・中指の上下 → 残り
    private static let abbrevKeyOrder: [Character] = Array("fjdkslgha;rueivmcntywob,.qpxz/")

    /// Abbrev 面表示中のキー処理。作法は漢字面に揃える：
    /// Space＝面送り（最終面では単語登録へ入る）、BS＝戻る
    /// （1面目では閉じて略語の末尾を消す）、Esc＝面を閉じて略語の
    /// 入力に戻る、Enter＝略語をそのまま確定、位置キー＝その単語を
    /// 確定して Abbrev を抜ける、「X」＝削除モードへ入る
    private func handleAbbrevFaceKey(_ key: ModelKey) -> Bool {
        guard let idx = faceIndex else { return false }
        if abbrevDeleteMode {
            return handleAbbrevDeleteKey(key, idx: idx)
        }
        guard let services = services else { return true }
        switch key.position {
        case .space: // Space：面を送る。最終面でもう一度押すと単語登録へ入る
            if idx + 1 < faces.count {
                faceIndex = idx + 1
            } else {
                let abbrev = faceReading
                closeFace()
                engine.beginRegistration(abbrev: abbrev)
            }
            return true
        case .backspace: // BS
            if idx > 0 {
                faceIndex = idx - 1
            } else {
                closeFace()
                _ = applyEngine(.backspace)
            }
            return true
        case .escape: // Esc：面を閉じて Abbrev の入力に戻る
            closeFace()
            return true
        case .enter, .numpadEnter: // Enter：略語をそのまま確定する
            closeFace()
            return applyEngine(.enter)
        default:
            break
        }
        guard key.rawChars.count == 1, let ch = key.rawChars.first else {
            return true // 面表示中は飲み込む
        }
        // 「X」（Shift+x）＝削除モードへ入る（選ぶと即確定する作法の
        // ため、SKK の「X で消すか聞く」は二段構えにした）
        if ch == "X" {
            abbrevDeleteMode = true
            return true
        }
        let c = key.char
        // 「x」は戻るキー。ただし x のマスに単語がある時はそちらを優先する
        if c == "x", let pos = services.keyOrder.firstIndex(of: "x"),
           faces[idx].indices.contains(pos), faces[idx][pos].isEmpty {
            if idx > 0 {
                faceIndex = idx - 1
            } else {
                closeFace()
                _ = applyEngine(.backspace)
            }
            return true
        }
        if let pos = services.keyOrder.firstIndex(of: Character(c)), faces[idx].indices.contains(pos) {
            let word = faces[idx][pos]
            if !word.isEmpty {
                let text = engine.commitAbbrevFromFace(word)
                closeFace()
                emitText(text)
                return true
            }
        }
        return true // 面に無いキーは飲み込む
    }

    /// Abbrev 面の削除モード中のキー処理：位置キー＝その単語を
    /// ユーザー辞書から消す（1件消したら面を閉じて脱出する）、
    /// Space＝面を送る（循環）、BS＝1面戻る（1面目では削除モードを
    /// 抜ける）、Esc＝削除モードを抜ける
    private func handleAbbrevDeleteKey(_ key: ModelKey, idx: Int) -> Bool {
        switch key.position {
        case .space: // Space：面を送る（最終面では先頭へ戻る。登録へは入らない）
            faceIndex = (idx + 1) % faces.count
            return true
        case .backspace: // BS
            if idx > 0 {
                faceIndex = idx - 1
            } else {
                abbrevDeleteMode = false
            }
            return true
        case .escape: // Esc：削除モードを抜ける
            abbrevDeleteMode = false
            return true
        default:
            break
        }
        guard let services = services, key.rawChars.count == 1,
              let pos = services.keyOrder.firstIndex(of: Character(key.char)),
              faces[idx].indices.contains(pos) else {
            return true // 削除モード中は飲み込む
        }
        let word = faces[idx][pos]
        if !word.isEmpty {
            userDictionary.remove(key: faceReading, word: word)
            // 削除は1件で終わり：面を閉じて Abbrev の入力に戻る
            // （削除モードに留まると、モードに気づかず使おうとした
            // 単語を消してしまうため）
            closeFace()
        }
        return true
    }

    // MARK: - 特殊鍵盤（C5）

    /// 特殊鍵盤を開く。面の中身は本体の資産（services.specialFaces）
    /// から取る（配置表は詩風本体側のものを使う）
    private func openSpecial(kind: String) {
        guard let services = services,
              let spec = services.specialFaces(kind: kind) else { return }
        specialKind = kind
        faces = spec.faces
        specialKeyOrders = spec.keyOrders
        specialTitle = spec.title
        faceReading = ""
        faceIndex = 0
    }

    /// 特殊鍵盤の面が「選んでも開いたまま」かどうか。
    /// DK は 1〜3面目が連続入力、他は1文字で閉じる。
    /// 出しっ放しにしたい時はオプション specialKeepOpen=true
    private func specialStaysOpen(kind: String, face: Int) -> Bool {
        switch kind {
        case "dk": return face < 3
        default: return false
        }
    }

    /// 特殊鍵盤表示中のキー処理。Space は面送り、Esc で閉じる。
    /// DK 表示中は BS・Enter・Tab をアプリへ素通しする
    private func handleSpecialKey(_ key: ModelKey) -> Bool {
        guard let idx = faceIndex else { return false }
        switch key.position {
        case .space: // Space：面を送る
            faceIndex = (idx + 1) % faces.count
            return true
        case .escape: // Esc：閉じる
            closeFace()
            return true
        case .backspace, .enter, .numpadEnter, .tab: // BS・Enter・Tab
            if specialKind == "dk" { return false }
            if key.position == .tab { return true }  // DK 以外で Tab は無反応
            closeFace()
            return true
        default:
            break
        }
        guard let services = services, key.rawChars.count == 1,
              let ch = key.rawChars.first else {
            return true
        }
        let keyChar = String(ch)
        if specialKind == "dk", idx == 0 {
            // DK テンキー面の動作マス：E＝Enter、T＝BS、Y＝Tab
            // （文字でなくキーイベントを送る）
            switch keyChar {
            case "e": emit(.postKeyEvent(position: .enter)); return true
            case "t": emit(.postKeyEvent(position: .backspace)); return true
            case "y": emit(.postKeyEvent(position: .tab)); return true
            default: break
            }
        }
        if specialKind == "dk", ch.isNumber {
            // DK 表示中は数字キーでもその数字がそのまま入る
            emitText(keyChar)
            return true
        }
        let order = specialKeyOrders.indices.contains(idx) ? specialKeyOrders[idx] : services.keyOrder30
        let lookup = specialKind == "kd" ? Character(keyChar.lowercased()) : ch
        if let pos = order.firstIndex(of: lookup), faces[idx].indices.contains(pos) {
            var s = faces[idx][pos]
            if !s.isEmpty {
                if specialKind == "kd", ch.isUppercase { s = s.uppercased() }
                emitText(s)
                if !specialStaysOpen(kind: specialKind, face: idx),
                   !settings.bool(forKey: "specialKeepOpen") {
                    closeFace()
                }
                return true
            }
        }
        return true  // 特殊鍵盤表示中は飲み込む
    }
}
