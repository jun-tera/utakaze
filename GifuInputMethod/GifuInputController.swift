import Cocoa
import InputMethodKit

// 入力コントローラ。状態機械は第1段プロトタイプ（prototype/engine.py）の移植：
//   入力中（ローマ字→ひらがな）→ スペースで面表示 → キーで選択確定
//   面表示中の BS は読みの末尾を消して未変換に戻る。
// v0.9：辞書をスタブから本搭載に変更。Dictionary.swift が TSV 正本を読み込み、
//       30キー版（数字段なし）の面を構成する。辞書は本体と分離され、
//       ~/Library/Application Support/Gifu/dictionary.tsv を置けば差し替えできる。
// v0.10（第4段）：面の表示を未確定文字列への併記から、キャレット近くの
//       仮想鍵盤ウィンドウ（FaceWindow.swift）に変更。表示遅延の設定つき。
// v0.12：キャレット矩形の妥当性判定（壊れた矩形を返すクライアントではマウス位置へ）、
//       ローマ字の「n」の保留（「na」が「んあ」になる事故の修正）、
//       旧字体・異体字のセルを仮想鍵盤で淡く色分け（variants.txt）。
// v0.15（第5段）：ローマ字変換の本格化に合わせて状態モデルを整理した。
//       sealedKana（かなとして固定した前半）＋ romajiBuffer（現在の区間の
//       ローマ字そのまま）を持ち、毎打鍵 Romaji.toKana にかけ直すので
//       「nna→んな」の先読みが効く。あわせて記号の全角変換（、。！？：；・と長音）、
//       Ctrl+J／K／L の確定操作、英数キー（102）／かなキー（104）の受け口を追加。
// v0.16（第5段）：「'」も長音に割り当て（本人の AZIK と同じ）。
//       複合読み（絞り込み）を実装：面表示中に「:」（英文キーボードでは Shift+;、
//       2026-11-28 本人決定）を押して別読みを打つと、両方の読みを持つ字だけに
//       候補が絞られる。繰り返し「:」で読みを重ねられる（試作 engine.py の
//       narrow の考え方を、複数読みの累積に拡張）。
// v0.17（第5段）：本人の実使用フィードバック（2026-11-28）を受けた一括改修。
//       スペース前の絞り込み（読み入力中に「:」で開始）、面戻し（BS＝2面目以降は
//       1面戻る＝風の「仮想鍵盤後退キー=BS」、Shift+Space も可）、括弧の全角変換
//       （[]→「」 {}→『』 ()→（））、Ctrl+; の全角英字確定、Shift+英字の大文字入力、
//       Option+記号の半角入力、追加読み補遺（連濁・促音形、Dictionary 側）。
//       ローマ字の n の並びはオプション nRunCollapse で「ん＋な行」に寄せられる。
// v0.18（第5段）：mini 実使用フィードバック第2弾（2026-11-28）。
//       「-」は既定で半角マイナス（オプション minusAsLongVowel で音引きに戻せる）、
//       Shift+' は全角の「〜」、記号変換に < → ・（中黒）と > → …（三点リーダー）を
//       追加（オプション angleSymbolConvert で無効化可）、特殊鍵盤 FJ（括弧）／
//       JF（図形・記号）／DK（数字）を追加。追加読み補遺に半濁化 168 件を追加
//       （般=ぱん など。v0.17 の生成で半濁化の規則が抜けていた）。
// v0.18a（第5段）：スペースの半角／全角の使い分け（本人の仕事に必須、緊急追加）。
//       鍵盤が出ていない時、未確定なしなら Space／Shift+Space で半角／全角を入れ、
//       入力中の Shift+Space は読みを確定してから入れる。入力中の Space は従来
//       どおり面を開く。オプション swapSpaceWidth で半角／全角を逆転（風は逆）。
// v0.18b（第5段）：特殊鍵盤の確定仕様と配置を本人の指定に合わせた。
//       FJ（括弧）と JF（記号）は1回入力したら閉じる（数字 DK は連続入力のため
//       開いたまま）。オプション specialKeepOpen で FJ／JF も出しっ放しにできる。
//       JF の配置は本人の指定どおりに差し替え、FJ の下段を左右対称に直した。
// v0.19（第5段）：「;」を促音「っ」にする（本人の SKK の割り当て「;→っ」と同じ
//       使い方で慣れているため）。オプション semicolonAsSokuon（既定 true）で
//       従来の全角セミコロン「；」に戻せる。面表示中は選択キー優先のまま。
// v0.20（第5段）：本人の実使用フィードバック第3弾（2026-11-29）。
//       ・ローマ字表に che／she／je（ちぇ／しぇ／じぇ）を追加（e段の欠落）
//       ・撥音の規則を変更：「nn」は2文字で「ん」（sonna→そんあ、
//         sonnna→そんな）。旧 nRunCollapse オプションは廃止
//       ・数字キー：未確定がある時に数字を押すと、未確定分を確定してから
//         数字をそのまま入れる（従来はアプリへ返して飲み込まれていた）
//       ・Shift+英字：既定では Shift なしと同じくローマ字変換する。
//         オプション shiftAsAlphabet=true で従来の大文字確定入力に戻る
//         （詩風ではこちらを既定にする）
// v0.22（第5段）：v0.21 実使用フィードバックと待ち行列の一括反映（2026-11-29）。
//       ・FJ（括弧）に2面目「罫線」を追加（左＝細線／右＝太線の線対称、F＝─／J＝━）
//       ・KD の既定を「1文字で閉じる」に変更（出しっ放しは specialKeepOpen で）
//       ・Ctrl+文字の判定をキーコード基準に（Ctrl+U／I／O／P が利かない件の対策）、
//         オプション keyDiagnosticLog で届いたキーを記録できる診断を追加
//       ・Ctrl+G＝Esc 相当を追加（オプション ctrlGAsEscape、既定オン。詩風でも同名）
//       ・変換表に無い子音は捨てずに未確定表示に残す（「bs」が「s」に見えた件）
//       ・仮想鍵盤を約80%に縮小（セル 46pt→37pt、FaceWindow 側）
//       ・キャレット矩形に AquaSKK 方式（attributesForCharacterIndex）を
//         第2経路として追加（CaretHelper 経由。Chrome 等の位置ずれ対策）
// v0.23（第5段）：貯まっていた待ち行列の一括反映（2026-11-30、本人の版上げ指示）。
//       ・本人の個人設定を追加（2026-11-30）：ローマ字の短縮「ds」→「です」
//         「ms」→「ます」と、入力中の「q」でのカタカナ確定（SKK の q と同じ働き）
//       ・面表示中の「x」の扱いを修正（2026-11-30、本人の指摘）：x のマスに文字が
//         ある時はその文字を入力し、マスが空の時だけ「戻る」にする（BS は常に戻る）。
//         従来は文字があっても戻ってしまい、「とつ」の面の x の「突」が打てなかった
//       ・DK に新1面目「テンキー」を追加（右手の 789／456／123 配置、
//         小指の上下段は空き、;＝△。左手ホーム段に全角空白・全角読点・#。
//         旧1・2面目とあわせて出しっ放し）
//       ・特殊鍵盤 KF（顔文字、4面）を追加。長い顔文字はセル内で自動縮小表示
//       ・英字モードを追加：未確定なしの Ctrl+L で入り、打った文字がそのまま
//         入る（未確定の塊は持たない）。出口は Enter／Ctrl+J／Esc で、
//         入る前にいたかなモードへ戻る。大文字を打った後も抜けない（粘着）
//       ・Enter の改行オプション enterSendsNewline（既定オン＝確定して改行も
//         送る。本人の SKK 習慣）。かなの確定時と英字モードの出口で共通
//       ・変換できないローマ字を Ctrl+J／K で捨てない：かな部分が空なら
//         何もせず、ある場合はその部分だけ確定して残りを未確定に残す
//       ・鍵盤位置のフォールバック改善：原点 (0,0) の矩形を弾き、使える矩形が
//         取れない時は「最後に正常に取れたキャレット位置」を使う
// v0.24（第5段）：キャレット追随の改善と DK テンキー面の確定形（2026-12-01）。
//       ・位置の問い合わせを次ランループへ遅延し、表示中は凍結。妥当性ゲートに
//         大きすぎる矩形の排除を追加。診断ログを Dropbox へ常時出力
//       ・DK は物理 BS／Enter／Tab を素通し（閉じるのは Esc／Ctrl+G と
//         見出しの「閉じる」ボタン）、動作マス E／T／Y、数字段の回転配置、
//         最上段の数字キーの直接入力
// v0.25（第5段）：キャレット追随の実測に基づく補強と小修正（2026-12-02）。
//       ・アンカーが取れなかった時は間隔を空けて取り直す（Chrome／Electron は
//         (0,0) を返しても少し後に取れることが keylog の実測で判明）
//       ・特殊鍵盤の表示中にキャレットが大きく動いたらアンカーを付け替える
//       ・閉じるボタンの表示を「閉じる（ESC）」に変更
//       ・Shift+, の中黒変換を廃止（/ で ・ が出るので足りる。本人の指示）
// v0.26（第5段）：かな入力部の差し替え口（調の第1段、2026-12-02）。
//       状態（sealedKana＋romajiBuffer）と再解析・末尾nの固定・起動文字列の
//       検出を RomajiEngine（KanaEngine.swift の口の裏側）へ移し、
//       コントローラは口越しにだけ触る。挙動は v0.25 と完全に同じ

@objc(GifuInputController)
class GifuInputController: IMKInputController {

    // かな入力部（差し替え口 KanaEngine の裏側。第1段は RomajiEngine、v0.26）
    private var engine: any KanaEngine = RomajiEngine()
    // 選択中のかな入力部の種類（オプション kanaEngine、既定は "romaji"。
    // "shirabe" で調エンジン、第2段 v0.27）
    private var currentEngineKind = "romaji"
    // 調から鍵盤呼び出しで一時的にローマ字へ移っている間は true。
    // 鍵盤が閉じるか確定したら調へ戻る（v0.27）
    private var inRomajiExcursion = false
    /// いま調エンジンが差さっているか（キー配線の切り替え用）
    private var isShirabeActive: Bool { engine is ShirabeEngine }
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
    private var narrowEngine: ShirabeEngine? = nil            // 絞り込み読みを調で打つ時の専用入力部（v0.28）
    private var currentKeyCode: UInt16 = 0                    // 処理中のイベントのキーコード（絞り込みの調入力用、v0.28）
    private var pendingBaseReading: String? = nil             // スペース前の絞り込みの基底読み（面を開く前）
    private var specialTitle: String? = nil                   // 特殊鍵盤（FJ／JF／DK／KD／KF）表示中ならその見出し
    private var specialKind = ""                              // 特殊鍵盤の種類（fj／jf／dk／kd／kf）
    // 調の Z・X から特殊鍵盤を開いた時に引き継いだ読み（v0.30、スタック6）。
    // 開いている間は未確定表示として残し、文字を選んだら読み＋その文字で
    // 確定する。閉じたらエンジン側に残っている読みで入力を続ける
    private var specialBaseReading: String? = nil
    private var alphabetMode = false                          // 英字モード中か（v0.23）
    private var lastGoodCaretRect: NSRect? = nil              // 最後に正常に取れたキャレット矩形（v0.23）
    // 切り替え直後（変換が始まる前）に取れたキャレット矩形＝「種」と、
    // その時刻とアプリ（v0.32）。変換中の問い合わせが (0,0) を返す
    // アプリでも、切り替えの瞬間なら取れることが本人の目視で分かった
    // （IME 切替アイコンが移動後のキャレット位置に正しく出る）ため、
    // 変換中の予備として使う
    private var seedCaretRect: NSRect? = nil
    private var seedCaretDate: Date? = nil
    private var seedCaretBundle: String? = nil
    // アプリ別の連続失敗数（v0.32）。コントローラは入力先ごとに作られる
    // ため、学習はプロセス全体で共有する static に持つ。実測が取れたら
    // そのアプリは 0 に戻る
    private static var caretFailStreak: [String: Int] = [:]
    // 再試行を最初からしないアプリ（v0.32）。InDesign はホスト側が
    // IME の表示位置を画面端に固定する仕様で、取れないことが調査で
    // 確定している
    private static let caretRetrySkipBundles: Set<String> = ["com.adobe.InDesign"]
    private var panelAnchorRect: NSRect? = nil                // 表示中の鍵盤のアンカー位置（v0.24。表示中は凍結）
    private var panelAnchorIsReal = false                     // アンカーが実測の矩形か（偽なら再試行の対象、v0.25）
    private var panelSession = 0                              // 鍵盤セッションの世代（遅延した位置の取り直しの番兵、v0.24）
    private weak var lastClient: IMKTextInput? = nil          // 閉じるボタンのコールバック用（v0.24）
    private var specialKeyOrders: [[Character]] = []          // 特殊鍵盤の面ごとのキー順（KD 2面目は数字段を足す）
    private var currentShift = false                          // 処理中のイベントの Shift 状態（特殊鍵盤の大文字用）

    // 辞書：読み → [(面0始まり, キー, 漢字)]。プロセス内で一度だけ読み込む
    private static let dictionary: [String: [(Int, String, String)]] = GifuDictionary.load()
    // 字 → その字の読み全部（絞り込みの照合用）。辞書を反転して作る
    private static let readingsByKanji: [String: Set<String>] = {
        var map: [String: Set<String>] = [:]
        for (reading, entries) in GifuInputController.dictionary {
            for entry in entries {
                map[entry.2, default: []].insert(reading)
            }
        }
        return map
    }()
    // 旧字体・異体字の集合（鍵盤の色分け用）。プロセス内で一度だけ読み込む
    private static let variants: Set<UInt32> = GifuDictionary.loadVariants()
    // 部首・部品の属性表と部首名の表（部品絞り込み用、v0.31）。プロセス内で一度だけ読み込む
    private static let attributes = GifuDictionary.loadAttributes()
    private static let radicalNames: [String: Set<Int>] = GifuDictionary.loadRadicalNames()
    private static let radicalReps: [Int: String] = GifuDictionary.radicalRepresentatives
    // 全読みの候補を寄せ集めたもの（読み無しで「/」から始める合成の入口用、v0.31）
    private static let allEntries: [(Int, String, String)] = {
        var seen = Set<String>()
        var result: [(Int, String, String)] = []
        for entries in GifuInputController.dictionary.values {
            for e in entries {
                if seen.insert("\(e.0)/\(e.1)/\(e.2)").inserted { result.append(e) }
            }
        }
        return result
    }()

    /// 「/」の言葉を部品フィルタへ解釈する（解釈できなければ nil）
    private static func resolveComponent(_ kana: String) -> ComponentFilter? {
        GifuDictionary.resolveComponentTerm(kana, readingsByKanji: readingsByKanji,
                                            radicals: attributes.radicals,
                                            components: attributes.components,
                                            radicalNames: radicalNames,
                                            radicalReps: radicalReps)
    }

    /// 字が適用済みの絞り込み指定を全部満たすか（読み・部品の AND）
    private func satisfiesTerms(_ ch: String) -> Bool {
        appliedTerms.allSatisfy { term in
            switch term {
            case .reading(let r):
                return Self.readingsByKanji[ch]?.contains(r) == true
            case .component(let f):
                return GifuDictionary.matches(ch, filter: f,
                                              radicals: Self.attributes.radicals,
                                              components: Self.attributes.components)
            }
        }
    }
    // 30キー版のキー順（数字段なし）。面のセル位置はこの順序で決まる
    private let keyOrder = Array("qwertyuiopasdfghjkl;zxcvbnm,./")
    // 仮想鍵盤ウィンドウ（プロセス内で共有）
    private let faceWindow = FaceWindow.shared

    // 記号の全角変換（未確定があれば確定してから入れ、無ければそのまま入れる）
    // > → …（三点リーダー）は本人の希望（v0.18）。< → ・（中黒）は v0.18 で
    // 入れたが、/ で ・ が出るので足りるとして v0.25 で廃止した。v0.31 で
    // 「/」が部品指定の入口になったため、・ の出し先として Shift+, （= <）を
    // 復活させる（2026-12-02 本人決定）。「/」の "・" は、部品指定に回らない
    // 場面（保留中の子音だけの時など）の受け皿として残す。
    // オプション angleSymbolConvert=false で > の変換だけ無効化できる
    private let symbolMap: [String: String] = [
        ",": "、", ".": "。", "!": "！", "?": "？", ":": "：", ";": "；", "/": "・",
        "<": "・", ">": "…",
    ]

    /// 記号・括弧の全角変換（< と > はオプションで外せる）
    private func fullwidthSymbol(_ key: String) -> String? {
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
    // Shift+Option+記号で入れる半角記号（キーの上段に印刷された側。US 配列）
    private let shiftedSymbolMap: [String: String] = [
        "1": "!", "2": "@", "3": "#", "4": "$", "5": "%",
        "6": "^", "7": "&", "8": "*", "9": "(", "0": ")",
        "-": "_", "=": "+", "[": "{", "]": "}", "\\": "|",
        ";": ":", "'": "\"", ",": "<", ".": ">", "/": "?",
    ]

    /// 現在の読み（変換できた分）と、未確定の残り。かな入力部から引く
    private var parsed: (kana: String, rest: String) {
        engine.reading
    }

    private var hasComposition: Bool {
        engine.hasInput
    }

    /// Enter で確定した時に、改行もアプリへ送るか（v0.23）。
    /// オプション enterSendsNewline（既定オン。本人の SKK 習慣は「送る」）。
    /// 詩風（公開版）ではローマ字の Enter が半角（英字）確定になり
    /// 改行を送らないため（2026-12-17 本人決定）、このオプションが
    /// 効くのは面表示中・絞り込み指定中・英字モードの出口・調の
    /// Enter の経路だけになった。開発版では従来どおり、かなの
    /// 確定時と英字モードの出口で共通のオプションとして働く
    private var enterSendsNewline: Bool {
        let d = UserDefaults.standard
        return d.object(forKey: "enterSendsNewline") == nil || d.bool(forKey: "enterSendsNewline")
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let client = sender as? IMKTextInput, let event = event else { return false }
        guard event.type == .keyDown else { return false }
        let flags = event.modifierFlags
        currentShift = flags.contains(.shift)
        currentKeyCode = event.keyCode
        syncEngineKind()
        // Option+記号／括弧は半角のまま入れる（全角記号しか打てない問題への逃げ道）。
        // Shift も同時なら、キーの上段に印刷された記号を半角で入れる（v0.17c）。
        // それ以外の Option 付き操作はアプリ側に任せる
        if flags.contains(.option) && !flags.contains(.command) && !flags.contains(.control) {
            let rawKey = (event.charactersIgnoringModifiers ?? "").lowercased()
            let insert: String?
            if flags.contains(.shift) {
                insert = shiftedSymbolMap[rawKey]
            } else if symbolMap[rawKey] != nil || bracketMap[rawKey] != nil {
                insert = rawKey
            } else {
                insert = nil
            }
            if let insert = insert {
                if faceIndex != nil {
                    commit(client: client, text: faceReading)
                } else if let base = pendingBaseReading {
                    commit(client: client, text: base)
                } else if hasComposition {
                    sealPendingN()
                    commit(client: client, text: parsed.kana)
                }
                client.insertText(insert as NSString,
                                  replacementRange: NSRange(location: NSNotFound, length: 0))
                return true
            }
            return false
        }
        // Command 付きの操作（コピー等）はアプリ側に任せる
        if flags.contains(.command) { return false }
        // Ctrl+J 系の確定操作
        if flags.contains(.control) {
            return handleControl(event: event, client: client)
        }
        // 英字モード中は、かな変換を通さず打った文字をそのまま入れる（v0.23）
        if alphabetMode {
            return handleAlphabetMode(event: event, client: client)
        }
        // Shift+' ＝ 全角の「〜」（v0.18、本人の割り当て）。
        // 音引きは「'」単独が担い、その Shift 側に 〜 を充てる
        if event.keyCode == 39 && flags.contains(.shift) {
            if faceIndex != nil {
                commit(client: client, text: faceReading)
            } else if let base = pendingBaseReading {
                commit(client: client, text: base)
            } else if hasComposition {
                sealPendingN()
                commit(client: client, text: parsed.kana)
            }
            client.insertText("〜" as NSString,
                              replacementRange: NSRange(location: NSNotFound, length: 0))
            return true
        }
        // 英数キー（102）＝ひらがな確定、かなキー（104）＝カタカナ確定。
        // Karabiner の⌘単押しルール（左⌘→英数、右⌘→かな）と対になる受け口
        if event.keyCode == 102 || event.keyCode == 104 {
            return commitAsKana(client: client, katakana: event.keyCode == 104)
        }
        let chars = event.characters ?? ""
        // 特殊キーは文字ではなくキーコードで判定する（Delete は環境により characters が安定しないため）
        let key: String
        switch event.keyCode {
        case 51: key = "\u{7F}"   // Delete（いわゆる BS）
        case 53: key = "\u{1B}"   // Escape
        case 36, 76: key = "\r"   // Return / テンキーの Enter
        default: key = chars.lowercased()
        }

        if faceIndex != nil {
            // Shift+Space は1面戻る（面送りの逆向き）
            if key == " " && flags.contains(.shift) && narrowRomaji == nil {
                faceIndex = (faceIndex! + faces.count - 1) % faces.count
                showFace(client: client)
                return true
            }
            return handleWhileShowingFace(key: key, client: client)
        }

        // スペース前の絞り込み読みの入力中
        if narrowRomaji != nil {
            return handleComposingNarrowInput(key: key, client: client)
        }

        // スペースの半角／全角（v0.18a）。鍵盤が出ていない時だけ働く。
        // 既定：Space＝半角、Shift+Space＝全角。
        // オプション swapSpaceWidth で逆転する（風では逆だった）
        if event.keyCode == 49 {
            let swap = UserDefaults.standard.bool(forKey: "swapSpaceWidth")
            let wide = flags.contains(.shift) != swap
            if !hasComposition && pendingBaseReading == nil {
                // 未確定なし：半角／全角を自分で入れる（逆転オプションを効かせるため）
                client.insertText((wide ? "　" : " ") as NSString,
                                  replacementRange: NSRange(location: NSNotFound, length: 0))
                return true
            }
            if flags.contains(.shift) {
                // 入力中の Shift+Space：読みを確定してからスペースを入れる
                if let base = pendingBaseReading {
                    commit(client: client, text: base)
                } else if hasComposition {
                    sealPendingN()
                    commit(client: client, text: parsed.kana)
                }
                client.insertText((wide ? "　" : " ") as NSString,
                                  replacementRange: NSRange(location: NSNotFound, length: 0))
                return true
            }
            // 入力中の単なる Space は従来どおり面を開く（下の switch へ）
        }

        // Shift+英字（v0.20 で変更）：既定では Shift なしと同じくローマ字変換に
        // 回す（下の switch で小文字として処理される）。オプション
        // shiftAsAlphabet=true の時だけ、大文字をそのまま確定入力する
        // （未確定があれば先に確定する。詩風では true を既定にする）
        if UserDefaults.standard.bool(forKey: "shiftAsAlphabet"),
           chars.count == 1 && chars != key && chars.first!.isLetter {
            if let base = pendingBaseReading {
                commit(client: client, text: base)
            } else if hasComposition {
                sealPendingN()
                commit(client: client, text: parsed.kana)
            }
            client.insertText(chars as NSString,
                              replacementRange: NSRange(location: NSNotFound, length: 0))
            return true
        }

        // 部品指定の開始（v0.31、RADICAL-FILTER-DESIGN）。
        // 「/」は、絞り込み指定中なら部品指定の入力へ回す。ローマ字では、
        // 読みがある時も部品指定へ回し、何も入力が無い時は読み無しの
        // 合成の入口として開く。調では「/」が子音キー（ば行）なので、
        // 絞り込み指定中以外の時はそちらへ落とす（調での入口は「:」で
        // 絞り込みを始めてから「/」で部品指定へ切り替える）
        if key == "/" {
            if pendingBaseReading != nil {
                beginNarrowInput(kind: .component)
                refreshComposing(client: client)
                return true
            }
            if !isShirabeActive {
                let p = parsed
                if !p.kana.isEmpty && (p.rest.isEmpty || p.rest == "n") {
                    pendingBaseReading = p.kana + (p.rest == "n" ? "ん" : "")
                    engine.reset()
                    appliedTerms = []
                    beginNarrowInput(kind: .component)
                    refreshComposing(client: client)
                    return true
                }
                if !hasComposition {
                    pendingBaseReading = ""
                    appliedTerms = []
                    beginNarrowInput(kind: .component)
                    refreshComposing(client: client)
                    return true
                }
            }
        }

        switch key {
        case " ":
            // 多段シフト呼び出し（絞り込み指定があればそれも反映する）
            return openFace(client: client)
        case "\u{7F}": // BS
            return handleBackspaceKey(client: client)
        case "\r":
            // 絞り込み指定中は基底読みをひらがなで確定する
            if let base = pendingBaseReading {
                commit(client: client, text: base)
                return enterSendsNewline ? false : true
            }
            // 未確定の文字が無い時はアプリへ返す（送信など、アプリ側の Enter の働きを妨げない）
            if !hasComposition { return false }
            if isShirabeActive {
                // 調の Enter は従来どおり：読みをひらがなで確定し、改行は
                // オプションに従う（2026-12-17 本人決定で調は据え置き。
                // 下のローマ字の作法変更は調には及ばない）
                sealPendingN()
                let p = parsed
                // 変換できない文字だけの時は、何もしない（Ctrl+J／K と同じ扱い、v0.23）
                if p.kana.isEmpty { return true }
                if !p.rest.isEmpty {
                    // かな部分だけ確定して残りを残す。この場合は改行は送らない
                    faceWindow.hide()
                    client.insertText(p.kana as NSString,
                                      replacementRange: NSRange(location: NSNotFound, length: 0))
                    engine.replace(sealed: "", pending: p.rest)
                    refreshComposing(client: client)
                    return true
                }
                commit(client: client, text: p.kana)
                // 確定に加えて改行も送るかはオプション（enterSendsNewline、既定オン）
                return enterSendsNewline ? false : true
            }
            // 詩風（公開版）のローマ字では、Enter は本家「風」に倣って
            // 半角（英字）確定とする（2026-12-17 本人決定）。作法は
            // Ctrl+L の英字確定と同じで、打ったローマ字をそのまま確定
            // する。「ー」等で読みの区間が閉じている（sealedKana が
            // ある）場合は読みで確定する。改行は送らない。
            // 開発版の「ひらがな確定＋改行」は本人の個人仕様として
            // 開発版にだけ残る。公開版のこの経路では enterSendsNewline
            // は効かない（同オプションは面表示中・絞り込み指定中・
            // 英字モードの出口・調の Enter では従来どおり働く）
            let text = engine.sealedKana.isEmpty ? engine.pendingInput : parsed.kana
            commit(client: client, text: text)
            return true
        case "\u{1B}":
            // 絞り込み指定の全取り消し（基底読みの入力に戻る）。指定が無ければアプリへ返す
            if let base = pendingBaseReading {
                engine.replace(sealed: base, pending: "")
                pendingBaseReading = nil
                appliedTerms = []
                refreshComposing(client: client)
                return true
            }
            return false
        case ":":
            // スペース前の絞り込み開始。すでに基底読みがある時は読みの追加に回す。
            // 読みが確定できる形でない時は、従来どおり全角の「：」として処理する
            if pendingBaseReading != nil {
                beginNarrowInput()
                refreshComposing(client: client)
                return true
            }
            let p = parsed
            if !p.kana.isEmpty && (p.rest.isEmpty || p.rest == "n") {
                pendingBaseReading = p.kana + (p.rest == "n" ? "ん" : "")
                engine.reset()
                appliedTerms = []
                beginNarrowInput()
                refreshComposing(client: client)
                return true
            }
            if hasComposition {
                sealPendingN()
                commit(client: client, text: parsed.kana)
            }
            client.insertText("：" as NSString,
                              replacementRange: NSRange(location: NSNotFound, length: 0))
            return true
        case ";":
            // 調エンジン使用中は「;」はワ行の子音キー（エンジン側で処理する、v0.27）
            if isShirabeActive {
                return sendToEngine(key: key, keyCode: event.keyCode, client: client)
            }
            // 「;」は既定で促音「っ」（本人の SKK の割り当てと同じ、v0.19）。
            // オプション semicolonAsSokuon=false で従来の全角セミコロン「；」に戻る。
            // 面表示中は選択キーとして優先されるため、ここには来ない
            if UserDefaults.standard.object(forKey: "semicolonAsSokuon") as? Bool ?? true {
                if let base = pendingBaseReading {
                    commit(client: client, text: base)
                    client.insertText("っ" as NSString,
                                      replacementRange: NSRange(location: NSNotFound, length: 0))
                } else if hasComposition {
                    // 長音と同じ扱い：読みの一部として「っ」を足す
                    engine.sealReading(appending: "っ")
                    refreshComposing(client: client)
                } else {
                    client.insertText("っ" as NSString,
                                      replacementRange: NSRange(location: NSNotFound, length: 0))
                }
                return true
            }
            if let base = pendingBaseReading {
                commit(client: client, text: base)
            } else if hasComposition {
                sealPendingN()
                commit(client: client, text: parsed.kana)
            }
            client.insertText("；" as NSString,
                              replacementRange: NSRange(location: NSNotFound, length: 0))
            return true
        case "-", "'":
            // 「-」は既定で半角マイナス（記号と同じ扱い、v0.18）。
            // オプション minusAsLongVowel=true で従来の音引きに戻る
            if key == "-",
               !UserDefaults.standard.bool(forKey: "minusAsLongVowel") {
                if let base = pendingBaseReading {
                    commit(client: client, text: base)
                } else if hasComposition {
                    sealPendingN()
                    commit(client: client, text: parsed.kana)
                }
                client.insertText("-" as NSString,
                                  replacementRange: NSRange(location: NSNotFound, length: 0))
                return true
            }
            // 長音は読みの一部として扱う（らーめん等）。未入力なら「ー」をそのまま入れる。
            // 「'」は本人の AZIK と同じ割り当て（2026-11-28 本人指示）
            if !hasComposition {
                client.insertText("ー" as NSString,
                                  replacementRange: NSRange(location: NSNotFound, length: 0))
                return true
            }
            engine.sealReading(appending: "ー")
            refreshComposing(client: client)
            return true
        default:
            // 開発版にある本人の個人設定（入力中の q でカタカナ確定）は、詩風
            // （公開版）では 2026-12-01 の本人決定により外してある。ローマ字の
            // q は通常の文字として下の処理でエンジンへ渡る（開発版には残る）
            if key == "q", isShirabeActive, !currentShift,
               !engine.hasInput, narrowRomaji == nil, pendingBaseReading == nil {
                // 調の Q キー（v0.29 で Z に付けた表示トグルを、v0.30 で Q へ
                // 移行。スタック6で Z は特殊鍵盤の入口になったため）：
                // 鍵盤パネル（shirabePanel）の表示トグル。入力が空の時だけ
                // 効く。オンの間は、入力を始める前から S0 の鍵盤を出して
                // おく。ローマ字では q は通常の文字としてエンジンへ渡るので、
                // 調の時だけここで奪う（英字モード中は上の分岐で
                // 処理済み。入力中はエンジン側で何もしないキーになる）
                let d = UserDefaults.standard
                let on = !d.bool(forKey: "shirabePanel")
                d.set(on, forKey: "shirabePanel")
                if on {
                    updateShirabePanel(client: client)
                } else {
                    faceWindow.hide()
                }
                return true
            }
            if (key.count == 1 && key.first!.isLetter)
                || (isShirabeActive && [";", ",", ".", "/"].contains(key)) {
                // かな入力部へキーを渡す。特殊鍵盤の呼び出し（FJ＝括弧、
                // JF＝記号、DK＝数字、KD＝ギリシア・キリル、KF＝顔文字）の
                // 検出はエンジン側の仕事で、指示として返ってくる（v0.26）。
                // 調では子音キーの「;」「,」「.」「/」もエンジンへ渡す（v0.27）
                return sendToEngine(key: key, keyCode: event.keyCode, client: client)
            }
            if let symbol = fullwidthSymbol(key) {
                // 記号・括弧：未確定分を確定してから全角で入れる
                if let base = pendingBaseReading {
                    commit(client: client, text: base)
                } else if hasComposition {
                    sealPendingN()
                    commit(client: client, text: parsed.kana)
                }
                client.insertText(symbol as NSString,
                                  replacementRange: NSRange(location: NSNotFound, length: 0))
                return true
            }
            if key.count == 1, key.first!.isNumber, hasComposition || pendingBaseReading != nil {
                // 数字（v0.20、本人の仕様）：未確定がある時に数字を押したら、
                // 未確定分を確定してから数字をそのまま入れる（数字自体も確定）。
                // 未確定が無い時は従来どおりアプリへ返す。面表示中はここに来ない
                // （40キー版では選択キーとして優先される）
                if let base = pendingBaseReading {
                    commit(client: client, text: base)
                } else {
                    sealPendingN()
                    commit(client: client, text: parsed.kana)
                }
                client.insertText(key as NSString,
                                  replacementRange: NSRange(location: NSNotFound, length: 0))
                return true
            }
            return false
        }
    }

    /// 面を開く。スペース前の絞り込み指定（pendingBaseReading）があれば、
    /// 基底読みの候補を適用済みの指定（読み・部品の AND）で絞ってから開く。
    /// 絞ると空になる場合は、絞らずに開いて指定を取り消す（行き止まりにしない）。
    /// 基底読みが空の時は「/」から始めた合成の入口で、候補は全字になる（v0.31）
    private func openFace(client: IMKTextInput) -> Bool {
        if let base = pendingBaseReading {
            let all: [(Int, String, String)]
            if base.isEmpty {
                all = Self.allEntries
            } else {
                guard let entries0 = Self.dictionary[base], !entries0.isEmpty else { return false }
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
            faces = buildFaces(entries: entries)
            faceIndex = 0
            faceReading = base
            pendingBaseReading = nil
            narrowRomaji = nil
            showFace(client: client)
            return true
        }
        // 通常の呼び出し。保留中の「n」は「ん」に確定してから引く
        sealPendingN()
        let reading = parsed.kana
        if let entries = Self.dictionary[reading], !entries.isEmpty {
            currentEntries = entries
            appliedTerms = []
            narrowRomaji = nil
            faces = buildFaces(entries: entries)
            faceIndex = 0
            faceReading = reading
            showFace(client: client)
            return true
        }
        return false
    }

    /// 絞り込み指定の入力を始める。kind は「:」で始めた読み指定か、
    /// 「/」で始めた部品指定か（v0.31）。調が選択されている時は、指定も
    /// 調で打てるよう専用の入力部を用意する（v0.28。本人の指摘：
    /// スペースで純風（面）の制御に移ると絞り込みがローマ字になってしまう）
    private func beginNarrowInput(kind: NarrowKind = .reading) {
        narrowKind = kind
        narrowRomaji = ""
        narrowEngine = currentEngineKind == "shirabe" ? ShirabeEngine() : nil
    }

    /// 入力中の絞り込み指定を取り出す（かな文字列）。入力中でなければ nil
    private func narrowInputKana() -> String? {
        guard let nr = narrowRomaji else { return nil }
        if let ne = narrowEngine { return ne.reading.kana }
        var (kana, rest) = Romaji.toKana(nr)
        if rest == "n" { kana += "ん"; rest = "" }
        return kana
    }

    /// 入力中の絞り込み指定を適用する。適用できたら true。
    /// 読み指定は従来どおり読みとして積む。部品指定は、言葉が部品・部首へ
    /// 解釈できた時だけ積む（解釈できない言葉は適用しない）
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
            guard let filter = Self.resolveComponent(kana) else { return false }
            appliedTerms.append(.component(filter))
            return true
        }
    }

    /// スペース前の絞り込み読みの入力中のキー処理。
    /// 英字＝別読み・部品の入力、Space＝適用して面を開く、「:」＝適用して次の読みへ、
    /// 「/」＝適用して次の部品指定へ、
    /// Enter＝基底読みを確定、BS＝1字消し（空なら入力をやめる）、ESC＝入力をやめる。
    private func handleComposingNarrowInput(key: String, client: IMKTextInput) -> Bool {
        guard let nr = narrowRomaji else { return false }
        switch key {
        case " ":
            _ = applyNarrowTerm()
            return openFace(client: client)
        case "\r":
            commit(client: client, text: pendingBaseReading ?? "")
            return enterSendsNewline ? false : true
        case ":":
            // 入力が空の時は、指定の種類を読みへ切り替えるだけ（v0.31）
            if narrowInputKana()?.isEmpty == true {
                beginNarrowInput()
            } else if applyNarrowTerm() {
                beginNarrowInput()
            }
            refreshComposing(client: client)
            return true
        case "/":
            // 部品指定への切り替え（v0.31）。入力中の指定を適用してから、
            // 次の指定を部品として受ける。入力が空の時は種類の切り替えだけ
            if narrowInputKana()?.isEmpty == true {
                beginNarrowInput(kind: .component)
            } else if applyNarrowTerm() {
                beginNarrowInput(kind: .component)
            }
            refreshComposing(client: client)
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
                refreshComposing(client: client)
                return true
            }
            if nr.isEmpty {
                narrowRomaji = nil
            } else {
                narrowRomaji = String(nr.dropLast())
            }
            refreshComposing(client: client)
            return true
        case "\u{1B}":
            narrowRomaji = nil
            narrowEngine = nil
            refreshComposing(client: client)
            return true
        default:
            switch feedNarrowEngine(key: key, apply: {
                _ = applyNarrowTerm()
                return openFace(client: client)
            }) {
            case .applied(let r):
                return r
            case .fed:
                refreshComposing(client: client)
                return true
            case .notFed:
                break
            }
            if key.count == 1, key.first!.isLetter {
                narrowRomaji = nr + key
                refreshComposing(client: client)
            }
            // それ以外のキーは飲み込む
            return true
        }
    }

    /// 絞り込み読みの入力部（調）へキーを渡した結果
    private enum NarrowFeedResult {
        case notFed          // 調の入力部が無い（ローマ字の従来処理へ）
        case fed             // エンジンが受けた（呼び出し側は表示を更新して返す）
        case applied(Bool)   // Enter 指示で適用まで進んだ（結果をそのまま返す）
    }

    /// 絞り込み読みを調で打っている時、キーを専用入力部へ渡し、返ってきた
    /// 指示を絞り込みの操作に読み替える（BS＝1単位消し、取消＝入力をやめる、
    /// Enter＝適用。鍵盤呼び出しは絞り込み中は使わない）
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

    private func handleWhileShowingFace(key: String, client: IMKTextInput) -> Bool {
        guard let idx = faceIndex else { return false }
        // 特殊鍵盤（FJ／JF／DK）が開いている時はそちらを優先する
        if specialTitle != nil {
            return handleSpecialKey(key: key, client: client)
        }
        // 絞り込み読みの入力中はそちらを優先する
        if narrowRomaji != nil {
            return handleNarrowInput(key: key, client: client)
        }
        switch key {
        case " ":
            faceIndex = (idx + 1) % faces.count
            showFace(client: client)
            return true
        case "x":
            // 「x」は戻るキー（v0.21、本人の希望。BS が遠いため）だが、今の面の
            // x のマスに文字が配されている時は、その文字の入力を優先する
            // （v0.23 で修正、本人の指摘）。文字があるのに戻ってしまうと、
            // その文字が永遠に打てない（実例：「とつ」の面の x にある「突」）。
            // マスが空の時だけ、下の BS と同じ戻る動作に落ちる。
            // BS 自体は常に戻るキー。特殊鍵盤では x は従来どおりマスのキー
            if let pos = keyOrder.firstIndex(of: Character("x")),
               faces[idx].indices.contains(pos), !faces[idx][pos].isEmpty {
                commit(client: client, text: faces[idx][pos])
                return true
            }
            fallthrough
        case "\u{7F}":
            // 面表示中の BS：2面目以降では1面戻る（風の「仮想鍵盤後退キー=BS」に倣う）。
            // 1面目では従来どおり、読みの末尾を消して未変換に戻る（試作 v0.2 の仕様）
            if idx > 0 {
                faceIndex = idx - 1
                showFace(client: client)
                return true
            }
            faceIndex = nil
            faces = []
            faceWindow.hide()
            // 読みを未確定に戻して、末尾を1字消す（従来の動作）
            engine.replace(sealed: String(faceReading.dropLast()), pending: "")
            faceReading = ""
            currentEntries = []
            appliedTerms = []
            refreshComposing(client: client)
            return true
        case "\u{1B}":
            faceIndex = nil
            faces = []
            faceReading = ""
            currentEntries = []
            appliedTerms = []
            faceWindow.hide()
            refreshComposing(client: client)
            return true
        case "\r":
            // 面表示中の Enter：読みをひらがなのまま確定する（入力中と同じ）
            commit(client: client, text: faceReading)
            return enterSendsNewline ? false : true
        case ":":
            // 複合読み（絞り込み）開始。英文キーボードでは Shift+; でこの文字が来る
            beginNarrowInput()
            showFace(client: client)
            return true
        case "/":
            // 部品指定の開始（v0.31）。ただし今の面の「/」のマスに文字が
            // 配されている時は、その文字の入力を優先する（v0.33、スタック12。
            // 「x」の v0.23 作法と同じ）。key 列が「/」の字（飼・腫・叩…
            // 69字）が面に出ても選べなかった問題への対処で、マスが空の
            // 時だけ部品指定を開始する
            if let pos = keyOrder.firstIndex(of: Character("/")),
               faces[idx].indices.contains(pos), !faces[idx][pos].isEmpty {
                commit(client: client, text: faces[idx][pos])
                return true
            }
            beginNarrowInput(kind: .component)
            showFace(client: client)
            return true
        case "?":
            // Shift+/ ＝ いつでも部品指定を開始（v0.33、スタック12）。
            // 「/」がマス優先になった分の受け皿。横取りは面表示中に
            // 限る（通常入力では「？」の全角変換が従来どおり働く）
            beginNarrowInput(kind: .component)
            showFace(client: client)
            return true
        default:
            if key.count == 1, let pos = keyOrder.firstIndex(of: Character(key)),
               faces[idx].indices.contains(pos) {
                let ch = faces[idx][pos]
                if !ch.isEmpty {
                    commit(client: client, text: ch)
                    return true
                }
            }
            // 面に無いキーはアプリへ漏らさず飲み込む（文字として混入させない）
            if key.count == 1 { return true }
            return false
        }
    }

    /// Ctrl+J 系の確定操作（SPEC 2.5 の希望）：
    ///   Ctrl+J = ひらがな確定、Ctrl+K = カタカナ確定、
    ///   Ctrl+L = 英字確定（打ったローマ字そのまま）、Ctrl+Shift+L = 全角英字確定。
    ///   面表示中の Ctrl+L はひらがな確定として扱う。
    /// v0.21：上の段（Ctrl+U／I／O／P）でも同じ変換が利く。オプション ctrlRowMode で
    ///   "both"（両方、既定）／"jkl"（下段のみ）／"uiop"（上段のみ）を選ぶ。
    ///   機能ごとの割り当て（努力目標）：ctrlFnHiragana／ctrlFnKatakana／
    ///   ctrlFnAlpha／ctrlFnFullAlpha に1文字を入れると、その Ctrl+文字が
    ///   段の設定より優先してその機能を担う。
    // Ctrl+文字のキーコード対応（US 配列）。確定操作に使う文字だけを載せる
    private static let ctrlKeycodeLetters: [UInt16: String] = [
        32: "u", 34: "i", 31: "o", 35: "p",
        38: "j", 40: "k", 37: "l", 41: ";", 5: "g",
    ]

    private func handleControl(event: NSEvent, client: IMKTextInput) -> Bool {
        // v0.22：Ctrl+文字の判定はキーコード基準を主にした。charactersIgnoringModifiers は
        // 環境（常駐アプリの横取り等）で化けることがあり、Ctrl+U／I／O／P が
        // 利かない報告（2026-11-29）への対策。表に無い文字だけ従来の読み方に落とす
        let c = Self.ctrlKeycodeLetters[event.keyCode]
            ?? (event.charactersIgnoringModifiers ?? "").lowercased()
        Self.keyDiagLog("ctrl keyCode=\(event.keyCode) chars=\(event.charactersIgnoringModifiers ?? "") -> c=\(c)")
        let d = UserDefaults.standard
        // 英字モード中（v0.23）：Ctrl+J で抜ける。Ctrl+G は下の Esc 相当の処理へ
        // 回す（handleEscapeKey が英字モードを抜ける）。それ以外はアプリへ任せる
        if alphabetMode {
            if c == "j" {
                alphabetMode = false
                return true
            }
            if c != "g" { return false }
        }
        // Ctrl+G＝Esc 相当（v0.22、本人の要望）。オプション ctrlGAsEscape
        // （既定オン）で切り替える。詩風（正式版）でも同名のオプションにする
        if c == "g" {
            let on = d.object(forKey: "ctrlGAsEscape") == nil || d.bool(forKey: "ctrlGAsEscape")
            return on ? handleEscapeKey(client: client) : false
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
            return commitAsKana(client: client, katakana: false)
        case "k":
            return commitAsKana(client: client, katakana: true)
        case "l":
            if faceIndex != nil {
                return commitAsKana(client: client, katakana: false)
            }
            if let base = pendingBaseReading {
                // 絞り込みの基底読みがある時は、ひらがなで確定してから英字モードへ（v0.23）
                commit(client: client, text: base)
                alphabetMode = true
                return true
            }
            if !hasComposition {
                // 英字モードへ入る（v0.23）。SKK のようにモードを先に決めて、
                // 入力ソースを切り替えずに大文字込みの英字を打てるようにする
                alphabetMode = true
                return true
            }
            var text = engine.sealedKana.isEmpty ? engine.pendingInput : parsed.kana
            if event.modifierFlags.contains(.shift) {
                text = toFullwidthAscii(text)
            }
            commit(client: client, text: text)
            return true
        case ";":
            // Ctrl+; = 全角英字確定（Ctrl+Shift+L が押しにくいための併用、2026-11-28 本人希望）
            if faceIndex != nil {
                return commitAsKana(client: client, katakana: false)
            }
            if let base = pendingBaseReading {
                commit(client: client, text: base)
                return true
            }
            if !hasComposition { return false }
            let text = engine.sealedKana.isEmpty ? engine.pendingInput : parsed.kana
            commit(client: client, text: toFullwidthAscii(text))
            return true
        default:
            return false
        }
    }

    /// 英字モード中のキー処理（v0.23）。かな変換を通さず、打った文字を
    /// そのまま確定文字として入れる（未確定の塊は持たないので、モード中に
    /// スペースを打ってもスペースが入るだけ。大文字を打った後も抜けない）。
    /// BS はアプリへ返す（確定済み文字を消すのはアプリの仕事）。
    /// Esc で抜け、Enter で抜ける（改行を送るかは enterSendsNewline、
    /// かなの Enter と共通のオプション）。Ctrl+J でも抜ける（handleControl 側）。
    private func handleAlphabetMode(event: NSEvent, client: IMKTextInput) -> Bool {
        switch event.keyCode {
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
        let chars = event.characters ?? ""
        if chars.count == 1, let v = chars.unicodeScalars.first?.value,
           (0x20 ... 0x7E).contains(v) {
            client.insertText(chars as NSString,
                              replacementRange: NSRange(location: NSNotFound, length: 0))
            return true
        }
        return false
    }

    /// Esc と同じ働きを、現在の状態に合わせて行う（Ctrl+G の受け口、v0.22）。
    /// 各状態での Esc の既存の挙動（特殊鍵盤を閉じる／絞り込み入力をやめる／
    /// 面を閉じて読みに戻る／絞り込み指定を全取り消し）を、その優先順位のまま写す。
    /// どの状態でもなければ何もせずアプリへ返す。
    private func handleEscapeKey(client: IMKTextInput) -> Bool {
        if alphabetMode {
            alphabetMode = false
            return true
        }
        if specialTitle != nil {
            closeSpecial(client: client)
            return true
        }
        if narrowRomaji != nil {
            narrowRomaji = nil
            if faceIndex != nil {
                showFace(client: client)
            } else {
                refreshComposing(client: client)
            }
            return true
        }
        if faceIndex != nil {
            faceIndex = nil
            faces = []
            faceReading = ""
            currentEntries = []
            appliedTerms = []
            faceWindow.hide()
            refreshComposing(client: client)
            return true
        }
        if let base = pendingBaseReading {
            engine.replace(sealed: base, pending: "")
            pendingBaseReading = nil
            appliedTerms = []
            refreshComposing(client: client)
            return true
        }
        return false
    }

    /// 診断記録（v0.22）。オプション keyDiagnosticLog=true の時だけ、
    /// ~/Library/Application Support/Gifu/keylog.txt に追記する。
    /// Ctrl+文字が実際にどう届いているか、キャレット矩形の出どころの切り分け用。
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

    /// ひらがな／カタカナでの確定。Ctrl+J／K と英数／かなキーで共用する。
    /// 未確定が無い時は何もせずアプリへ返す。
    /// v0.23 では変換できないローマ字を捨てず、かな部分だけ確定して残りを
    /// 未確定に残していたが、v0.29 で本人の指示（スタック2）により改めた：
    /// 変換できないローマ字が混ざっていても、かまわず表示されている文字列の
    /// まま全部確定する（Ctrl+L の代わりに Ctrl+J で済ませたい、という要望）。
    /// カタカナ確定の時はかな部分だけをカタカナにし、残りはそのまま付ける
    private func commitAsKana(client: IMKTextInput, katakana: Bool) -> Bool {
        if faceIndex != nil {
            let text = katakana ? toKatakana(faceReading) : faceReading
            commit(client: client, text: text)
            return true
        }
        if !hasComposition { return false }
        sealPendingN()
        let p = parsed
        if p.kana.isEmpty && p.rest.isEmpty { return true }
        let kanaText = katakana ? toKatakana(p.kana) : p.kana
        commit(client: client, text: kanaText + p.rest)
        return true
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

    /// 保留中の「n」（な行の可能性で残してある）を「ん」に確定して区間を閉じる。
    /// 実体はかな入力部側（ローマ字固有の都合）
    private func sealPendingN() {
        engine.sealPendingN()
    }

    // MARK: - かな入力部の差し替えとエンジンからの指示（v0.27、調の第2段）

    /// オプション kanaEngine の選択にエンジンを合わせる。未確定や面が
    /// ある間は差し替えず、素の状態の打鍵で切り替わる
    private func syncEngineKind() {
        let want = UserDefaults.standard.string(forKey: "kanaEngine") == "shirabe" ? "shirabe" : "romaji"
        guard want != currentEngineKind else { return }
        guard faceIndex == nil, narrowRomaji == nil, pendingBaseReading == nil,
              !hasComposition, !alphabetMode, !inRomajiExcursion else { return }
        currentEngineKind = want
        if want == "shirabe" {
            engine = ShirabeEngine()
        } else {
            engine = RomajiEngine()
        }
    }

    /// かな入力部へキーを渡し、返ってきた指示を処理する
    private func sendToEngine(key: String, keyCode: UInt16, client: IMKTextInput) -> Bool {
        let instructions = engine.keyDown(EngineKey(char: key, shift: currentShift, keyCode: keyCode))
        for instruction in instructions {
            switch instruction {
            case .openSpecial(let kind):
                // 絞り込みの基底読みがある間は、従来どおり呼び出しに使わない。
                // 調の Z・X から開く時は、読みを引き継ぐ（fromShirabe、v0.30）
                if pendingBaseReading == nil {
                    openSpecial(kind: kind, client: client, fromShirabe: isShirabeActive)
                    return true
                }
            case .backspace:
                // 未確定側で消せるものが無い時は、確定済みの文字を消す
                // BS を合成して送る。そのまま false で返すと、元の打鍵
                // （D の文字そのもの）がアプリに入ってしまう（v0.28 修正）
                if !handleBackspaceKey(client: client) {
                    postKeyEvent(51)
                }
                return true
            case .enter:
                return handleEngineEnter(client: client)
            case .commit:
                return handleEngineCommit(client: client)
            case .cancel:
                // 取り消すものが無い時も打鍵は飲み込む（元の打鍵は
                // K／D の文字なので、アプリへ返すと文字が入ってしまう）
                _ = handleEngineCancel(client: client)
                return true
            case .switchToRomaji:
                switchToRomajiEngine(client: client)
            }
        }
        refreshComposing(client: client)
        return true
    }

    /// BS キーの処理（物理キーと、調の ◇左→◇左 の指示で共用）
    private func handleBackspaceKey(client: IMKTextInput) -> Bool {
        // 絞り込み指定の取り消し：適用済みがあれば最後の1つを外し、
        // 無ければ基底読みの入力に戻る
        if let base = pendingBaseReading {
            if !appliedTerms.isEmpty {
                appliedTerms.removeLast()
            } else {
                engine.replace(sealed: base, pending: "")
                pendingBaseReading = nil
            }
            refreshComposing(client: client)
            return true
        }
        // 未確定の文字が無い時はアプリへ返す（確定済みの文字を消すのはアプリの仕事）
        if !hasComposition { return false }
        engine.backspace()
        refreshComposing(client: client)
        return true
    }

    /// 調の ◇右→◇右（Enter 指示）：読みを確定し、改行は共通オプションに従う。
    /// 改行は合成イベントで送る（元の打鍵は K の文字なので、false で
    /// 返すと改行でなく「k」がアプリに入ってしまう。v0.28 修正）
    private func handleEngineEnter(client: IMKTextInput) -> Bool {
        if let base = pendingBaseReading {
            commit(client: client, text: base)
            if enterSendsNewline { postKeyEvent(36) }
            return true
        }
        if !hasComposition {
            // 打つものが無い時の ◇右→◇右 は、改行そのものを送る
            if enterSendsNewline { postKeyEvent(36) }
            return true
        }
        let p = parsed
        if p.kana.isEmpty {
            // 保留中の子音だけの時は、保留を捨てて改行を送る
            engine.reset()
            refreshComposing(client: client)
            if enterSendsNewline { postKeyEvent(36) }
            return true
        }
        // 調では変換できない残り（rest）は常に空なので、かなをそのまま確定する
        commit(client: client, text: p.kana)
        if enterSendsNewline { postKeyEvent(36) }
        return true
    }

    /// 調の S3 で句読点を選んだ時（commit 指示、v0.32 スタック10）：
    /// 読みを句読点まで含めてそのまま確定する。改行は送らない
    /// （ローマ字側で句読点を打った時の作法に合わせる）
    private func handleEngineCommit(client: IMKTextInput) -> Bool {
        if let base = pendingBaseReading {
            commit(client: client, text: base)
            return true
        }
        if !hasComposition { return true }
        let p = parsed
        if p.kana.isEmpty {
            // 句読点が足された後なので通常は来ない。保留だけの状態なら
            // 捨てて表示を戻す（Enter 指示側の作法に合わせる）
            engine.reset()
            refreshComposing(client: client)
            return true
        }
        commit(client: client, text: p.kana)
        return true
    }

    /// 調の ◇右→◇左（取消指示）：本体の Esc と同じ作法で取り消す
    private func handleEngineCancel(client: IMKTextInput) -> Bool {
        if let base = pendingBaseReading {
            engine.replace(sealed: base, pending: "")
            pendingBaseReading = nil
            appliedTerms = []
            refreshComposing(client: client)
            return true
        }
        if !hasComposition { return false }
        engine.reset()
        refreshComposing(client: client)
        return true
    }

    /// 調の ◇左→◇右（鍵盤呼び出し）：読みを引き継いでローマ字へ一時移行する
    private func switchToRomajiEngine(client: IMKTextInput) {
        guard currentEngineKind == "shirabe", !inRomajiExcursion else { return }
        let kana = engine.reading.kana
        var romaji = RomajiEngine()
        romaji.replace(sealed: kana, pending: "")
        engine = romaji
        inRomajiExcursion = true
        refreshComposing(client: client)
    }

    /// 鍵盤呼び出しの一時移行から調へ戻る（鍵盤が閉じた時・確定した時）
    private func restoreEngineAfterExcursion() {
        guard inRomajiExcursion else { return }
        inRomajiExcursion = false
        engine = ShirabeEngine()
    }

    private func buildFaces(entries: [(Int, String, String)]) -> [[String]] {
        let maxFace = entries.map { $0.0 }.max() ?? 0
        var result = [[String]](repeating: [String](repeating: "", count: keyOrder.count), count: maxFace + 1)
        for (face, key, kanji) in entries {
            if let pos = keyOrder.firstIndex(of: Character(key)) {
                result[face][pos] = kanji
            }
        }
        return result
    }

    /// 読みの表示文字列：基底読み＋適用済みの指定（読みは「:読み」、
    /// 部品は「/当たった部品」）＋入力中の指定（v0.31 で部品指定に対応）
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

    /// 絞り込み指定の入力中（面表示中に「:」か「/」を押した後）のキー処理。
    /// 英字＝別読みの入力、Space／Enter＝絞り込みを適用、BS＝1字消し（空なら入力をやめる）、
    /// ESC＝入力をやめる。適用は「今の候補のうち、指定（読み・部品）を満たす字」だけを残す。
    /// 絞った結果が空になる指定は適用せず入力中のままにする（打ち直せる）。
    private func handleNarrowInput(key: String, client: IMKTextInput) -> Bool {
        guard let nr = narrowRomaji else { return false }
        switch key {
        case " ", "\r":
            _ = applyFaceTerm(client: client)
            return true
        case ":", "/":
            // 指定の連鎖（v0.31）。入力中の指定を適用できたら次の指定へ、
            // 入力が空の時は指定の種類を切り替えるだけ
            let nextKind: NarrowKind = key == "/" ? .component : .reading
            if narrowInputKana()?.isEmpty == true {
                beginNarrowInput(kind: nextKind)
                showFace(client: client)
            } else if applyFaceTerm(client: client) {
                beginNarrowInput(kind: nextKind)
                showFace(client: client)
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
                showFace(client: client)
                return true
            }
            if nr.isEmpty {
                narrowRomaji = nil
            } else {
                narrowRomaji = String(nr.dropLast())
            }
            showFace(client: client)
            return true
        case "\u{1B}":
            narrowRomaji = nil
            narrowEngine = nil
            showFace(client: client)
            return true
        default:
            switch feedNarrowEngine(key: key, apply: { _ = applyFaceTerm(client: client); return true }) {
            case .applied(let r):
                return r
            case .fed:
                showFace(client: client)
                return true
            case .notFed:
                break
            }
            if key.count == 1, key.first!.isLetter {
                narrowRomaji = nr + key
                showFace(client: client)
            }
            // それ以外のキーは飲み込む（面の選択等に漏らさない）
            return true
        }
    }

    /// 面表示中の絞り込み指定を適用する（Space／Enter と、調の Enter 指示で共用）。
    /// 戻り値は「入力が終わったか」。絞ると空になる指定と、部品へ解釈できない
    /// 言葉は適用せず、入力中のままにする（打ち直せる）
    private func applyFaceTerm(client: IMKTextInput) -> Bool {
        guard narrowRomaji != nil, let kana = narrowInputKana() else { return true }
        if kana.isEmpty {
            // 読みが無いまま確定したら、絞り込みの入力自体をやめる
            narrowRomaji = nil
            narrowEngine = nil
            showFace(client: client)
            return true
        }
        switch narrowKind {
        case .reading:
            let kept = currentEntries.filter { Self.readingsByKanji[$0.2]?.contains(kana) == true }
            if kept.isEmpty { return false }   // 空になる読みは適用しない
            currentEntries = kept
            appliedTerms.append(.reading(kana))
        case .component:
            guard let filter = Self.resolveComponent(kana) else { return false }
            let kept = currentEntries.filter {
                GifuDictionary.matches($0.2, filter: filter,
                                       radicals: Self.attributes.radicals,
                                       components: Self.attributes.components)
            }
            if kept.isEmpty { return false }   // 空になる指定は適用しない
            currentEntries = kept
            appliedTerms.append(.component(filter))
        }
        faces = buildFaces(entries: currentEntries)
        faceIndex = 0
        narrowRomaji = nil
        narrowEngine = nil
        showFace(client: client)
        return true
    }

    private func showFace(client: IMKTextInput) {
        guard faceIndex != nil else { return }
        lastClient = client
        // 閉じるボタンは特殊鍵盤の時だけ出す（v0.24）。押されたら特殊鍵盤を閉じる
        faceWindow.showsCloseButton = specialTitle != nil
        faceWindow.onCloseRequested = { [weak self] in
            guard let self = self, self.specialTitle != nil,
                  let c = self.lastClient else { return }
            self.closeSpecial(client: c)
        }
        if panelAnchorRect == nil || !faceWindow.isVisible {
            // 鍵盤を出し始めるところ。まず手元の最良の推定（最後に正常だった
            // 位置、無ければマウス）で即座に出し、正確な位置は次のランループで
            // 取り直して寄せる（v0.24）。同期で聞くと Chrome（Google Docs 等）が
            // 誤った位置を返すことが mozc の実装コメントで知られているための遅延。
            // 表示中は位置を聞き直さず凍結する（mozc／ことりえも同じ実践）
            panelSession += 1
            let session = panelSession
            panelAnchorRect = fallbackCaretRect()
            panelAnchorIsReal = false
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.panelSession == session,
                      self.faceIndex != nil else { return }
                let q = self.queryCaretRect(client: client)
                self.panelAnchorRect = q.rect
                self.panelAnchorIsReal = q.source == "attributes" || q.source == "firstRect"
                self.showFace(client: client)
                if !self.panelAnchorIsReal {
                    // 取れなかった時は間隔を空けて取り直す（v0.25）。
                    // Chrome／Electron 系は (0,0) を返しても、少し後に
                    // 聞き直すと取れることが keylog の実測で分かっている
                    self.scheduleAnchorRetries(client: client, session: session, attempt: 1)
                }
            }
        }
        if let title = specialTitle {
            // 特殊鍵盤：文書側に未確定文字列は出さず、見出しだけ鍵盤に出す。
            // 調から読みを引き継いで開いた時（v0.30）は、その読みを
            // 未確定表示のまま残す
            let marked = specialBaseReading ?? ""
            client.setMarkedText(marked as NSString,
                                 selectionRange: NSRange(location: marked.count, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
            let order = specialKeyOrders.indices.contains(faceIndex!) ? specialKeyOrders[faceIndex!] : keyOrder
            var displayCells = faces[faceIndex!]
            if specialKind == "dk", faceIndex == 0 {
                // DK テンキー面は表示ラベルだけ差し替えるマスがある（v0.29）
                displayCells = displayCells.enumerated().map { (i, s) in
                    Self.tenkeyLabelOverrides[order[i]] ?? s
                }
            }
            faceWindow.show(reading: title, faceIndex: faceIndex!, totalFaces: faces.count,
                            cells: displayCells, keyOrder: order, variants: Self.variants,
                            caretRect: panelAnchorRect ?? fallbackCaretRect())
            return
        }
        // 未確定文字列は読みだけにする（面は仮想鍵盤ウィンドウに出す）
        let display = readingDisplay(base: faceReading)
        client.setMarkedText(display as NSString,
                             selectionRange: NSRange(location: display.count, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        faceWindow.show(reading: display, faceIndex: faceIndex!, totalFaces: faces.count,
                        cells: faces[faceIndex!], keyOrder: keyOrder, variants: Self.variants,
                        caretRect: panelAnchorRect ?? fallbackCaretRect())
    }

    // MARK: - 特殊鍵盤（FJ＝括弧、JF＝記号、DK＝数字、KD＝ギリシア・キリル、KF＝顔文字）

    /// 特殊鍵盤を開く。配置は辞書とは無関係の固定表（本人の設計、SPEC 2.10）。
    /// fromShirabe（調の Z・X から開く、v0.30）は、エンジンをリセットせず
    /// 読みを引き継ぐ：保留中の子音はエンジン側で解除済みで、読みは
    /// specialBaseReading とエンジンの両方に残る。閉じれば調の入力に戻る
    private func openSpecial(kind: String, client: IMKTextInput, fromShirabe: Bool = false) {
        specialKind = kind
        if fromShirabe {
            let kana = engine.reading.kana
            specialBaseReading = kana.isEmpty ? nil : kana
        } else {
            specialBaseReading = nil
        }
        specialKeyOrders = []
        switch kind {
        case "fj":
            faces = [Self.cells(from: Self.bracketLayout, keyOrder: keyOrder),
                     Self.cells(from: Self.keisenLayout, keyOrder: keyOrder)]
            specialTitle = "FJ 括弧"
        case "jf":
            faces = Self.shapeLayouts.map { Self.cells(from: $0, keyOrder: keyOrder) }
            specialTitle = "JF 記号"
        case "kd":
            var cyrillic = Self.cells(from: Self.cyrillicLayout, keyOrder: keyOrder)
            cyrillic += ["1", "2", "3"].map { Self.cyrillicLayout[Character($0)] ?? "" }
            faces = [Self.cells(from: Self.greekLayout, keyOrder: keyOrder), cyrillic]
            specialKeyOrders = [keyOrder, keyOrder + ["1", "2", "3"]]
            specialTitle = "KD 文字"
        case "kf":
            faces = Self.kaomojiLayouts.map { Self.cells(from: $0, keyOrder: keyOrder) }
            specialTitle = "KF 顔文字"
        default:
            faces = Self.numberLayouts.map { Self.cells(from: $0, keyOrder: keyOrder) }
            specialTitle = "DK 数字"
        }
        if specialKeyOrders.count != faces.count {
            specialKeyOrders = faces.map { _ in keyOrder }
        }
        if !fromShirabe {
            engine.reset()
        }
        faceReading = ""
        faceIndex = 0
        showFace(client: client)
    }

    private func closeSpecial(client: IMKTextInput) {
        faceIndex = nil
        faces = []
        specialTitle = nil
        specialKind = ""
        specialBaseReading = nil
        specialKeyOrders = []
        panelAnchorRect = nil
        panelAnchorIsReal = false
        panelSession += 1
        faceWindow.hide()
        restoreEngineAfterExcursion()
        refreshComposing(client: client)
    }

    /// 特殊鍵盤の面が「選んでも開いたまま」かどうか（v0.21 で面ごとに分けた）。
    /// DK は 1〜3面目が連続入力（v0.23 で新1面目「テンキー」が加わり、
    /// 旧1・2面目が2・3面目になった）、4面目以降（丸付き・ローマ・括弧数字）は
    /// 1文字入れたら閉じる。KD は v0.22 で「1文字で閉じる」を既定に変更した
    /// （v0.21 の実使用フィードバックで、本人の要望と逆の挙動だったため）。
    /// FJ／JF／KF も1回で閉じる。出しっ放しにしたい時はオプション
    /// specialKeepOpen=true が全ての特殊鍵盤に効く（handleSpecialKey 側で判定）。
    private func specialStaysOpen(kind: String, face: Int) -> Bool {
        switch kind {
        case "dk": return face < 3
        default: return false
        }
    }

    /// 特殊鍵盤表示中のキー処理。Space は面送り、BS／ESC／Enter で閉じる。
    /// 選んだら閉じるかどうかは面ごと（specialStaysOpen）。オプション
    /// specialKeepOpen=true なら全ての特殊鍵盤が出しっ放しになる。
    /// KD では Shift+キーで大文字になる。
    private func handleSpecialKey(key: String, client: IMKTextInput) -> Bool {
        guard let idx = faceIndex else { return false }
        // アンカーの付け替え（v0.25）：特殊鍵盤は未確定を持たないため、
        // ウインドウを切り替えてもセッションが終わらず、鍵盤が開いた場所に
        // 残り続ける。キー入力のついでにキャレットを取り直し、実測の矩形が
        // アンカーから大きくずれていたら付け替える
        if let anchor = panelAnchorRect {
            let q = queryCaretRect(client: client)
            if q.source == "attributes" || q.source == "firstRect" {
                if !panelAnchorIsReal
                    || abs(q.rect.origin.x - anchor.origin.x) > 100
                    || abs(q.rect.origin.y - anchor.origin.y) > 100 {
                    panelAnchorRect = q.rect
                    panelAnchorIsReal = true
                    showFace(client: client)
                }
            }
        }
        switch key {
        case " ":
            faceIndex = (idx + 1) % faces.count
            showFace(client: client)
            return true
        case "\u{1B}":
            closeSpecial(client: client)
            return true
        case "\u{7F}", "\r", "\t":
            if specialKind == "dk" {
                // DK 表示中は BS・Enter・Tab をアプリへそのまま通す（v0.24、
                // 本人の決定）。表計算で反射的に押しても鍵盤が閉じないことが要で、
                // 閉じる操作は Esc（と Ctrl+G）と見出しの「閉じる」ボタンに一本化
                return false
            }
            if key == "\t" { return true }   // DK 以外では Tab は従来どおり無反応
            closeSpecial(client: client)
            return true
        default:
            if specialKind == "dk", idx == 0 {
                // DK テンキー面の動作マス（v0.24）：E＝Enter、T＝BS、Y＝Tab。
                // 文字として入れるのではなく、キーイベントを送ってアプリに
                // 処理させる。送ったイベントは handleSpecialKey に戻ってくるが、
                // 上の素通し規則でそのままアプリへ届くので、鍵盤は開いたままになる
                switch key {
                case "e": postKeyEvent(36); return true
                case "t": postKeyEvent(51); return true
                case "y": postKeyEvent(48); return true
                default: break
                }
            }
            if specialKind == "dk", key.count == 1, key.first?.isNumber == true {
                // DK 表示中は最上段の数字キーでもその数字がそのまま入る（v0.24）。
                // Numbers で数字キーを押すと鍵盤が消える症状への対策も兼ねる。
                // 調から読みを引き継いでいる時は、読みごと確定する（v0.30）
                var digit = key
                if let base = specialBaseReading {
                    digit = base + digit
                    specialBaseReading = nil
                    engine.reset()   // 読みは確定済み。エンジン側も空にする
                }
                client.insertText(digit as NSString,
                                  replacementRange: NSRange(location: NSNotFound, length: 0))
                return true
            }
            let order = specialKeyOrders.indices.contains(idx) ? specialKeyOrders[idx] : keyOrder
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
                    client.insertText(s as NSString,
                                      replacementRange: NSRange(location: NSNotFound, length: 0))
                    if !specialStaysOpen(kind: specialKind, face: idx),
                       !UserDefaults.standard.bool(forKey: "specialKeepOpen") {
                        closeSpecial(client: client)
                    }
                    return true
                }
            }
            if key.count == 1 { return true }
            return false
        }
    }

    /// キーイベントを合成して前面のアプリへ送る（DK の動作マス用、v0.24）。
    /// キーコードは BS＝51、Enter＝36、Tab＝48
    private func postKeyEvent(_ keyCode: CGKeyCode) {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            if let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) {
                event.post(tap: .cghidEventTap)
            }
        }
    }

    /// キー文字→表示文字列の表を、keyOrder の位置順のセル配列に変換する
    private static func cells(from layout: [Character: String], keyOrder: [Character]) -> [String] {
        keyOrder.map { layout[$0] ?? "" }
    }

    // FJ：括弧。全段で開きと閉じを左右対称に（本人の指定：F=「 J=」 G=『 H=』 D=（ K=））
    private static let bracketLayout: [Character: String] = [
        "q": "«", "w": "【", "e": "〈", "r": "《", "t": "｢", "y": "｣", "u": "》", "i": "〉", "o": "】", "p": "»",
        "a": "〔", "s": "［", "d": "（", "f": "「", "g": "『", "h": "』", "j": "」", "k": "）", "l": "］", ";": "〕",
        "z": "(", "x": "[", "c": "{", "v": "“", "b": "‘", "n": "’", "m": "”", ",": "}", ".": "]", "/": ")",
    ]

    // FJ 2面：罫線（2026-11-29 本人の指定）。左5列＝細線、右5列＝太線で中央で
    // 線対称にし、横一線は中指ホーム F＝─（細）／J＝━（太）に置く。
    // 上段は上向きの形、中段は横線・縦線・十字、下段は下向きの形。
    // 二重線は太・細の区別がないので同じ字を左右に置いた
    private static let keisenLayout: [Character: String] = [
        "q": "┌", "w": "┬", "e": "┐", "r": "╔", "t": "╦", "y": "╦", "u": "╗", "i": "┏", "o": "┳", "p": "┓",
        "a": "├", "s": "┤", "d": "┼", "f": "─", "g": "│", "h": "┃", "j": "━", "k": "╋", "l": "┣", ";": "┫",
        "z": "└", "x": "┴", "c": "┘", "v": "╚", "b": "╩", "n": "╩", "m": "╝", ",": "┗", ".": "┻", "/": "┛",
    ]

    // JF：記号（2026-11-28 本人の指定どおりの配置）。
    // 1面＝単位・繰り返し記号・数学記号、2面＝図形と矢印。
    // 3面＝音楽・キー記号（v0.30、スタック7）：本人が欲しいものをその都度
    // 足していく「生きた面」。上段＝音楽、中段＝修飾キー、下段＝編集・
    // 移動キー（2026-12-04 本人指定の並び）。/ は空き（注文が付いたら
    // ここから埋める）。入るのはキー記号の文字そのもので、キーの動作では
    // ない（⌫ を選んでも文字として入る）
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

    // DK：数字（v0.21 で 5 面構成、v0.23 で先頭にテンキーを足して 6 面構成）。
    // 1面：テンキー（v0.23 で新設、v0.24 で形が確定）。数字は使用頻度の高い
    //   1・2・3 をホーム段（J・K・L）へ置く回転配置（本人の指定 2026-12-01）：
    //   上段 U・I・O＝4・5・6、下段 M・,・.＝7・8・9、N＝0、;＝△ は不変。
    //   E＝Enter・T＝BS・Y＝Tab は「動作マス」で、表の文字列は表示専用
    //   （handleSpecialKey が文字として入れる前にキーイベントへ変換する）。
    //   F＝-（マイナス）、R＝、（読点）、G＝#（# は G の1か所だけ）、
    //   D＝全角空白は不変。
    //   v0.29 で話数まわりの参照用に文字を追加（本人の指定）：H＝番（番外編）、
    //   W＝前、S＝後、X＝中（中は低頻度なのでホームに置かない）、
    //   A＝p.、Q＝小冊子（表示は「小」、tenkeyLabelOverrides で差し替え。
    //   D の表示も「空白」に差し替える）
    // 2面：ホーム段にアラビア数字（左手は 0、右手は 1 を中心に広げる）、
    //   上段に同じ数字の列の漢数字、下段は位取り（垓・京・兆・億・万・円・十・百・千・．）
    // 3面：大字。ホーム段は 2 面目と同じ並びの大字、上段は拾・佰・仟・萬・圓・金・銭・分・第・也、
    //   下段は 2 面目と揃えた 垓・京・兆・億 と、割・厘・毛・糸（B・N は空き）
    // 4面：丸付き数字。数字の列を 2 面目に揃え、ホーム段＝1〜10、上段＝+10、下段＝+20
    // 5面：ローマ数字。ホーム段＝大文字 1〜10、上段＝同じ列の小文字、下段の左に Ⅺ・Ⅻ・ⅺ・ⅻ
    // 6面：括弧数字。ホーム段＝1〜10、上段＝同じ列の +10
    /// DK テンキー面の表示ラベルの差し替え（v0.29）。入れる文字列と表示を
    /// 分けたいマスだけ書く：Q は「小冊子」を入れるが表示は「小」、
    /// D は全角空白を入れるが表示は「空白」（空白そのままでは見えないため）
    private static let tenkeyLabelOverrides: [Character: String] = ["q": "小", "d": "空白"]

    private static let numberLayouts: [[Character: String]] = [
        [
            "q": "小冊子", "w": "前", "r": "、", "e": "Enter", "t": "BS", "y": "Tab",
            "u": "4", "i": "5", "o": "6",
            "a": "p.", "s": "後", "d": "　", "f": "-", "g": "#", "h": "番",
            "j": "1", "k": "2", "l": "3", ";": "△",
            "x": "中", "n": "0", "m": "7", ",": "8", ".": "9",
        ],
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

    // KD 1面：ギリシア文字。DK 1面目の数字の位置に α からアルファベット順に割り当てる
    // 「数字方式」（本人の決定）。下段だけ特例で ψ=C、ω=V（υ・φ・χ は数字の列位置のまま）
    private static let greekLayout: [Character: String] = [
        "q": "ς", "w": "σ", "e": "τ", "r": "π", "t": "ρ", "y": "ν", "u": "μ", "i": "λ", "o": "ξ", "p": "ο",
        "a": "ι", "s": "θ", "d": "κ", "f": "ζ", "g": "η", "h": "γ", "j": "β", "k": "α", "l": "δ", ";": "ε",
        "c": "ψ", "v": "ω", "n": "χ", "m": "φ", ",": "υ",
    ]

    // KD 2面：キリル文字。アルファベット順にホーム段から並べる（B案、本人の採用）。
    // 33 文字で 30 マスに収まらない э・ю・я は数字段の 1・2・3 に置く（4段目として表示される）
    private static let cyrillicLayout: [Character: String] = [
        "q": "й", "w": "к", "e": "л", "r": "м", "t": "н", "y": "о", "u": "п", "i": "р", "o": "с", "p": "т",
        "a": "а", "s": "б", "d": "в", "f": "г", "g": "д", "h": "е", "j": "ё", "k": "ж", "l": "з", ";": "и",
        "z": "у", "x": "ф", "c": "х", "v": "ц", "b": "ч", "n": "ш", "m": "щ", ",": "ъ", ".": "ы", "/": "ь",
        "1": "э", "2": "ю", "3": "я",
    ]

    // KF：顔文字（v0.23）。配置は本人の常用7件をホーム段に集めた素案 v3 で確定
    // （2026-11-29）。4面構成：1面＝常用、2面＝喜・基本、3面＝悲・謝・困、4面＝驚・怒・照。
    // FJ／JF と同じく、選んだら閉じる。長い顔文字は FaceWindow 側で自動縮小表示する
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
            "q": "Σ(゜д゜)", "w": "(゜д゜)", "e": "(；゜Д゜)", "r": "(゜ロ゜)", "t": "((；゜Д゜))", "y": "(゜д゜;)", "u": "(゜▽゜)", "i": "(゜∀゜)", "o": "(゜Д゜)", "p": "(；゜ロ゜)",
            "a": "(｀Д´)", "s": "(＃´Д｀)", "d": "(｀ε´)", "f": "(｀・ω・´)", "g": "(￣ー￣)", "h": "(￣▽￣)", "j": "(；一_一)", "k": "(・_・)", "l": "(￣ω￣)", ";": "(ー_ー)",
            "z": "( ˘ω˘ )", "x": "(*ノωノ)", "c": "(//▽//)", "v": "(´///｀)", "b": "(♥ω♥*)", "n": "(´▽`*)", "m": "(・ω・)ノ", ",": "(´・ω・)ノ", ".": "(＾ω＾)ノ", "/": "(´∀｀)ノ",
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
        // Dropbox 側のログへ残す（X の検索欄のような取れない場面の特定用）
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
                  self.faceIndex != nil, !self.panelAnchorIsReal else { return }
            let q = self.queryCaretRect(client: client)
            if q.source == "attributes" || q.source == "firstRect" {
                self.panelAnchorRect = q.rect
                self.panelAnchorIsReal = true
                self.showFace(client: client)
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

    /// キャレット診断ログ（v0.24）。Muse が読めるよう、Dropbox の Gifu
    /// フォルダへ keylog-<マシン名>.txt として出す（Dropbox フォルダが
    /// 無い環境では従来の Application Support へ）。オプションに寄らず常時。
    /// 記録はアプリ名と矩形だけで、打ったキーの内容は含めない。
    /// 肥大化防止に、書くたびにサイズを見て、約1MBを超えていたら後半を残して切り詰める
    private static func caretDiagLog(_ text: String) {
        let fm = FileManager.default
        let machine = ProcessInfo.processInfo.hostName
            .replacingOccurrences(of: ".local", with: "")
        let dropboxDir = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/CloudStorage/Dropbox/Gifu")
        let dir = fm.fileExists(atPath: dropboxDir.path) ? dropboxDir
            : fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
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

    private func refreshComposing(client: IMKTextInput) {
        let text: String
        if let base = pendingBaseReading {
            // スペース前の絞り込み指定中は「基底読み:絞り込み…」の形で見せる
            text = readingDisplay(base: base)
        } else {
            let p = parsed
            text = p.kana + p.rest
        }
        client.setMarkedText(text as NSString,
                             selectionRange: NSRange(location: text.count, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        updateShirabePanel(client: client)
    }

    /// 調の鍵盤パネル（オプション shirabePanel、v0.28。本人の希望）。
    /// 調で入力中、いまの状態で各キーを押したら何が出るかを仮想鍵盤に
    /// 出す（保留中の子音が未確定文字列に出ない問題への受け皿）。
    /// 面（漢字・特殊鍵盤）が出ている間はそちらに譲る
    private func updateShirabePanel(client: IMKTextInput) {
        guard faceIndex == nil else { return }
        // v0.29（スタック1）：入力が空でも S0 の鍵盤を出しておくため、
        // hasInput は条件にしない。オンの間は調が有効な間ずっと出す
        guard UserDefaults.standard.bool(forKey: "shirabePanel"),
              let shirabe = engine as? ShirabeEngine,
              !alphabetMode, pendingBaseReading == nil
        else {
            faceWindow.hide()
            return
        }
        let info = shirabe.panelInfo()
        faceWindow.showsCloseButton = false
        faceWindow.show(reading: info.title, faceIndex: 0, totalFaces: 1,
                        cells: info.cells, keyOrder: keyOrder, variants: Self.variants,
                        caretRect: panelAnchorRect ?? fallbackCaretRect(),
                        cellStyles: info.styles)
    }

    private func commit(client: IMKTextInput, text: String) {
        panelAnchorRect = nil
        panelAnchorIsReal = false
        panelSession += 1
        faceWindow.hide()
        if !text.isEmpty {
            client.insertText(text as NSString,
                              replacementRange: NSRange(location: NSNotFound, length: 0))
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
        // 調の鍵盤パネルを常時表示にしている時は、確定後も S0 の鍵盤を
        // 出し直す（v0.29、スタック1）
        updateShirabePanel(client: client)
    }

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        syncEngineKind()
        if let client = sender as? IMKTextInput {
            // 切り替え直後の種取り（v0.32）：変換が始まる前なら、変換中は
            // (0,0) を返すアプリでもキャレットが取れることがある（IME
            // 切替アイコンが正しい位置に出る、という本人の観察から）。
            // 取れた時だけ種として控え、変換中の予備に使う
            if let hit = probeCaretRect(client: client, phase: "activate") {
                seedCaretRect = hit.rect
                seedCaretDate = Date()
                seedCaretBundle = client.bundleIdentifier()
            }
            // 調の鍵盤パネルを常時表示にしている時は、入力先が有効になった
            // 時点で S0 の鍵盤を出しておく（v0.29、スタック1）
            updateShirabePanel(client: client)
        }
    }

    override func deactivateServer(_ sender: Any!) {
        // 英字モードは文書をまたいで持ち越さない（本人の AquaSKK 設定
        // 「入力モードを文書毎に保持＝オフ」と同じ扱い）
        alphabetMode = false
        restoreEngineAfterExcursion()
        panelAnchorRect = nil
        panelAnchorIsReal = false
        panelSession += 1
        seedCaretRect = nil
        seedCaretDate = nil
        seedCaretBundle = nil
        faceWindow.hide()
        super.deactivateServer(sender)
    }
}
