import Carbon
import Foundation

// JSON 配列エンジン（JsonLayoutEngine）の単体テスト（配列 JSON の第2段）。
// KanaEngine.swift＋JsonLayoutEngine.swift＋KeyboardKind.swift
// （スタック25で KeyboardKind を共通ファイルへ移した）と一緒に
// swiftc でコンパイルして実行する。
//
// 花配列は同梱の正本（GifuInputMethod/Resources/layouts/hana.json）を、
// TK-Code 形式のケースは同じフォルダの tk-mini.json（テスト用に作った
// 小さい表。実在のコード表ではない）を読み込む。花の元データは
// カタカナだが、読みはエンジンがひらがなへ正規化する（2026-12-21）
// ため、読みの期待値はひらがな、パネル表示の期待値はカタカナになる。
//
// キーは macOS の仮想キーコード（ANSI）で与える。打鍵列の -1 は
// エンジンの backspace() の呼び出しを表す。

var total = 0
var failures = 0

func check(_ name: String, _ cond: Bool, _ detail: String = "") {
    total += 1
    if !cond {
        failures += 1
        print("FAIL: \(name) \(detail)")
    }
}

let here = URL(fileURLWithPath: #file).deletingLastPathComponent()
let hanaURL = here.appendingPathComponent("../GifuInputMethod/Resources/layouts/hana.json").standardizedFileURL
let tkURL = here.appendingPathComponent("tk-mini.json")

func makeEngine(_ url: URL) -> JsonLayoutEngine? {
    guard let layout = KanaLayout.load(url: url) else { return nil }
    return JsonLayoutEngine(layout: layout)
}

func makeEngine(json: String) -> JsonLayoutEngine? {
    guard let layout = KanaLayout.load(data: Data(json.utf8)) else { return nil }
    return JsonLayoutEngine(layout: layout)
}

/// 打鍵列（キーコード。-1 は backspace）を与え、（読み，指示列）を返す
func run(_ engine: inout JsonLayoutEngine, _ seq: [Int]) -> (String, [EngineInstruction]) {
    var instructions: [EngineInstruction] = []
    for t in seq {
        if t < 0 {
            engine.backspace()
        } else {
            instructions += engine.keyDown(EngineKey(char: "", shift: false, keyCode: UInt16(t)))
        }
    }
    return (engine.reading.kana, instructions)
}

func expect(_ name: String, _ engine: inout JsonLayoutEngine, _ seq: [Int],
            _ kana: String, _ instructions: [EngineInstruction] = []) {
    let (got, ins) = run(&engine, seq)
    check(name, got == kana && ins == instructions,
          "expected (\(kana), \(instructions)) got (\(got), \(ins))")
}

// キーコード（花・tk-mini 共通の物理位置）
let Q: Int = 12, W: Int = 13, E: Int = 14, R: Int = 15, T: Int = 17
let Y: Int = 16, U: Int = 32, I: Int = 34, O: Int = 31, P: Int = 35
let BL: Int = 33   // BracketLeft
let A: Int = 0, S: Int = 1, D: Int = 2, F: Int = 3, G: Int = 5
let H: Int = 4, J: Int = 38, K: Int = 40, L: Int = 37
let SM: Int = 41, QU: Int = 39   // Semicolon／Quote
let C: Int = 8, CM: Int = 43, PD: Int = 47, SL: Int = 44
let BS: Int = -1

// MARK: - 花配列（prefix-face、共有シフト面）

func testHana() {
    guard var e = makeEngine(hanaURL) else {
        check("花: 読み込み", false, "hana.json が読めない")
        return
    }
    check("花: 読み込み", e.layout.id == "hana" && e.layout.faces.count == 2)

    e = makeEngine(hanaURL)!
    expect("花 通常面: W=テ→て（読みはひらがな）", &e, [W], "て")
    e = makeEngine(hanaURL)!
    expect("花 通常面: テトコ→てとこ", &e, [W, E, R], "てとこ")
    e = makeEngine(hanaURL)!
    expect("花 通常面: スカキタ→すかきた", &e, [A, S, F, G], "すかきた")
    e = makeEngine(hanaURL)!
    expect("花 通常面: 記号キー（。・、・ロ・リ・ー・メ→。、ろりーめ。ーはそのまま）", &e, [CM, PD, SM, QU, BL, SL],
           "。、ろりー" + "め")

    // クロスシフト（左手キーは右中指 K、右手キーは左中指 D）
    e = makeEngine(hanaURL)!
    expect("花 シフト面: D→U=マ→ま", &e, [D, U], "ま")
    e = makeEngine(hanaURL)!
    expect("花 シフト面: D→J=フ→ふ", &e, [D, J], "ふ")
    e = makeEngine(hanaURL)!
    expect("花 シフト面: D→,=ヲ→を", &e, [D, CM], "を")
    e = makeEngine(hanaURL)!
    expect("花 シフト面: K→F=ヤ→や", &e, [K, F], "や")
    e = makeEngine(hanaURL)!
    expect("花 シフト面: K→W=ケ→け", &e, [K, W], "け")
    e = makeEngine(hanaURL)!
    expect("花 シフト面: K→C=ア→あ", &e, [K, C], "あ")

    // シフトキー自身のシフト面（D のシフト側は K=チ、K のシフト側は D=ュ）
    e = makeEngine(hanaURL)!
    expect("花 シフト面: D→K=チ→ち", &e, [D, K], "ち")
    e = makeEngine(hanaURL)!
    expect("花 シフト面: K→D=ュ→ゅ", &e, [K, D], "ゅ")

    // シフトは1打鍵だけ効く
    e = makeEngine(hanaURL)!
    expect("花 シフト面: 1打鍵だけ（D→U→W=マテ→まて）", &e, [D, U, W], "まて")

    // 濁点キー（通常面の L）
    e = makeEngine(hanaURL)!
    expect("花 濁点: テ→て→で（濁点後もひらがな）", &e, [W, L], "で")
    e = makeEngine(hanaURL)!
    expect("花 濁点: カ→か→が", &e, [S, L], "が")
    e = makeEngine(hanaURL)!
    expect("花 濁点: 濁音化できない字は変わらない（ン→ん）", &e, [H, L], "ん")
    e = makeEngine(hanaURL)!
    expect("花 濁点: 読みが無い時は空振り", &e, [L], "")

    // 半濁点キー（シフト面の G）
    e = makeEngine(hanaURL)!
    expect("花 半濁点: ハ→は→ぱ（半濁点後もひらがな）", &e, [T, D, G], "ぱ")

    // BS（保留の解除→塊を1つ消す）
    e = makeEngine(hanaURL)!
    expect("花 BS: 塊を消す", &e, [W, BS], "")
    e = makeEngine(hanaURL)!
    expect("花 BS: 末尾の塊だけ消す", &e, [W, E, BS], "て")
    e = makeEngine(hanaURL)!
    expect("花 BS: 保留だけ解除する", &e, [D, BS, W], "て")
    e = makeEngine(hanaURL)!
    expect("花 BS: シフト面の塊を消す", &e, [D, U, BS], "")

    // 保留中の状態
    e = makeEngine(hanaURL)!
    _ = run(&e, [D])
    check("花 保留: シフト保留中は hasInput で読みは空", e.hasInput && e.reading.kana == "")

    // replace（絞り込みの基底読みへの復帰などで使う）
    e = makeEngine(hanaURL)!
    e.replace(sealed: "テスト", pending: "")
    expect("花 replace: 読み全体を置いて続けて打てる（replace 分はそのまま、追加分だけ正規化）", &e, [W], "テストて")

    // パネル表示（現在の面の割当から作る）
    e = makeEngine(hanaURL)!
    var info = e.panelInfo()
    check("花 パネル: 通常面（見出し・34セル・W=テ・ろ=エ。ラベルは元のカタカナのまま）",
          info.title == "花配列" && info.cells.count == 34
            && info.cells[2] == "テ" && info.cells[33] == "エ",
          "got title=\(info.title) count=\(info.cells.count)")
    check("花 パネル: 色（D=シフト・L=拡張キー・W=無地）",
          info.styles[14] == .shift && info.styles[20] == .extKey && info.styles[2] == .plain,
          "got D=\(info.styles[14]) L=\(info.styles[20]) W=\(info.styles[2])")
    _ = run(&e, [D])
    info = e.panelInfo()
    check("花 パネル: シフト面（見出し・W=ケ・K=チ。ラベルは元のカタカナのまま）",
          info.title == "花配列：シフト面" && info.cells[2] == "ケ" && info.cells[19] == "チ",
          "got title=\(info.title) W=\(info.cells[2]) K=\(info.cells[19])")
}

// MARK: - TK-Code 形式（キーごとに開く面・確定出力・未割当の既定・ネスト）

func testTK() {
    guard var e = makeEngine(tkURL) else {
        check("TK: 読み込み", false, "tk-mini.json が読めない")
        return
    }
    check("TK: 読み込み", e.layout.id == "tk-mini" && e.layout.faces.count == 4)

    e = makeEngine(tkURL)!
    expect("TK 基本面: あかさえ", &e, [A, S, D, E], "あかさえ")

    // 確定出力：読みに足して読みごと確定する（commit 指示が返る）
    e = makeEngine(tkURL)!
    expect("TK 確定出力: Q→A=漢カ（確定出力のカタカナは正規化されない）", &e, [Q, A], "漢カ", [.commit])
    e = makeEngine(tkURL)!
    expect("TK 確定出力: 前のかなごと確定（か漢カ）", &e, [S, Q, A], "か漢カ", [.commit])

    // 確定した文字は BS で読みに戻らない（モデル側が確定して
    // エンジンを初期化する作法をなぞる）
    e = makeEngine(tkURL)!
    _ = run(&e, [Q, A])
    e.reset()
    e.backspace()
    check("TK 確定出力: 確定後は BS で戻らない", e.reading.kana == "" && !e.hasInput)

    // 面のかな（確定出力でないセル）は読みに足るだけ
    e = makeEngine(tkURL)!
    expect("TK 面のかな: Q→S=き", &e, [Q, S], "き")
    e = makeEngine(tkURL)!
    expect("TK 面のかな: 面は1打鍵だけ（Q→S→A=きあ）", &e, [Q, S, A], "きあ")

    // 未割当キーの既定（設計メモ5節。2026-12-21 の本人決定で面ごとの
    // fallback 指定を廃止し、この既定に一本化）：開いている面に割当が
    // 無ければ、保留を破棄して基本面でそのキーを処理し直す
    e = makeEngine(tkURL)!
    expect("TK 既定: Q→D は基本面で処理し直して さ", &e, [Q, D], "さ")
    check("TK 既定: 処理し直しで保留は解けている", e.panelInfo().title == "TK形式テスト表")
    e = makeEngine(tkURL)!
    expect("TK 既定: 処理し直しの後は基本面が続く（Q→D→A=さあ）", &e, [Q, D, A], "さあ")
    e = makeEngine(tkURL)!
    expect("TK 既定: W→S も基本面で処理し直して か", &e, [W, S], "か")

    // 処理し直しでは基本面の shift 動作もそのまま発火する
    // （Q面で未割当の W → 基本面の W が W面を開く → A で W面2 → A で わ）
    e = makeEngine(tkURL)!
    expect("TK 既定: 処理し直しで shift が発火（Q→W→A→A=わ）", &e, [Q, W, A, A], "わ")

    // ネスト中に未割当キーを押すと、スタック全体を破棄して基本面で
    // 処理し直す（1段だけ戻るのではない。W面には E=ぬ があるので、
    // 1段戻しなら ぬ、全体破棄なら基本面の え になる）
    e = makeEngine(tkURL)!
    expect("TK 既定: ネスト中の未割当はスタック全体を破棄（W→A→E=え）", &e, [W, A, E], "え")

    // ネスト（W面の A が W面2 を開く。3打鍵で「わ」）
    e = makeEngine(tkURL)!
    _ = run(&e, [W])
    check("TK ネスト: 1打鍵目は面を開くだけ", e.hasInput && e.reading.kana == "")
    _ = run(&e, [A])
    check("TK ネスト: 2打鍵目も面を開くだけ", e.hasInput && e.reading.kana == "")
    expect("TK ネスト: 3打鍵目で出る（わ）", &e, [A], "わ")
    e = makeEngine(tkURL)!
    expect("TK ネスト: BS は1段戻る（W→A→BS→A→A=わ）", &e, [W, A, BS, A, A], "わ")

    // 面を開いた直後の BS は保留の解除
    e = makeEngine(tkURL)!
    expect("TK BS: Q→BS→A=あ（確定出力にならない）", &e, [Q, BS, A], "あ")

    // パネル表示（Q面：確定出力のセルが見える）
    e = makeEngine(tkURL)!
    _ = run(&e, [Q])
    let info = e.panelInfo()
    check("TK パネル: Q面のセル（A=漢カ・S=き・未割当は基本面で処理し直される表示）",
          info.title == "TK形式テスト表：Q面"
            && info.cells == ["Q面", "W面", "え", "漢カ", "き", "さ"],
          "got title=\(info.title) cells=\(info.cells)")
}

// MARK: - 読み出力の正規化（カタカナ→ひらがな、2026-12-21）

func testNormalization() {
    // .output だけを正規化し、commit 出力とパネル表示は元データのまま
    // 残ることを、小書き・特殊（ヴヵヶヰヱヲン）と長音符・中点を含めて見る
    let json = """
    {
      "format": "utakaze.kana-layout", "version": 1,
      "id": "kata-test", "name": "カタカナ正規化テスト",
      "keyboard": {"keys": [
        {"id": "A", "row": 2, "col": 0, "keyCode": 0},
        {"id": "S", "row": 2, "col": 1, "keyCode": 1},
        {"id": "D", "row": 2, "col": 2, "keyCode": 2},
        {"id": "E", "row": 2, "col": 3, "keyCode": 14}
      ]},
      "engine": {"type": "prefix-face"},
      "faces": [
        {"id": "base", "name": "基本面", "access": {"type": "direct"}},
        {"id": "qface", "name": "Q面", "access": {"type": "prefix", "key": "D"}}
      ],
      "assign": {
        "base": {
          "A": "ァヴヵヶヰヱヲン・ー",
          "S": {"out": "カタカナ", "commit": true},
          "D": {"action": "shift", "to": "qface"},
          "E": "漢字カ"
        },
        "qface": {
          "A": "キ",
          "S": {"out": "ヴ", "commit": true}
        }
      }
    }
    """
    guard var e = makeEngine(json: json) else {
        check("正規化: 読み込み", false, "インライン JSON が読めない")
        return
    }
    expect("正規化: 小書き・特殊もひらがなに（・ーはそのまま）", &e, [A],
           "ぁゔゕゖゐゑをん・ー")
    e = makeEngine(json: json)!
    expect("正規化: 漢字混じりの出力はカタカナだけ直る", &e, [E], "漢字か")
    e = makeEngine(json: json)!
    expect("正規化: commit 出力は変換されない", &e, [S], "カタカナ", [.commit])
    e = makeEngine(json: json)!
    expect("正規化: シフト面の出力もひらがなに", &e, [D, A], "き")
    e = makeEngine(json: json)!
    expect("正規化: シフト面の commit 出力も変換されない", &e, [D, S], "ヴ", [.commit])
    e = makeEngine(json: json)!
    let info = e.panelInfo()
    check("正規化: パネル表示は元のカタカナのまま",
          info.cells == ["ァヴヵヶヰヱヲン・ー", "カタカナ", "Q面", "漢字カ"],
          "got cells=\(info.cells)")
}

// MARK: - romaji-table 型

func testRomajiTable() {
    let json = """
    {
      "format": "utakaze.kana-layout", "version": 1,
      "id": "mini-romaji", "name": "テスト用ローマ字",
      "keyboard": {"keys": []},
      "engine": {"type": "romaji-table",
                 "rules": {"a": "あ", "ka": "か", "ki": "き", "sa": "さ", "nn": "ん"}},
      "faces": [{"id": "base", "name": "基本面", "access": {"type": "direct"}}],
      "assign": {}
    }
    """
    guard var e = makeEngine(json: json) else {
        check("romaji-table: 読み込み", false, "インライン JSON が読めない")
        return
    }
    func type(_ s: String) -> [EngineInstruction] {
        var ins: [EngineInstruction] = []
        for c in s {
            ins += e.keyDown(EngineKey(char: String(c), shift: false, keyCode: 0))
        }
        return ins
    }
    _ = type("ka")
    check("romaji-table: ka=か", e.reading.kana == "か" && e.reading.rest == "",
          "got \(e.reading)")
    e.reset()
    _ = type("k")
    check("romaji-table: k は保留（rest）", e.reading.kana == "" && e.reading.rest == "k" && e.hasInput,
          "got \(e.reading)")
    _ = type("i")
    check("romaji-table: ki=き", e.reading.kana == "き" && e.reading.rest == "",
          "got \(e.reading)")
    e.reset()
    _ = type("nn")
    check("romaji-table: nn=ん", e.reading.kana == "ん", "got \(e.reading)")
    e.reset()
    _ = type("n")
    e.sealPendingN()
    check("romaji-table: n の保留は sealPendingN で ん", e.reading.kana == "ん",
          "got \(e.reading)")
    e.reset()
    _ = type("aka")
    check("romaji-table: aka=あか", e.reading.kana == "あか", "got \(e.reading)")
    e.backspace()
    check("romaji-table: BS は生入力から消す", e.reading.kana == "あ" && e.reading.rest == "k",
          "got \(e.reading)")
}

// MARK: - 検証で弾くケース

func testValidation() {
    let head = """
    {
      "format": "utakaze.kana-layout", "version": 1, "id": "x", "name": "x",
      "keyboard": {"keys": [{"id": "A", "row": 2, "col": 0, "keyCode": 0}]},
      "engine": {"type": "prefix-face"},
      "faces": [{"id": "base", "name": "基本面", "access": {"type": "direct"}}],
      "assign": {"base": {"A": "あ"}}
    }
    """
    check("検証: 正常な最小形は通る", makeEngine(json: head) != nil)
    check("検証: format が違うと弾く",
          makeEngine(json: head.replacingOccurrences(of: "utakaze.kana-layout", with: "other")) == nil)
    check("検証: version が違うと弾く",
          makeEngine(json: head.replacingOccurrences(of: "\"version\": 1", with: "\"version\": 2")) == nil)
    check("検証: 駆動できない型（chord-face）は弾く",
          makeEngine(json: head.replacingOccurrences(of: "\"prefix-face\"", with: "\"chord-face\"")) == nil)
    check("検証: 位置 ID の重複は弾く",
          makeEngine(json: head.replacingOccurrences(
              of: "{\"id\": \"A\", \"row\": 2, \"col\": 0, \"keyCode\": 0}",
              with: "{\"id\": \"A\", \"row\": 2, \"col\": 0, \"keyCode\": 0}, {\"id\": \"A\", \"row\": 2, \"col\": 1, \"keyCode\": 1}")) == nil)
    check("検証: shift の開き先が無い面だと弾く",
          makeEngine(json: head.replacingOccurrences(
              of: "\"A\": \"あ\"", with: "\"A\": {\"action\": \"shift\", \"to\": \"nope\"}")) == nil)
    check("検証: assign が無い面を指すと弾く",
          makeEngine(json: head.replacingOccurrences(
              of: "\"assign\": {\"base\":", with: "\"assign\": {\"nope\": {\"A\": \"あ\"}, \"base\":")) == nil)
    check("検証: 未知の action は inert として通る（表示のみ）",
          makeEngine(json: head.replacingOccurrences(
              of: "\"A\": \"あ\"", with: "\"A\": {\"action\": \"cursor-left\"}")) != nil)
}

// パネル配線のアクセサ（詩風0.3a で JunpuModel.panelRequest へ接続。
// キー順ラベル・段ごとのキー数・面が開いているかの3点）
func testPanelAccessors() {
    // 花：34キー、段は 1＋11＋11＋11、先頭は円記号キー（JisYen）。
    // パネルラベルはキーボード種別で変わる（詩風0.3e）ため、種別は
    // JIS に固定して見る。JIS のラベルはデータ側の jis 欄から引く
    // （スタック25 第2段）ので、先頭は「￥」、末尾（JisRo）は「ろ」
    var hana = makeEngine(hanaURL)!
    hana.keyboardKindOverride = .jis
    check("パネル: 花の配列名", hana.layoutName == "花配列")
    check("パネル: 花の段ごとのキー数", hana.panelRowCounts == [1, 11, 11, 11],
          "got \(hana.panelRowCounts)")
    check("パネル: 花は34キー", hana.panelKeyOrder.count == 34)
    check("パネル: 花の先頭キーは円記号", hana.panelKeyOrder.first == "￥")
    check("パネル: 花の末尾キーは ろ", hana.panelKeyOrder.last == "ろ")
    check("パネル: 花は面が閉じている", !hana.isFaceOpen)
    // TK-Code（同梱の実物）：40キー、段は 10×4、キー順は40キー配置と一致
    let tkCodeURL = here.appendingPathComponent("../GifuInputMethod/Resources/layouts/tk-code.json").standardizedFileURL
    let tk = makeEngine(tkCodeURL)!
    check("パネル: TK-Code の配列名", tk.layoutName == "TK-Code")
    check("パネル: TK-Code の段ごとのキー数", tk.panelRowCounts == [10, 10, 10, 10],
          "got \(tk.panelRowCounts)")
    check("パネル: TK-Code のキー順", String(tk.panelKeyOrder) == "1234567890qwertyuiopasdfghjkl;zxcvbnm,./",
          "got \(String(tk.panelKeyOrder))")
    check("パネル: TK-Code は面が閉じている", !tk.isFaceOpen)
    // tk-mini：Q で面が開くと isFaceOpen が立つ
    var mini = makeEngine(tkURL)!
    _ = run(&mini, [12])
    check("パネル: tk-mini は Q で面が開く", mini.isFaceOpen)
    check("パネル: tk-mini のキー順", String(mini.panelKeyOrder) == "qweasd")
    check("パネル: tk-mini の段ごとのキー数", mini.panelRowCounts == [3, 3])
}

// ANSI／JIS の種別切り替え（詩風0.3e、スタック24）：花の JIS 専用
// 位置（JisYen／JisRo）は keyCodeAnsi を持ち、ANSI の時だけ
// ＝（24）と \（42）で打てる。JIS の時は 24／42 は位置に解決されない。
// スタック25 の J3 決定で、JIS 側の keyCode（￥＝93、ろ＝94、文献値。
// JIS 実機での確認は未済）を hana.json へ入れたので、JIS では
// 93／94 で位置に解決されるようになった
func testAnsiJisPositions() {
    // 種別の振り分け（KBGetLayoutType の戻り値→KeyboardKind）
    check("種別: ANSI", KeyboardKind.fromLayoutType(OSType(kKeyboardANSI)) == .ansi)
    check("種別: JIS", KeyboardKind.fromLayoutType(OSType(kKeyboardJIS)) == .jis)
    check("種別: ISO", KeyboardKind.fromLayoutType(OSType(kKeyboardISO)) == .iso)
    check("種別: 不明", KeyboardKind.fromLayoutType(0) == .unknown)

    // 位置の解決（KanaLayout.posID）
    let layout = KanaLayout.load(url: hanaURL)!
    check("解決: ANSI の 42 は JisRo", layout.posID(forKeyCode: 42, keyboardKind: .ansi) == "JisRo")
    check("解決: ANSI の 24 は JisYen", layout.posID(forKeyCode: 24, keyboardKind: .ansi) == "JisYen")
    check("解決: JIS の 42 は位置なし", layout.posID(forKeyCode: 42, keyboardKind: .jis) == nil)
    check("解決: JIS の 24 は位置なし", layout.posID(forKeyCode: 24, keyboardKind: .jis) == nil)
    check("解決: ISO の 42 は位置なし", layout.posID(forKeyCode: 42, keyboardKind: .iso) == nil)
    check("解決: ANSI でも通常キーは従来どおり", layout.posID(forKeyCode: 12, keyboardKind: .ansi) == "Q")
    // J3（スタック25）：￥＝93／ろ＝94 は文献値で、JIS 実機未確認
    check("解決: JIS の 93 は JisYen（J3、文献値）", layout.posID(forKeyCode: 93, keyboardKind: .jis) == "JisYen")
    check("解決: JIS の 94 は JisRo（J3、文献値）", layout.posID(forKeyCode: 94, keyboardKind: .jis) == "JisRo")

    // 打鍵（ANSI）：\ と ＝ でエ（読みはひらがなへ正規化されて え）
    var ansi = makeEngine(hanaURL)!
    ansi.keyboardKindOverride = .ansi
    let ansiReading = run(&ansi, [42]).0
    check("ANSI: \\ で え", ansiReading == "え", "got \(ansiReading)")
    var ansi2 = makeEngine(hanaURL)!
    ansi2.keyboardKindOverride = .ansi
    check("ANSI: ＝ で え", run(&ansi2, [24]).0 == "え")
    // シフト面に JisRo の割当は無い（原典どおり空き）。面に無いキーは
    // 保留を破棄して基本面で処理し直すエンジンの既定により、
    // D（シフト）の後の \ も基本面のエになる
    var ansi3 = makeEngine(hanaURL)!
    ansi3.keyboardKindOverride = .ansi
    check("ANSI: シフト後の \\ も え（基本面へ処理し直し）", run(&ansi3, [2, 42]).0 == "え")

    // 打鍵（JIS）：24／42 は何も起こさないが、93／94（J3 の文献値）
    // ではエが打てる
    var jis = makeEngine(hanaURL)!
    jis.keyboardKindOverride = .jis
    check("JIS: 42 は空振り", run(&jis, [42]).0 == "")
    check("JIS: 24 は空振り", run(&jis, [24]).0 == "")
    var jis2 = makeEngine(hanaURL)!
    jis2.keyboardKindOverride = .jis
    check("JIS: 93（￥）で え（J3、文献値）", run(&jis2, [93]).0 == "え")
    var jis3 = makeEngine(hanaURL)!
    jis3.keyboardKindOverride = .jis
    check("JIS: 94（ろ）で え（J3、文献値）", run(&jis3, [94]).0 == "え")

    // JunpuModel の振り分け判定（hasAnsiAssignment）
    check("判定: ANSI では 42 が効く", ansi.hasAnsiAssignment(forKeyCode: 42))
    check("判定: ANSI では 24 が効く", ansi.hasAnsiAssignment(forKeyCode: 24))
    check("判定: ANSI でも通常キーは対象外", !ansi.hasAnsiAssignment(forKeyCode: 12))
    check("判定: JIS では 42 は効かない", !jis.hasAnsiAssignment(forKeyCode: 42))

    // パネルラベル：ANSI では ＝ と \（従来どおり）。JIS ではデータ
    // 側の jis 欄で出し分ける（スタック25 第2段）：先頭（JisYen）は
    // 「￥」、末尾（JisRo）は「ろ」、BracketLeft（並びの12番目）は
    // 「@」、Quote（23番目）は「:」になる。ISO は ansi 欄で受ける
    // （J4 決定の「準拠」の範囲）ので ANSI と同じ並びになる
    let ansiLabels = ansi.panelKeyLabels(keyboardKind: .ansi)
    check("ラベル: ANSI の先頭は ＝", ansiLabels.first == "=")
    check("ラベル: ANSI の末尾は \\", ansiLabels.last == "\\")
    check("ラベル: ANSI の BracketLeft は [", ansiLabels[11] == "[")
    check("ラベル: ANSI の Quote は '", ansiLabels[22] == "'")
    let jisLabels = ansi.panelKeyLabels(keyboardKind: .jis)
    check("ラベル: JIS の先頭は ￥", jisLabels.first == "￥")
    check("ラベル: JIS の末尾は ろ", jisLabels.last == "ろ")
    check("ラベル: JIS の BracketLeft は @", jisLabels[11] == "@")
    check("ラベル: JIS の Quote は :", jisLabels[22] == ":")
    let isoLabels = ansi.panelKeyLabels(keyboardKind: .iso)
    check("ラベル: ISO は ANSI と同じ並び", isoLabels == ansiLabels)

    // 検証：keyCodeAnsi の重複と範囲外は弾く
    let dup = """
    {
      "format": "utakaze.kana-layout", "version": 1, "id": "x", "name": "x",
      "keyboard": {"keys": [{"id": "A", "row": 2, "col": 0, "keyCode": 0, "keyCodeAnsi": 42},
                            {"id": "B", "row": 2, "col": 1, "keyCode": 11, "keyCodeAnsi": 42}]},
      "engine": {"type": "prefix-face"},
      "faces": [{"id": "base", "name": "基本面", "access": {"type": "direct"}}],
      "assign": {"base": {"A": "あ"}}
    }
    """
    check("検証: keyCodeAnsi の重複は弾く", makeEngine(json: dup) == nil)
    let outOfRange = """
    {
      "format": "utakaze.kana-layout", "version": 1, "id": "x", "name": "x",
      "keyboard": {"keys": [{"id": "A", "row": 2, "col": 0, "keyCode": 0, "keyCodeAnsi": 70000}]},
      "engine": {"type": "prefix-face"},
      "faces": [{"id": "base", "name": "基本面", "access": {"type": "direct"}}],
      "assign": {"base": {"A": "あ"}}
    }
    """
    check("検証: keyCodeAnsi の範囲外は弾く", makeEngine(json: outOfRange) == nil)
}

// keyCodeJis と種別ラベルの出し分け（スタック25 第2段）：
/// keyCodeJis は keyCodeAnsi の対で、JIS の時だけ通常の keyCode
/// より優先して引く。パネルラベルはデータ側の ansi／jis 欄を
/// 種別で出し分け、欄の無い位置は従来のキーコード引きへ落とす
func testKeyCodeJis() {
    // B は通常キーコード 11、JIS では 93 でも引ける。C は通常
    // キーコード 93 で、JIS では keyCodeJis の B が優先される
    let head = """
    {
      "format": "utakaze.kana-layout", "version": 1, "id": "jis-test", "name": "jis-test",
      "keyboard": {"keys": [{"id": "A", "row": 2, "col": 0, "keyCode": 0},
                            {"id": "B", "row": 2, "col": 1, "keyCode": 11, "keyCodeJis": 93},
                            {"id": "C", "row": 2, "col": 2, "keyCode": 93}]},
      "engine": {"type": "prefix-face"},
      "faces": [{"id": "base", "name": "基本面", "access": {"type": "direct"}}],
      "assign": {"base": {"A": "あ", "B": "い", "C": "う"}}
    }
    """
    let layout = KanaLayout.load(data: Data(head.utf8))!
    check("解決J: JIS の 93 は keyCodeJis の B", layout.posID(forKeyCode: 93, keyboardKind: .jis) == "B")
    check("解決J: ANSI の 93 は通常の C", layout.posID(forKeyCode: 93, keyboardKind: .ansi) == "C")
    check("解決J: ISO の 93 は通常の C", layout.posID(forKeyCode: 93, keyboardKind: .iso) == "C")
    check("解決J: 不明の 93 は通常の C", layout.posID(forKeyCode: 93, keyboardKind: .unknown) == "C")
    check("解決J: JIS でも通常コード 11 は B", layout.posID(forKeyCode: 11, keyboardKind: .jis) == "B")
    check("解決J: ANSI でも通常コード 11 は B", layout.posID(forKeyCode: 11, keyboardKind: .ansi) == "B")

    // 打鍵：JIS では 93 で B の「い」、ANSI では 93 で C の「う」
    var jisEngine = makeEngine(json: head)!
    jisEngine.keyboardKindOverride = .jis
    check("打鍵J: JIS の 93 で い", run(&jisEngine, [93]).0 == "い")
    var ansiEngine = makeEngine(json: head)!
    ansiEngine.keyboardKindOverride = .ansi
    check("打鍵J: ANSI の 93 で う", run(&ansiEngine, [93]).0 == "う")

    // JunpuModel の振り分け判定（hasJisAssignment）
    check("判定J: JIS では 93 が効く", jisEngine.hasJisAssignment(forKeyCode: 93))
    check("判定J: ANSI では 93 は効かない", !ansiEngine.hasJisAssignment(forKeyCode: 93))
    check("判定J: JIS でも通常キーは対象外", !jisEngine.hasJisAssignment(forKeyCode: 11))

    // 検証：keyCodeJis の重複と範囲外は弾く（keyCodeAnsi と同じ規則）
    let dup = """
    {
      "format": "utakaze.kana-layout", "version": 1, "id": "x", "name": "x",
      "keyboard": {"keys": [{"id": "A", "row": 2, "col": 0, "keyCode": 0, "keyCodeJis": 93},
                            {"id": "B", "row": 2, "col": 1, "keyCode": 11, "keyCodeJis": 93}]},
      "engine": {"type": "prefix-face"},
      "faces": [{"id": "base", "name": "基本面", "access": {"type": "direct"}}],
      "assign": {"base": {"A": "あ"}}
    }
    """
    check("検証J: keyCodeJis の重複は弾く", makeEngine(json: dup) == nil)
    let outOfRange = """
    {
      "format": "utakaze.kana-layout", "version": 1, "id": "x", "name": "x",
      "keyboard": {"keys": [{"id": "A", "row": 2, "col": 0, "keyCode": 0, "keyCodeJis": 70000}]},
      "engine": {"type": "prefix-face"},
      "faces": [{"id": "base", "name": "基本面", "access": {"type": "direct"}}],
      "assign": {"base": {"A": "あ"}}
    }
    """
    check("検証J: keyCodeJis の範囲外は弾く", makeEngine(json: outOfRange) == nil)

    // 種別ラベル：データ側の ansi／jis 欄で出し分ける。英字は
    // 小文字にそろい、欄の無い位置（Z）は従来のキーコード引き
    let labeled = """
    {
      "format": "utakaze.kana-layout", "version": 1, "id": "label-test", "name": "label-test",
      "keyboard": {"keys": [{"id": "Quote", "row": 0, "col": 0, "keyCode": 39, "ansi": "'", "jis": ":"},
                            {"id": "Q", "row": 0, "col": 1, "keyCode": 12, "ansi": "Q", "jis": "Q"},
                            {"id": "Z", "row": 0, "col": 2, "keyCode": 6}]},
      "engine": {"type": "prefix-face"},
      "faces": [{"id": "base", "name": "基本面", "access": {"type": "direct"}}],
      "assign": {"base": {"Quote": "あ", "Q": "い", "Z": "う"}}
    }
    """
    let labelEngine = makeEngine(json: labeled)!
    check("ラベルJ: ANSI は ansi 欄", labelEngine.panelKeyLabels(keyboardKind: .ansi) == ["'", "q", "z"],
          "got \(labelEngine.panelKeyLabels(keyboardKind: .ansi))")
    check("ラベルJ: JIS は jis 欄", labelEngine.panelKeyLabels(keyboardKind: .jis) == [":", "q", "z"],
          "got \(labelEngine.panelKeyLabels(keyboardKind: .jis))")
    check("ラベルJ: ISO は ansi 欄", labelEngine.panelKeyLabels(keyboardKind: .iso) == ["'", "q", "z"])
    check("ラベルJ: 不明は従来のキーコード引き", labelEngine.panelKeyLabels(keyboardKind: .unknown) == ["'", "q", "z"])

    // TK-Code（同梱の実物）：英字・数字・記号とも ansi／jis 欄が
    // 一致するので、JIS でもキー順ラベルは ANSI と同じ並び
    let tkCodeURL = here.appendingPathComponent("../GifuInputMethod/Resources/layouts/tk-code.json").standardizedFileURL
    let tk = makeEngine(tkCodeURL)!
    check("ラベルJ: TK-Code の JIS ラベルは ANSI と同じ",
          String(tk.panelKeyLabels(keyboardKind: .jis)) == "1234567890qwertyuiopasdfghjkl;zxcvbnm,./",
          "got \(String(tk.panelKeyLabels(keyboardKind: .jis)))")
}

testHana()
testTK()
testNormalization()
testRomajiTable()
testValidation()
testPanelAccessors()
testAnsiJisPositions()
testKeyCodeJis()

print("----")
print("total: \(total), failures: \(failures)")
if failures > 0 { exit(1) }
print("ALL PASS")
