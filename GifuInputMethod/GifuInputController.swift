import Cocoa
import InputMethodKit

// 詩風（擬風）本体のコントローラ（第B段、v0.34で再編）。
//
// 本体の仕事は、OS との境目（IMK の作法、Option の逃げ道、Command の
// 素通し）、辞書・属性表・特殊鍵盤の配置といった資産の保持と提供
// （ModelServices）、表示（未確定文字列と仮想鍵盤、アンカーと
// キャレット追随）、確定の実行（insertText とキーイベント送出）。
//
// 確定の進め方（読みの抱え方、キーの意味、面と絞り込み、モード）は
// 確定モデル（DeterminationModel）の領分で、本体は口越しにだけ触る。
// モデルは UserDefaults の determinationModel キーで切り替える
// （未設定・"junpu"＝純風モデル、"mamakaze"＝儘風モデル。第C段 C6）。
// コントローラ生成時に読むため、反映は入力ソースを選び直した時。
// 設計は ime/MODEL-INTERFACE-DESIGN.md、段取りは ime/ARCHITECTURE.md。

@objc(GifuInputController)
class GifuInputController: IMKInputController, ModelServices {

    // 確定モデル。本体はこの口越しにだけ確定を進める
    private lazy var model: DeterminationModel = {
        let m = Self.makeModel()
        m.services = self
        return m
    }()

    /// UserDefaults の determinationModel からモデルを作る
    private static func makeModel() -> DeterminationModel {
        if UserDefaults.standard.string(forKey: "determinationModel") == "mamakaze" {
            return MamakazeModel()
        }
        return JunpuModel()
    }

    /// 確定モデルのライブ切り替え（設定画面スタック20用）。
    /// defaults の値と現在のモデルの種別が食い違い、現在のモデルが
    /// 素の状態（未確定・面なし）の時だけ差し替える。未確定や面が
    /// ある間は差し替えず、次の activate の機会に持ち越す
    /// （SETTINGS-WINDOW-DESIGN.md 5節の作法）
    func syncDeterminationModel() {
        let wantMamakaze = UserDefaults.standard.string(forKey: "determinationModel") == "mamakaze"
        guard wantMamakaze != (model is MamakazeModel) else { return }
        guard model.isIdle else { return }
        if let client = self.client() {
            execute(model.deactivate(), client: client)
        }
        let m = Self.makeModel()
        m.services = self
        model = m
        model.activate()
    }

    /// 「情報」タブに出す辞書の要約（いまのキー配置の辞書）
    static func dictionarySummary() -> String {
        "\(dictionaryName)：\(readingsByKanji.count)字・\(dictionary.count)読み"
    }

    // MARK: - 本体の状態（表示とキャレット追随）

    private var lastGoodCaretRect: NSRect? = nil              // 最後に正常に取れたキャレット矩形（v0.23）
    // 切り替え直後に取れたキャレット矩形＝「種」と、その時刻とアプリ（v0.32）
    private var seedCaretRect: NSRect? = nil
    private var seedCaretDate: Date? = nil
    private var seedCaretBundle: String? = nil
    // アプリ別の連続失敗数（v0.32）。プロセス全体で共有する static に持つ
    private static var caretFailStreak: [String: Int] = [:]
    // 再試行を最初からしないアプリ（v0.32）
    private static let caretRetrySkipBundles: Set<String> = ["com.adobe.InDesign"]
    private var panelAnchorRect: NSRect? = nil                // 表示中の鍵盤のアンカー位置（v0.24。表示中は凍結）
    private var panelAnchorIsReal = false                     // アンカーが実測の矩形か（偽なら再試行の対象、v0.25）
    private var panelSession = 0                              // 鍵盤セッションの世代（遅延した位置の取り直しの番兵、v0.24）
    private var panelWasShown = false                         // 前回の表示で鍵盤を出していたか
    private weak var lastClient: IMKTextInput? = nil          // 閉じるボタンのコールバック用（v0.24）
    // 仮想鍵盤ウィンドウ（プロセス内で共有）
    private let faceWindow = FaceWindow.shared

    // MARK: - 資産（キー配置と辞書）

    // キー配置（30キー／40キー、v0.34／詩風0.2。plan-40key.md）。
    // オプション keyLayout（"30"／"40"、未設定時は "30"）で切り替え、
    // 40キー版は数字段を足した別配置で、辞書も dictionary-40.tsv に替わる。
    // 切り替え自体は syncKeyLayout() が素の状態の打鍵で行う
    private static var keyLayout: String =
        UserDefaults.standard.string(forKey: "keyLayout") == "40" ? "40" : "30"
    // 30キー版のキー順（数字段なし）。面のセル位置はこの順序で決まる
    private static let keyOrder30: [Character] = Array("qwertyuiopasdfghjkl;zxcvbnm,./")
    // 40キー版のキー順（数字段を先頭に足す）
    private static let keyOrder40: [Character] = Array("1234567890qwertyuiopasdfghjkl;zxcvbnm,./")
    /// 現在のキー配置に対応する辞書名（"dictionary"／"dictionary-40"）
    private static var dictionaryName: String { keyLayout == "40" ? "dictionary-40" : "dictionary" }

    // 辞書：読み → [(面0始まり, キー, 漢字)]。プロセス起動時に読み込み、
    // キー配置の切り替え時に読み直す（reloadDictionary）
    private static var dictionary: [String: [(Int, String, String)]] =
        GifuDictionary.load(dictionaryName: GifuInputController.dictionaryName)
    // 字 → その字の読み全部（絞り込みの照合用）。辞書を反転して作る
    private static var readingsByKanji: [String: Set<String>] = makeReadingsByKanji()

    private static func makeReadingsByKanji() -> [String: Set<String>] {
        var map: [String: Set<String>] = [:]
        for (reading, entries) in dictionary {
            for entry in entries {
                map[entry.2, default: []].insert(reading)
            }
        }
        return map
    }
    // 旧字体・異体字の集合（鍵盤の色分け用）。プロセス内で一度だけ読み込む
    private static let variants: Set<UInt32> = GifuDictionary.loadVariants()
    // 部首・部品の属性表と部首名の表（部品絞り込み用、v0.31）。プロセス内で一度だけ読み込む
    private static let attributes = GifuDictionary.loadAttributes()
    private static let radicalNames: [String: Set<Int>] = GifuDictionary.loadRadicalNames()
    private static let radicalReps: [Int: String] = GifuDictionary.radicalRepresentatives
    // 全読みの候補を寄せ集めたもの（読み無しで「/」から始める合成の入口用、v0.31）
    private static var allEntries: [(Int, String, String)] = makeAllEntries()

    private static func makeAllEntries() -> [(Int, String, String)] {
        var seen = Set<String>()
        var result: [(Int, String, String)] = []
        for entries in dictionary.values {
            for e in entries {
                if seen.insert("\(e.0)/\(e.1)/\(e.2)").inserted { result.append(e) }
            }
        }
        return result
    }

    /// 辞書とその派生データを、現在の keyLayout の辞書ファイルで読み直す
    private static func reloadDictionary() {
        dictionary = GifuDictionary.load(dictionaryName: dictionaryName)
        readingsByKanji = makeReadingsByKanji()
        allEntries = makeAllEntries()
    }

    /// 「/」の言葉を部品フィルタへ解釈する（解釈できなければ nil）
    private static func resolveComponent(_ kana: String) -> ComponentFilter? {
        GifuDictionary.resolveComponentTerm(kana, readingsByKanji: readingsByKanji,
                                            radicals: attributes.radicals,
                                            components: attributes.components,
                                            radicalNames: radicalNames,
                                            radicalReps: radicalReps)
    }

    /// 現在のキー配置のキー順（辞書の面用。ModelServices の提供も兼ねる）。
    /// 特殊鍵盤と調パネルは配置が固定なので、そちらは Self.keyOrder30 を使う
    var keyOrder: [Character] {
        Self.keyLayout == "40" ? Self.keyOrder40 : Self.keyOrder30
    }

    /// オプション keyLayout の選択にキー配置（30キー／40キー）を合わせる。
    /// 未確定や面がある間は差し替えず、素の状態の打鍵で切り替わる
    /// （モデルの isIdle で判定する）。辞書とその派生データも読み直す
    private func syncKeyLayout() {
        let want = UserDefaults.standard.string(forKey: "keyLayout") == "40" ? "40" : "30"
        guard want != Self.keyLayout else { return }
        guard model.isIdle else { return }
        Self.keyLayout = want
        Self.reloadDictionary()
    }

    // MARK: - 記号の表（本体の資産）

    // 記号の全角変換の正本はスタック25で位置ベースの表（SymbolKeys）へ
    // 移した。ここの symbolMap／bracketMap は、記号位置以外の文字が
    // 来た時のフォールバックとして残してある（fullwidthSymbolImpl）
    // > → …（三点リーダー）は本人の希望（v0.18）。< → ・（中黒）は v0.31 で
    // 「/」が部品指定の入口になったため、・ の出し先として Shift+, （= <）を
    // 復活させた（2026-12-02 本人決定）
    // オプション angleSymbolConvert=false で > の変換だけ無効化できる
    private let symbolMap: [String: String] = [
        ",": "、", ".": "。", "!": "！", "?": "？", ":": "：", ";": "；", "/": "・",
        "<": "・", ">": "…",
    ]

    /// 記号・括弧の全角変換（< と > はオプションで外せる）
    private func fullwidthSymbolImpl(_ key: String) -> String? {
        if key == "<" || key == ">" {
            let d = UserDefaults.standard
            let on = d.object(forKey: "angleSymbolConvert") == nil || d.bool(forKey: "angleSymbolConvert")
            return on ? symbolMap[key] : nil
        }
        return symbolMap[key] ?? bracketMap[key]
    }
    // 括弧の全角変換（記号と同じ扱い）
    private let bracketMap: [String: String] = [
        "[": "「", "]": "」", "{": "『", "}": "』", "(": "（", ")": "）",
    ]
    // Shift+Option+記号で入れる半角記号は、スタック25で位置ベースの
    // 表（SymbolKeys.optionInsert）へ移した（J1：位置で統一）

    // MARK: - 入口（IMK）

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let client = sender as? IMKTextInput, let event = event else { return false }
        guard event.type == .keyDown else { return false }
        let flags = event.modifierFlags
        syncKeyLayout()
        // Option+記号／括弧は半角のまま入れる（全角記号しか打てない問題への逃げ道）。
        // Shift も同時なら、キーの上段に印刷された記号を半角で入れる（v0.17c）。
        // スタック25で位置ベース（SymbolKeys.optionInsert、実効の種別で
        // 引く）に切り替えた（J1：位置で統一。ANSI での動作は従来どおり）。
        // それ以外の Option 付き操作はアプリ側に任せる
        if flags.contains(.option) && !flags.contains(.command) && !flags.contains(.control) {
            let insert = SymbolKeys.optionInsert(kind: KeyboardKind.effective(),
                                                  keyCode: event.keyCode,
                                                  shift: flags.contains(.shift))
            if let insert = insert {
                if let flushed = model.flushAsKana() {
                    client.insertText(flushed as NSString,
                                      replacementRange: NSRange(location: NSNotFound, length: 0))
                }
                client.insertText(insert as NSString,
                                  replacementRange: NSRange(location: NSNotFound, length: 0))
                renderPanelOnly(client: client)
                return true
            }
            return false
        }
        // Command 付きの操作（コピー等）はアプリ側に任せる
        if flags.contains(.command) { return false }
        // 特殊キーは文字ではなくキーコードで判定する（元の handle() の正規化）
        let chars = event.characters ?? ""
        let key: String
        switch event.keyCode {
        case 51: key = "\u{7F}"   // Delete（いわゆる BS）
        case 53: key = "\u{1B}"   // Escape
        case 36, 76: key = "\r"   // Return / テンキーの Enter
        default: key = chars.lowercased()
        }
        let modelKey = ModelKey(char: key,
                                shift: flags.contains(.shift),
                                control: flags.contains(.control),
                                keyCode: event.keyCode,
                                rawChars: chars,
                                rawIgnoringModifiers: (event.charactersIgnoringModifiers ?? "").lowercased())
        let result = model.keyDown(modelKey)
        execute(result.instructions, client: client)
        render(client: client)
        return result.consumed
    }

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        syncDeterminationModel()
        model.activate()
        syncKeyLayout()
        if let client = sender as? IMKTextInput {
            // 切り替え直後の種取り（v0.32）
            if let hit = probeCaretRect(client: client, phase: "activate") {
                seedCaretRect = hit.rect
                seedCaretDate = Date()
                seedCaretBundle = client.bundleIdentifier()
            }
            // 調の鍵盤パネルを常時表示にしている時は、入力先が有効になった
            // 時点で S0 の鍵盤を出しておく（v0.29、スタック1）
            renderPanelOnly(client: client)
        }
    }

    override func deactivateServer(_ sender: Any!) {
        // モデルの後片付けの指示（儘風モデルの flush 分など）を実行する
        // （第C段 C6。純風モデルは常に空を返す）
        let instructions = model.deactivate()
        if let client = sender as? IMKTextInput {
            execute(instructions, client: client)
        }
        panelAnchorRect = nil
        panelAnchorIsReal = false
        panelSession += 1
        panelWasShown = false
        seedCaretRect = nil
        seedCaretDate = nil
        seedCaretBundle = nil
        faceWindow.hide()
        super.deactivateServer(sender)
    }

    // MARK: - 入力メニュー（設定の切り替え。詩風 0.3 への積み）

    /// 入力メニュー（メニューバーの入力ソースのプルダウン）に出す
    /// 擬風の項目。IMK がメニューを描くたびに呼ぶので、その時点の
    /// UserDefaults を読んで現在値にチェックを付ける。
    /// いままでターミナルの defaults コマンドで切り替えていた設定
    /// （kanaEngine／keyLayout）をここで選べるようにする。
    /// パネルの表示は詩風0.3b で「ガイド面を表示」「漢字面を表示」の
    /// 2分類に再編した（旧 panelVisible の全体ゲートと「調パネルを
    /// 表示」は廃止）
    /// かな入力の節は詩風0.3c でモデルごとの実態表示にした：儘風
    /// モデルで使っている間も純風側の項目が出て、実際に打っている
    /// 方式と食い違って見えたため（mini 実機確認への対応）。
    /// 詩風0.3e（スタック22）で、かな入力の節の各項目の末尾に
    /// モデル名（「 - 純風」「 - 儘風」）を併記するようにした。
    /// 項目だけ見ても、どちらのモデル側のものか分かるようにするため。
    /// 対象はかな入力の節だけで、キー配置（両モデル共通の資産）や
    /// パネル表示・AZIK・my.rule の節には付けない
    override func menu() -> NSMenu! {
        // メニューを描く前に、このインスタンスの確定モデルを設定へ
        // 追随させる（詩風0.3a）。設定画面でのモデルの切り替えは設定を
        // 開いたインスタンスにしか syncDeterminationModel が呼ばれず、
        // 別インスタンスがメニューを出すと AZIK 節の有無などの表示が
        // 古いモデルのままになっていた（mini 実機確認の報告5への対処）
        syncDeterminationModel()
        let d = UserDefaults.standard
        let menu = NSMenu()
        // かな入力の節は、現在有効な確定モデル側の実態を出す
        // （詩風0.3c）。純風モデルなら純風側の方式（ローマ字／調／
        // 配列）、儘風モデルなら儘風側の入力状態（ローマ字／T-Code／
        // TUT）を出し、どちらもその場で切り替えられる。使っていない
        // 側の項目を出すと、実際に打っている方式と食い違って見える
        if model is MamakazeModel {
            // 儘風側の入力状態は、設定画面の配列リストと同じ保存キー
            // （mamakaze.codeTable）で表す：未設定＝ローマ字、
            // "tcode"＝T-Code、"tut"＝TUT。データが見つからない表は
            // 設定画面と同じく選べなくする（CodeTable.dataAvailable）。
            // 項目名の末尾にはモデル名を併記する（スタック22、詩風0.3e）
            let code = d.string(forKey: SettingsModel.keyCodeTable)
            menu.addItem(settingsMenuItem(title: "かな入力：ローマ字 - 儘風",
                                          action: #selector(GifuInputController.selectMamakazeRomaji(_:)),
                                          checked: (code ?? "").isEmpty))
            let tcodeItem = settingsMenuItem(title: "かな入力：T-Code - 儘風",
                                             action: #selector(GifuInputController.selectMamakazeCodeTableTCode(_:)),
                                             checked: code == "tcode")
            tcodeItem.isEnabled = CodeTable.dataAvailable(name: "tcode")
            menu.addItem(tcodeItem)
            let tutItem = settingsMenuItem(title: "かな入力：TUT-Code - 儘風",
                                           action: #selector(GifuInputController.selectMamakazeCodeTableTut(_:)),
                                           checked: code == "tut")
            tutItem.isEnabled = CodeTable.dataAvailable(name: "tut")
            menu.addItem(tutItem)
        } else {
            // かな入力の現在値は3値で扱う（詩風0.3a）。JSON 配列の使用中は
            // ローマ字に丸めず、選択中の配列名をチェック付きで出す
            // （mini 実機確認の報告4への対処。配列の切り替え自体は
            // 設定画面の配列リストで行う）
            let engineRaw = d.string(forKey: "kanaEngine")
            let engine = engineRaw == "shirabe" ? "shirabe" : (engineRaw == "json" ? "json" : "romaji")
            menu.addItem(settingsMenuItem(title: "かな入力：ローマ字 - 純風",
                                          action: #selector(GifuInputController.selectKanaEngineRomaji(_:)),
                                          checked: engine == "romaji"))
            menu.addItem(settingsMenuItem(title: "かな入力：調（しらべ） - 純風",
                                          action: #selector(GifuInputController.selectKanaEngineShirabe(_:)),
                                          checked: engine == "shirabe"))
            if engine == "json" {
                let layoutName = d.string(forKey: "kanaLayout") ?? "hana"
                let displayName = JsonLayoutEngine.load(named: layoutName)?.layoutName ?? layoutName
                menu.addItem(settingsMenuItem(title: "かな入力：配列（\(displayName)） - 純風",
                                              action: #selector(GifuInputController.selectKanaEngineJson(_:)),
                                              checked: true))
            }
        }
        menu.addItem(NSMenuItem.separator())
        // キー配置の節は両モデルで出す（詩風0.3c で実物確認のうえ
        // 判断）：辞書とキー順は本体がモデル共通の資産として持ち、
        // 儘風モデルの変換面も services.buildFaces／keyOrder 経由で
        // それを使うため、30／40 の切り替えは儘風側の変換面にも
        // 実際に効く（特殊鍵盤とコード表ガイド面のキー順はどちらの
        // モデルでも固定で、この切り替えの対象外）
        let layout = d.string(forKey: "keyLayout") == "40" ? "40" : "30"
        menu.addItem(settingsMenuItem(title: "キー配置：30キー",
                                      action: #selector(GifuInputController.selectKeyLayout30(_:)),
                                      checked: layout == "30"))
        menu.addItem(settingsMenuItem(title: "キー配置：40キー",
                                      action: #selector(GifuInputController.selectKeyLayout40(_:)),
                                      checked: layout == "40"))
        menu.addItem(NSMenuItem.separator())
        // パネルの表示の2分類（詩風0.3b）。ガイド面＝JSON 配列の面・
        // コード表ガイド面・調パネル、漢字面＝辞書の漢字面・特殊鍵盤。
        // オフの間も入力そのものは通常どおり動く（表示だけの話）。
        // 未設定時はどちらも表示する
        menu.addItem(settingsMenuItem(title: "ガイド面を表示",
                                      action: #selector(GifuInputController.toggleGuidePanelVisible(_:)),
                                      checked: SettingsModel.guidePanelVisible(in: d)))
        menu.addItem(settingsMenuItem(title: "漢字面を表示",
                                      action: #selector(GifuInputController.toggleKanjiPanelVisible(_:)),
                                      checked: SettingsModel.kanjiPanelVisible(in: d)))
        // 儘風モデルの時だけ、その固有設定（AZIK の切り替えと
        // my.rule の再読み込み）も出す（第C段 C6）
        if model is MamakazeModel {
            menu.addItem(NSMenuItem.separator())
            menu.addItem(settingsMenuItem(title: "AZIK ルールを使う",
                                          action: #selector(GifuInputController.toggleAzik(_:)),
                                          checked: d.bool(forKey: "mamakaze.azikEnabled")))
            let reloadItem = NSMenuItem(title: "my.rule を再読み込み",
                                        action: #selector(GifuInputController.reloadModelResources(_:)),
                                        keyEquivalent: "")
            reloadItem.target = self
            menu.addItem(reloadItem)
        }
        // 設定画面を開く項目（スタック20。文字列は「詩風 設定」。
        // 当初は「設定」だけという決定（2026-12-23）だったが、キーボード
        // 設定と紛らわしいため 2026-12-25 の mini 実機確認で本人が変更）。
        // 既存のその場の切り替え項目は住み分けの最終形が未決
        // （設計メモ未決事項2）なので残す
        menu.addItem(NSMenuItem.separator())
        let settingsItem = NSMenuItem(title: "詩風 設定",
                                      action: #selector(GifuInputController.openSettings(_:)),
                                      keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)
        return menu
    }

    /// 設定画面を開く（ウィンドウはプロセス共有の1つだけ。
    /// 変更の反映は既存の同期経路へ寄せる）
    @objc func openSettings(_ sender: Any) {
        SettingsWindowController.shared.show(
            onSettingsChanged: { [weak self] in
                guard let self else { return }
                self.syncDeterminationModel()
                self.model.activate()
                self.syncKeyLayout()
                if let client = self.client() {
                    self.renderPanelOnly(client: client)
                }
            },
            reloadRules: { [weak self] in
                self?.model.reloadModelResources()
            },
            dictionaryInfo: {
                GifuInputController.dictionarySummary()
            })
    }

    /// 設定メニューの項目を1つ作る（宛先は自分自身）。
    /// 選択値は項目ごとに別々のセレクタで表し、representedObject には
    /// 持たせない（理由は selectKanaEngineRomaji のコメント参照）
    private func settingsMenuItem(title: String, action: Selector, checked: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = checked ? .on : .off
        return item
    }

    // メニューアクションの形について（詩風0.3a で変更、2026-12-25）：
    // 入力メニューの項目が選ばれると、IMK はアクションを
    // doCommandBySelector:commandDictionary: 経由で配送し、その際の
    // sender は NSMenuItem ではなく情報辞書（NSDictionary）になる
    // （IMKInputController.h のヘッダコメントに明記。選択された項目は
    // 辞書の kIMKCommandMenuItemName に入る）。そのため、sender の
    // representedObject から選択値を読む旧実装では、かな入力とキー配置
    // の切り替えが無言で失敗していた（mini 実機確認の報告2・3。
    // sender を読まない項目＝設定画面とトグル類は無事だったことと一致）。
    // 対策として、選択肢ごとに別々のセレクタを用意し、sender の中身に
    // 一切依存しない形にした

    /// かな入力エンジンの切り替え。UserDefaults を書き換え、モデルの
    /// 既存の同期経路（activate → syncEngineKind）で合わせる。
    /// 未確定や面がある間は差し替わらず、次の素の打鍵で切り替わる
    /// （defaults コマンドで書き換えた時と同じ作法）
    @objc func selectKanaEngineRomaji(_ sender: Any) { setKanaEngine("romaji") }
    @objc func selectKanaEngineShirabe(_ sender: Any) { setKanaEngine("shirabe") }
    /// JSON 配列の表示項目。選択中の配列を伝える表示専用で、配列の
    /// 切り替え自体は設定画面の配列リストで行うため、ここでは何もしない
    @objc func selectKanaEngineJson(_ sender: Any) {}

    private func setKanaEngine(_ value: String) {
        UserDefaults.standard.set(value, forKey: "kanaEngine")
        model.activate()
    }

    /// 儘風モデルの入力状態の切り替え（詩風0.3c）。設定画面の配列
    /// リストと同じ保存キー（mamakaze.codeTable）へ書き込み、モデルの
    /// 既存の同期経路（MamakazeModel.applyCodeTableSetting。activate
    /// の syncSettings と同じ適用）でその場に反映する。ローマ字へ
    /// 戻す時はキーを消す（設定画面の select と同じ作法）
    @objc func selectMamakazeRomaji(_ sender: Any) { setMamakazeCodeTable(nil) }
    @objc func selectMamakazeCodeTableTCode(_ sender: Any) { setMamakazeCodeTable("tcode") }
    @objc func selectMamakazeCodeTableTut(_ sender: Any) { setMamakazeCodeTable("tut") }

    private func setMamakazeCodeTable(_ name: String?) {
        let d = UserDefaults.standard
        if let name {
            d.set(name, forKey: SettingsModel.keyCodeTable)
        } else {
            d.removeObject(forKey: SettingsModel.keyCodeTable)
        }
        (model as? MamakazeModel)?.applyCodeTableSetting()
    }

    /// キー配置の切り替え。UserDefaults を書き換え、本体の既存の
    /// 同期経路（syncKeyLayout）で合わせる。切り替え自体はモデルの
    /// isIdle の時だけ起きる（従来どおり）
    @objc func selectKeyLayout30(_ sender: Any) { setKeyLayout("30") }
    @objc func selectKeyLayout40(_ sender: Any) { setKeyLayout("40") }

    private func setKeyLayout(_ value: String) {
        UserDefaults.standard.set(value, forKey: "keyLayout")
        syncKeyLayout()
    }

    /// ガイド面の表示トグル（詩風0.3b）。UserDefaults の
    /// guidePanelVisible（未設定時は true）を書き換え、render で即座に
    /// 反映する：表示中なら閉じ、オンに戻せば要求中のガイド面や
    /// 調パネルがその場で出る。調の Q キーのトグルと同じキーを書く
    @objc func toggleGuidePanelVisible(_ sender: Any) {
        let d = UserDefaults.standard
        d.set(!SettingsModel.guidePanelVisible(in: d), forKey: SettingsModel.keyGuidePanelVisible)
        if let client = self.client() {
            render(client: client)
        }
    }

    /// 漢字面の表示トグル（詩風0.3b）。UserDefaults の
    /// kanjiPanelVisible（未設定時は true）を書き換え、render で即座に
    /// 反映する。オフの間も面セッションや確定・変換は通常どおり
    /// 動く（表示だけの話）
    @objc func toggleKanjiPanelVisible(_ sender: Any) {
        let d = UserDefaults.standard
        d.set(!SettingsModel.kanjiPanelVisible(in: d), forKey: SettingsModel.keyKanjiPanelVisible)
        if let client = self.client() {
            render(client: client)
        }
    }

    /// AZIK ルールの切り替え（儘風モデル）。UserDefaults を書き換え、
    /// モデルに読み直させて即座に反映する
    @objc func toggleAzik(_ sender: Any) {
        let d = UserDefaults.standard
        d.set(!d.bool(forKey: "mamakaze.azikEnabled"), forKey: "mamakaze.azikEnabled")
        (model as? MamakazeModel)?.applyAzikSetting()
    }

    /// モデル固有リソースの再読み込み（儘風モデルの my.rule。
    /// SKK の「設定ファイルの再読み込み」相当）
    @objc func reloadModelResources(_ sender: Any) {
        model.reloadModelResources()
    }

    // MARK: - 指示の実行

    /// モデルからの指示を並んだ順に実行する。素通し（consumed=false）は
    /// 呼び出し側が handle の戻り値で表す（指示の実行が先、素通しは後）
    private func execute(_ instructions: [ModelInstruction], client: IMKTextInput) {
        for instruction in instructions {
            switch instruction {
            case .insertText(let text):
                if !text.isEmpty {
                    client.insertText(text as NSString,
                                      replacementRange: NSRange(location: NSNotFound, length: 0))
                }
            case .postKeyEvent(let keyCode):
                postKeyEvent(keyCode)
            case .beep:
                NSSound.beep()
            }
        }
    }

    /// キーイベントを合成して前面のアプリへ送る（DK の動作マス用、v0.24）。
    /// キーコードは BS＝51、Enter＝36、Tab＝48
    private func postKeyEvent(_ keyCode: UInt16) {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            if let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: down) {
                event.post(tap: .cghidEventTap)
            }
        }
    }

    // MARK: - 表示（元の showFace／refreshComposing／updateShirabePanel）

    /// モデルの状態を画面へ反映する。面→調パネルの順に優先し、
    /// どちらも無ければ鍵盤を隠す。未確定文字列はモデルが決める。
    /// 表示は分類ごとの切り替え（ガイド面／漢字面）で振り分け、
    /// 対象の切り替えがオフの間はその分類のパネルを出さず、表示中
    /// なら隠す（判定は SettingsModel.panelGate が正本。入力その
    /// ものは止めない）
    private func render(client: IMKTextInput) {
        let d = UserDefaults.standard
        let gate = SettingsModel.panelGate(
            guideVisible: SettingsModel.guidePanelVisible(in: d),
            kanjiVisible: SettingsModel.kanjiPanelVisible(in: d),
            face: model.faceRequest?.category,
            panel: model.panelRequest?.category)
        if gate.showFace, let req = model.faceRequest {
            renderFace(client: client, req: req)
        } else if gate.showPanel, let panel = model.panelRequest {
            showPanel(client: client, req: panel)
        } else if panelWasShown {
            panelAnchorRect = nil
            panelAnchorIsReal = false
            panelSession += 1
            panelWasShown = false
            faceWindow.hide()
        }
        if let mt = model.markedText {
            client.setMarkedText(mt as NSString,
                                 selectionRange: NSRange(location: mt.count, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }

    /// 面（漢字面・特殊鍵盤）の表示。元の showFace の写し：
    /// 出し始めは暫定位置で即座に出し、正確な位置は次のランループで
    /// 取り直して寄せる。表示中は位置を聞き直さず凍結する
    private func renderFace(client: IMKTextInput, req: FaceRequest) {
        lastClient = client
        // 閉じるボタンは特殊鍵盤の時だけ出す（v0.24）
        faceWindow.showsCloseButton = req.showsCloseButton
        faceWindow.onCloseRequested = { [weak self] in
            guard let self = self, self.model.faceRequest?.specialKind != nil,
                  let c = self.lastClient else { return }
            let instructions = self.model.panelCloseRequested()
            self.execute(instructions, client: c)
            self.render(client: c)
        }
        // 特殊鍵盤のアンカー付け替え（v0.25。元の handleSpecialKey 冒頭の
        // 処理）：特殊鍵盤は未確定を持たないため、キー入力のついでに
        // キャレットを取り直し、実測の矩形がアンカーから大きくずれて
        // いたら付け替える
        if req.specialKind != nil, let anchor = panelAnchorRect {
            let q = queryCaretRect(client: client)
            if q.source == "attributes" || q.source == "firstRect" {
                if !panelAnchorIsReal
                    || abs(q.rect.origin.x - anchor.origin.x) > 100
                    || abs(q.rect.origin.y - anchor.origin.y) > 100 {
                    panelAnchorRect = q.rect
                    panelAnchorIsReal = true
                }
            }
        }
        if panelAnchorRect == nil || !faceWindow.isVisible {
            panelSession += 1
            let session = panelSession
            panelAnchorRect = fallbackCaretRect()
            panelAnchorIsReal = false
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.panelSession == session,
                      self.model.faceRequest != nil else { return }
                let q = self.queryCaretRect(client: client)
                self.panelAnchorRect = q.rect
                self.panelAnchorIsReal = q.source == "attributes" || q.source == "firstRect"
                self.render(client: client)
                if !self.panelAnchorIsReal {
                    // 取れなかった時は間隔を空けて取り直す（v0.25）
                    self.scheduleAnchorRetries(client: client, session: session, attempt: 1)
                }
            }
        }
        let displayCells = req.cells[req.faceIndex]
        // 公開版の DK にはテンキー面が無いため、表示ラベルの差し替えも無い
        // （開発版のテンキー面は本人の個人仕様）
        faceWindow.show(reading: req.title, faceIndex: req.faceIndex, totalFaces: req.totalFaces,
                        cells: displayCells, keyOrder: req.keyOrder, variants: Self.variants,
                        caretRect: panelAnchorRect ?? fallbackCaretRect(),
                        cellStyles: req.cellStyles,
                        cellSize: CGFloat(req.cellSize ?? 37),
                        cellWidth: CGFloat(req.cellWidth ?? 0),
                        rowCounts: req.rowCounts)
        panelWasShown = true
    }

    /// 調の鍵盤パネル（常時表示）の表示。元の updateShirabePanel の写し：
    /// アンカーの取り直しはせず、手元の位置で出す
    private func showPanel(client: IMKTextInput, req: FaceRequest) {
        faceWindow.showsCloseButton = false
        faceWindow.show(reading: req.title, faceIndex: 0, totalFaces: 1,
                        cells: req.cells[0], keyOrder: req.keyOrder, variants: Self.variants,
                        caretRect: panelAnchorRect ?? fallbackCaretRect(),
                        cellStyles: req.cellStyles,
                        rowCounts: req.rowCounts)
        panelWasShown = true
    }

    /// 面が出ていない場面での、常時表示パネルだけの表示更新
    /// （activateServer と本体の逃げ道から。元の updateShirabePanel の
    /// 呼び出し箇所の写しで、面が出ている間はそちらに譲る）。
    /// 常時表示パネルはガイド面の分類なので、「ガイド面を表示」が
    /// オフの間は出さない
    private func renderPanelOnly(client: IMKTextInput) {
        if model.faceRequest != nil { return }
        let d = UserDefaults.standard
        if let panel = model.panelRequest,
           SettingsModel.isVisible(panel.category,
                                   guideVisible: SettingsModel.guidePanelVisible(in: d),
                                   kanjiVisible: SettingsModel.kanjiPanelVisible(in: d)) {
            showPanel(client: client, req: panel)
        } else if panelWasShown {
            panelWasShown = false
            faceWindow.hide()
        }
    }

    // MARK: - ModelServices（モデルへの資産の提供）

    func entries(for reading: String) -> [(Int, String, String)]? {
        Self.dictionary[reading]
    }

    var allEntries: [(Int, String, String)] {
        Self.allEntries
    }

    func readings(for kanji: String) -> Set<String>? {
        Self.readingsByKanji[kanji]
    }

    func resolveComponent(_ kana: String) -> ComponentFilter? {
        Self.resolveComponent(kana)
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

    var keyOrder30: [Character] {
        Self.keyOrder30
    }

    func specialFaces(kind: String) -> (title: String, faces: [[String]], keyOrders: [[Character]])? {
        // 特殊鍵盤の配置は辞書とは無関係の固定表（本人の設計、SPEC 2.10）。
        // 特殊鍵盤のキー順は40キー版でも30キー版のものに固定する
        // （plan-40key.md 判断項目3）
        let faces: [[String]]
        let title: String
        var keyOrders: [[Character]] = []
        switch kind {
        case "fj":
            faces = [Self.cells(from: Self.bracketLayout, keyOrder: Self.keyOrder30),
                     Self.cells(from: Self.keisenLayout, keyOrder: Self.keyOrder30)]
            title = "FJ 括弧"
        case "jf":
            faces = Self.shapeLayouts.map { Self.cells(from: $0, keyOrder: Self.keyOrder30) }
            title = "JF 記号"
        case "kd":
            var cyrillic = Self.cells(from: Self.cyrillicLayout, keyOrder: Self.keyOrder30)
            cyrillic += ["1", "2", "3"].map { Self.cyrillicLayout[Character($0)] ?? "" }
            faces = [Self.cells(from: Self.greekLayout, keyOrder: Self.keyOrder30), cyrillic]
            keyOrders = [Self.keyOrder30, Self.keyOrder30 + ["1", "2", "3"]]
            title = "KD 文字"
        case "kf":
            faces = Self.kaomojiLayouts.map { Self.cells(from: $0, keyOrder: Self.keyOrder30) }
            title = "KF 顔文字"
        default:
            faces = Self.numberLayouts.map { Self.cells(from: $0, keyOrder: Self.keyOrder30) }
            title = "DK 数字"
        }
        if keyOrders.count != faces.count {
            keyOrders = faces.map { _ in Self.keyOrder30 }
        }
        return (title, faces, keyOrders)
    }

    /// 全角変換の実装（スタック25）。位置ベース（SymbolKeys）を先に
    /// 引き、記号位置では文字ベースへ落とさない（位置の表が権威）。
    /// 記号位置以外は従来の文字ベース（fullwidthSymbolImpl）へ落とす
    func fullwidthSymbol(keyCode: UInt16, shift: Bool, char: String) -> String? {
        let kind = KeyboardKind.effective()
        if let s = SymbolKeys.fullwidth(kind: kind, keyCode: keyCode, shift: shift) {
            // Shift+, （＝「<」）と Shift+. （＝「>」）だけは、
            // オプション angleSymbolConvert（未設定時は有効）で
            // 変換を止められる（従来の作法の移し替え）
            if (keyCode == 43 || keyCode == 47) && shift {
                let d = UserDefaults.standard
                let on = d.object(forKey: "angleSymbolConvert") == nil
                    || d.bool(forKey: "angleSymbolConvert")
                if !on { return nil }
            }
            return s
        }
        if SymbolKeys.isSymbolPosition(keyCode) { return nil }
        return fullwidthSymbolImpl(char)
    }

    func diagLog(_ text: String) {
        Self.keyDiagLog(text)
    }

    /// 診断記録（v0.22）。オプション keyDiagnosticLog=true の時だけ、
    /// ~/Library/Application Support/Gifu/keylog.txt に追記する
    private static func keyDiagLog(_ text: String) {
        guard UserDefaults.standard.bool(forKey: "keyDiagnosticLog") else { return }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Gifu")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("keylog.txt")
        let line = "\(Date()) \(text)\n"
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    /// キー文字→表示文字列の表を、keyOrder の位置順のセル配列に変換する
    private static func cells(from layout: [Character: String], keyOrder: [Character]) -> [String] {
        keyOrder.map { layout[$0] ?? "" }
    }

// MARK: - 特殊鍵盤の配置（本体の資産、本人の設計。SPEC 2.10）

// FJ：括弧。全段で開きと閉じを左右対称に（本人の指定：F=「 J=」 G=『 H=』 D=（ K=））
private static let bracketLayout: [Character: String] = [
"q": "«", "w": "", "p": "»",
"a": "〔", "s": "［", "d": "（", "f": "「", "g": "『", "h": "』", "j": "」", "k": "）", "l": "］", ";": "〕",
"z": "(", "x": "[", "c": "{", "v": "“", "b": "‘", "n": "’", "m": "”", ",": "}", ".": "]", "/": ")",
]

// FJ 2面：罫線（2026-11-29 本人の指定）
private static let keisenLayout: [Character: String] = [
"q": "┌", "w": "┬", "e": "┐", "r": "╔", "t": "╦", "y": "╦", "u": "╗", "i": "┏", "o": "┳", "p": "┓",
"a": "├", "s": "┤", "d": "┼", "f": "─", "g": "│", "h": "┃", "j": "━", "k": "╋", "l": "┣", ";": "┫",
"z": "└", "x": "┴", "c": "┘", "v": "╚", "b": "╩", "n": "╩", "m": "╝", ",": "┗", ".": "┻", "/": "┛",
]

// JF：記号（2026-11-28 本人の指定どおりの配置）。
// 1面＝単位・繰り返し記号・数学記号、2面＝図形と矢印、3面＝音楽・キー記号（v0.30）
private static let shapeLayouts: [[Character: String]] = [
[
"q": "§", "w": "¶", "e": "†", "r": "‡", "t": "♂", "y": "♀", "u": "￥", "i": "＄", "o": "℃", "p": "℉",
"a": "ヽ", "s": "ヾ", "d": "々", "f": "〃", "g": "仝", "h": "ゝ", "j": "ゞ", "k": "〆", "l": "〇", ";": "〒",
"z": "％", "x": "‰", "c": "＋", "v": "－", "b": "×", "n": "÷", "m": "＝", ",": "≠", ".": "≦", "/": "≧",
],
[
"q": "♠", "w": "◎", "e": "○", "r": "●", "t": "※", "y": "⇐", "u": "↕", "i": "↔", "o": "⇒", "p": "◆",
"a": "♣", "s": "★", "d": "☆", "f": "♡", "g": "♥", "h": "←", "j": "↓", "k": "↑", "l": "→", ";": "◇",
"z": "♦", "x": "▲", "c": "△", "v": "▽", "b": "▼", "n": "□", "m": "■", ",": "◯", ".": "・", "/": "…",
],
[
"q": "𝄞", "w": "𝄢", "e": "♩", "r": "♪", "t": "♫", "y": "♬", "u": "♭", "i": "♮", "o": "♯", "p": "𝄽",
"a": "⌃", "s": "⌥", "d": "⇧", "f": "⌘", "g": "⇪", "h": "␣", "j": "⇥", "k": "⇤", "l": "⎋", ";": "⏏",
"z": "⌫", "x": "⌦", "c": "⌧", "v": "⏎", "b": "↖", "n": "⇞", "m": "⇟", ",": "↘", ".": "⏻",
],
]

// DK：数字（5 面構成。開発版で v0.23 に先頭へ足したテンキー面は
// 本人の個人仕様のため、公開版には入れない＝スタック15）

private static let numberLayouts: [[Character: String]] = [
[
"q": "九", "w": "八", "e": "〇", "r": "六", "t": "七", "y": "三", "u": "二", "i": "一", "o": "四", "p": "五",
"a": "9", "s": "8", "d": "0", "f": "6", "g": "7", "h": "3", "j": "2", "k": "1", "l": "4", ";": "5",
"z": "垓", "x": "京", "c": "兆", "v": "億", "b": "万", "n": "円", "m": "十", ",": "百", ".": "千", "/": "．",
],
[
"q": "拾", "w": "佰", "e": "仟", "r": "萬", "t": "圓", "y": "金", "u": "銭", "i": "分", "o": "第", "p": "也",
"a": "玖", "s": "捌", "d": "零", "f": "陸", "g": "漆", "h": "参", "j": "弐", "k": "壱", "l": "肆", ";": "伍",
"z": "垓", "x": "京", "c": "兆", "v": "億", "m": "割", ",": "厘", ".": "毛", "/": "糸",
],
[
"q": "⑲", "w": "⑱", "e": "⑳", "r": "⑯", "t": "⑰", "y": "⑬", "u": "⑫", "i": "⑪", "o": "⑭", "p": "⑮",
"a": "⑨", "s": "⑧", "d": "⑩", "f": "⑥", "g": "⑦", "h": "③", "j": "②", "k": "①", "l": "④", ";": "⑤",
"z": "㉙", "x": "㉘", "c": "㉚", "v": "㉖", "b": "㉗", "n": "㉓", "m": "㉒", ",": "㉑", ".": "㉔", "/": "㉕",
],
[
"q": "ⅸ", "w": "ⅷ", "e": "ⅹ", "r": "ⅵ", "t": "ⅶ", "y": "ⅲ", "u": "ⅱ", "i": "ⅰ", "o": "ⅳ", "p": "ⅴ",
"a": "Ⅸ", "s": "Ⅷ", "d": "Ⅹ", "f": "Ⅵ", "g": "Ⅶ", "h": "Ⅲ", "j": "Ⅱ", "k": "Ⅰ", "l": "Ⅳ", ";": "Ⅴ",
"z": "Ⅺ", "x": "Ⅻ", "c": "ⅺ", "v": "ⅻ",
],
[
"q": "⒆", "w": "⒅", "e": "⒇", "r": "⒃", "t": "⒄", "y": "⒀", "u": "⑿", "i": "⑾", "o": "⒁", "p": "⒂",
"a": "⑼", "s": "⑻", "d": "⑽", "f": "⑹", "g": "⑺", "h": "⑶", "j": "⑵", "k": "⑴", "l": "⑷", ";": "⑸",
],
]

// KD 1面：ギリシア文字（数字方式、本人の決定）
private static let greekLayout: [Character: String] = [
"q": "ς", "w": "σ", "e": "τ", "r": "π", "t": "ρ", "y": "ν", "u": "μ", "i": "λ", "o": "ξ", "p": "ο",
"a": "ι", "s": "θ", "d": "κ", "f": "ζ", "g": "η", "h": "γ", "j": "β", "k": "α", "l": "δ", ";": "ε",
"c": "ψ", "v": "ω", "n": "χ", "m": "φ", ",": "υ",
]

// KD 2面：キリル文字（B案、本人の採用）。33 文字で 30 マスに収まらない
// э・ю・я は数字段の 1・2・3 に置く
private static let cyrillicLayout: [Character: String] = [
"q": "й", "w": "к", "e": "л", "r": "м", "t": "н", "y": "о", "u": "п", "i": "р", "o": "с", "p": "т",
"a": "а", "s": "б", "d": "в", "f": "г", "g": "д", "h": "е", "j": "ё", "k": "ж", "l": "з", ";": "и",
"z": "у", "x": "ф", "c": "х", "v": "ц", "b": "ч", "n": "ш", "m": "щ", ",": "ъ", ".": "ы", "/": "ь",
"1": "э", "2": "ю", "3": "я",
]

// KF：顔文字（v0.23）。配置は本人の常用7件をホーム段に集めた素案 v3 で確定
// （2026-11-29）。4面構成
private static let kaomojiLayouts: [[Character: String]] = [
[
"q": "(≧▽≦)", "w": "(*^^*)", "e": "(´▽`)", "r": "(^_^)", "t": "(⌒▽⌒)", "y": "(´∀`)", "u": "(＾▽＾)", "i": "(≧◡≦)", "o": "(T_T)", "p": "(；_；)",
"a": "(・∀・)", "s": "orz", "d": "m(_ _)m", "f": "(^^)", "g": "\\(^o^)/", "h": "(^^)/", "j": "(>_<)", "k": "(/_;)", "l": "(^^;", ";": "(´・ω・`)",
"z": "(｀・ω・´)", "x": "(゜д゜)", "c": "Σ(゜д゜)", "v": "(；゜Д゜)", "b": "(´Д｀)", "n": "(；´Д`)", "m": "(´；ω；`)", ",": "(*ノωノ)", ".": "(//▽//)", "/": "(￣ー￣)",
],
[
"q": "(＾○＾)", "w": "(´▽｀)", "e": "(⌒-⌒)", "r": "(＾ω＾)", "t": "(⌒○⌒)", "y": "(≧∇≦)", "u": "(*´▽`*)", "i": "(^^ゞ", "o": "(＾◇＾)", "p": "(≧∀≦)",
"a": "(・ω・)", "s": "(´ω｀)", "d": "(^○^)", "f": "(＾∀＾)", "g": "(⌒∇⌒)", "h": "(´◡`)", "j": "(^▽^)", "k": "(´∀｀*)", "l": "(^^)b", ";": "(´∀`)ゞ",
"z": "(＾人＾)", "x": "(＾▽＾)/", "c": "(´▽`)/", "v": "(^^)v", "b": "(＾∀＾)v", "n": "(≧▽≦)ゞ", "m": "(⌒-⌒)v", ",": "(・∀・)b", ".": "(*^^*)ゞ", "/": "(≧◡≦)v",
],
[
"q": "(；´Д`)", "w": "(´；ω；`)", "e": "(T_T)", "r": "(；_；)", "t": "(/_;)", "y": "(＞＜)", "u": "(；▽；)", "i": "(´Д｀)", "o": "(；ω；)", "p": "(ＴДＴ)",
"a": "(´・_・`)", "s": "m(_ _)m", "d": "orz", "f": "(´・ω・`)", "g": "(´・д・`)", "h": "(；´д｀)", "j": "(´Д⊂", "k": "(×_×)", "l": "(；・ω・)", ";": "(ーー;)",
"z": "(^^;)", "x": "(´▽`;)", "c": "(；´∀｀)", "v": "(´Д｀;)", "b": "(・_・;)", "n": "(´；Д；`)", "m": "＿|￣|○", ",": "(；Д；)", ".": "(´；ω；｀)", "/": "(。´・ω・)",
],
[
"q": "Σ(゜д゜)", "w": "(゜д゜)", "e": "(；゜Д゜)", "r": "(゜ロ゜)", "t": "((；゜Д゜))", "y": "(゜д゜;)", "u": "(゜▽゜)", "i": "(゜∀゜)", "o": "(゜Д゜)", "p": "(；Д゜)",
"a": "(｀Д´)", "s": "(＃´Д｀)", "d": "(｀ε´)", "f": "(｀・ω・´)", "g": "(￣ー￣)", "h": "(￣▽￣)", "j": "(；一_一)", "k": "(・_・)", "l": "(￣ω￣)", ";": "(ー_ー)",
"z": "( ˘ω˘)", "x": "(*ノωノ)", "c": "(//▽//)", "v": "(´///｀)", "b": "(♥ω♥*)", "n": "(´▽`*)", "m": "(・ω・)ノ", ",": "(´・ω・)ノ", ".": "(＾ω＾)ノ", "/": "(´∀｀)ノ",
],
]

    /// キャレット位置の画面座標。使えない矩形を返すクライアントではマウス位置で代用する。
    /// v0.11 の実測で判明したクライアントの癖：
    ///   テキストエディットは幅0の正しい矩形を返す（幅0はキャレットとして正常）。
    ///   Muse アプリは高さ -1 や異常な原点を含む壊れた矩形を返すため、妥当性で弾く。
    /// v0.22 で AquaSKK 方式（attributesForCharacterIndex）を第1の出どころにした。
    /// firstRect の位置がずれる Chrome への対策で、高さは AquaSKK と同様に
    /// 属性辞書のフォントの boundingRect へ付け替える（CaretHelper 側）。
    /// 例外を投げるクライアントがあるため、呼び出しは ObjC ヘルパー経由。
    private func caretRect(client: IMKTextInput) -> NSRect {
        queryCaretRect(client: client).rect
    }

    /// 実際にクライアントへ聞く部分（v0.32 で分離）。実測が取れたら
    /// （矩形，出どころ）を返し、取れなければ nil を返す。
    /// attributes は選択位置と 0 の2つの index で探る：問い合わせる
    /// index でキャッシュの当たり方が変わることが調査で分かっており、
    /// 実績ある IME（macSKK・Squirrel）は 0 を使っている（従来は
    /// 選択位置のみだった）。
    /// phase は診断ログ用（"compose"＝変換中、"activate"＝切り替え直後）
    private func probeCaretRect(client: IMKTextInput, phase: String) -> (rect: NSRect, source: String)? {
        let bundle = client.bundleIdentifier() ?? "?"
        let caret = client.selectedRange()
        // 診断ログ（v0.24）：両経路の生の矩形と採否を、アプリ名つきで
        // ログへ残す（X の検索欄のような取れない場面の特定用。
        // 公開版では keyDiagnosticLog 有効時だけ記録する＝F1）
        var attrRect = NSRect.zero   // ログ用：最後に返ってきた生の矩形
        var attrWin: NSRect? = nil
        var attrIndex = -1
        var helperOK = false
        if caret.location != NSNotFound {
            var indices: [Int] = [caret.location]
            if caret.location != 0 { indices.append(0) }
            for idx in indices {
                var r = NSRect.zero
                if GifuCaretHelper.rect(forClient: client, index: UInt(idx), outRect: &r) {
                    helperOK = true
                    attrRect = r
                    if isUsableCaretRect(r) {
                        attrWin = r
                        attrIndex = idx
                        break
                    }
                }
            }
        }
        // 未確定文字列の範囲で引く。長さ0の挿入位置で引くと、アプリによっては
        // 実際の行より小さく上にずれた矩形が返り、鍵盤が打っている行に被る（v0.12 の実測）。
        let firstRaw = client.firstRect(forCharacterRange: caret, actualRange: nil)
        Self.caretDiagLog("phase=\(phase) app=\(bundle) attr=\(attrRect) ok=\(helperOK) usable=\(attrWin != nil) idx=\(attrIndex) first=\(firstRaw) usable=\(isUsableCaretRect(firstRaw))")
        if let win = attrWin {
            lastGoodCaretRect = win
            Self.caretFailStreak[bundle] = 0
            return (win, "attributes")
        }
        if isUsableCaretRect(firstRaw) {
            lastGoodCaretRect = firstRaw
            Self.caretFailStreak[bundle] = 0
            return (firstRaw, "firstRect")
        }
        Self.caretFailStreak[bundle, default: 0] += 1
        return nil
    }

    /// キャレット矩形と、その出どころ（attributes／firstRect／seed／
    /// lastGood／mouse）。アンカーが実測かどうかを区別するため、
    /// 出どころも返す（v0.25）
    private func queryCaretRect(client: IMKTextInput) -> (rect: NSRect, source: String) {
        if let hit = probeCaretRect(client: client, phase: "compose") {
            Self.keyDiagLog("caret source=\(hit.source) rect=\(hit.rect)")
            return hit
        }
        // 切り替え直後に取れた種（同じアプリで、新しいものだけ使う。v0.32）
        if let seed = freshSeedCaretRect(for: client) {
            Self.keyDiagLog("caret source=seed rect=\(seed)")
            return (seed, "seed")
        }
        // 使える矩形が取れないクライアント（X の返信欄等）では、現行のマウス位置
        // より先に「最後に正常に取れたキャレット位置」を使う（v0.23）
        if let last = lastGoodCaretRect {
            Self.keyDiagLog("caret source=lastGood rect=\(last)")
            return (last, "lastGood")
        }
        Self.keyDiagLog("caret source=mouse")
        let mouse = NSEvent.mouseLocation
        return (NSRect(x: mouse.x, y: mouse.y, width: 1, height: 1), "mouse")
    }

    /// 種が使える条件：同じアプリで、30秒以内に取れたもの（v0.32）
    private func freshSeedCaretRect(for client: IMKTextInput) -> NSRect? {
        guard let seed = seedCaretRect, let date = seedCaretDate,
              seedCaretBundle == client.bundleIdentifier(),
              Date().timeIntervalSince(date) <= 30 else { return nil }
        return seed
    }

    /// アンカーが推定（フォールバック）のままなら、間隔を空けて取り直す（v0.25）。
    /// Chrome／Electron 系は問い合わせに (0,0) を返すことがあるが、少し後に
    /// 聞き直すと取れることがある（keylog の実測、2026-12-02）
    private func scheduleAnchorRetries(client: IMKTextInput, session: Int, attempt: Int) {
        // 最初から取れないことが分かっているアプリと、連続失敗が続いて
        // いるアプリでは取り直しをしない（v0.32）
        let bundle = client.bundleIdentifier() ?? "?"
        if Self.caretRetrySkipBundles.contains(bundle) { return }
        if (Self.caretFailStreak[bundle] ?? 0) >= 25 { return }
        let delays: [Double] = [0.25, 0.7, 1.5, 3.0]
        guard attempt <= delays.count else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delays[attempt - 1]) { [weak self] in
            guard let self = self, self.panelSession == session,
                  self.model.faceRequest != nil, !self.panelAnchorIsReal else { return }
            let q = self.queryCaretRect(client: client)
            if q.source == "attributes" || q.source == "firstRect" {
                self.panelAnchorRect = q.rect
                self.panelAnchorIsReal = true
                self.render(client: client)
            } else {
                self.scheduleAnchorRetries(client: client, session: session, attempt: attempt + 1)
            }
        }
    }

    /// キャレット矩形として使えるか。高さが正で有限、原点が画面の範囲内にあること。
    /// v0.23：原点 (0,0) の矩形は弾く。Chrome が途中から (0,0) を返し始め、
    /// 鍵盤が画面の左下隅に固定される症状があった（2026-11-29 の観察への対策。
    /// attributes 経路は高さをフォント実寸に付け替えるため、高さの検査だけでは落ちなかった）
    /// v0.24：大きすぎる矩形も弾く（行の高さが 120pt を超えることはなく、
    /// 幅 1000pt 級はウィンドウ全体のような矩形。調査レポートの推奨）
    /// v0.32：小さすぎる矩形も弾く。Numbers が (0,0) の代わりに
    /// 非正規化数（1e-314 級）で埋めた矩形を返すことがあり、従来の
    /// 「高さ > 0」「原点がちょうど (0,0)」の検査をすり抜けて鍵盤が
    /// 左下隅へ飛んだ（2026-12-11 実測）。行の高さが 4pt 未満の
    /// キャレットは実在しない
    private func isUsableCaretRect(_ r: NSRect) -> Bool {
        guard r.origin.x.isFinite, r.origin.y.isFinite,
              r.size.width.isFinite, r.size.height.isFinite else { return false }
        guard r.size.height >= 4, r.size.width >= 0 else { return false }
        guard r.size.height <= 120, r.size.width <= 1000 else { return false }
        if abs(r.origin.x) < 1, abs(r.origin.y) < 1 { return false }
        return NSScreen.screens.contains { $0.frame.insetBy(dx: -60, dy: -60).contains(r.origin) }
    }

    /// 問い合わせをせずに使える最良の推定位置（種→最後に正常だった
    /// 位置→マウス）。鍵盤を出し始める瞬間の暫定位置に使う（v0.24。
    /// 種は v0.32 で追加：この入力先で切り替え直後に取れたものだけ）
    private func fallbackCaretRect() -> NSRect {
        if let seed = seedCaretRect, let date = seedCaretDate,
           Date().timeIntervalSince(date) <= 30 { return seed }
        if let last = lastGoodCaretRect { return last }
        let mouse = NSEvent.mouseLocation
        return NSRect(x: mouse.x, y: mouse.y, width: 1, height: 1)
    }

    /// キャレット診断ログ（v0.24）。Application Support の Gifu フォルダへ
    /// keylog-<マシン名>.txt として出す。
    /// 公開版の差分（脅威モデル洗い出し F1、2026-12-30）：開発版では
    /// オプションに寄らず常時記録し、Dropbox フォルダがあればそちらへ
    /// 書き出していたが、公開版ではオプション keyDiagnosticLog=true の
    /// 時だけ記録し、書き出し先も Application Support のみにした
    /// （利用者の行動記録が告知なくクラウド同期先へ出るのを避けるため。
    /// 開発ツリーは現状維持で、この差分は公開ツリー側でのみ管理する）。
    /// 記録はアプリ名と矩形だけで、打ったキーの内容は含めない。
    /// 肥大化防止に、書くたびにサイズを見て、約1MBを超えていたら後半を残して切り詰める
    private static func caretDiagLog(_ text: String) {
        guard UserDefaults.standard.bool(forKey: "keyDiagnosticLog") else { return }
        let fm = FileManager.default
        let machine = ProcessInfo.processInfo.hostName
            .replacingOccurrences(of: ".local", with: "")
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Gifu")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("keylog-\(machine).txt")
        if let attrs = try? fm.attributesOfItem(atPath: file.path),
           let size = attrs[.size] as? Int, size > 1024 * 1024,
           let data = try? Data(contentsOf: file) {
            try? Data(data.suffix(512 * 1024)).write(to: file)
        }
        let line = "\(Date()) \(text)\n"
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: file, atomically: true, encoding: .utf8)
        }
    }

}
