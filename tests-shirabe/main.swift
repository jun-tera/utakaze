import Foundation

// 調エンジン（ShirabeEngine）の状態遷移テスト。
// KanaEngine.swift＋ShirabeEngine.swift（＋壊れていない確認用に
// Romaji.swift／RomajiEngine.swift）と一緒に swiftc でコンパイルして実行する。
//
// キーは macOS の仮想キーコード（ANSI）で与える：
//   母音 F=3（あ） R=15（い） E=14（う） T=17（え） G=5（お）
//   左手 A=0（っ） S=1（ん） B=11（ー） C=8（ゃ） V=9（ゅ） W=13（ょ）
//   ◇左 D=2、◇右 K=40、拡張 Q=12 Z=6 X=7
//   子音 H=4（か） O=31（が） M=46（さ） Y=16（ざ） J=38（た） N=45（だ）
//        U=32（な） I=34（は） /=44（ば） P=35（ぱ） ,=43（ま） .=47（や）
//        L=37（ら） ;=41（わ）

let F: UInt16 = 3, R: UInt16 = 15, E: UInt16 = 14, T: UInt16 = 17, G: UInt16 = 5
let A: UInt16 = 0, S: UInt16 = 1, B: UInt16 = 11, C: UInt16 = 8, V: UInt16 = 9, W: UInt16 = 13
let D: UInt16 = 2, K: UInt16 = 40
let Q: UInt16 = 12, Z: UInt16 = 6, X: UInt16 = 7
let H: UInt16 = 4, O: UInt16 = 31, M: UInt16 = 46, Y: UInt16 = 16, J: UInt16 = 38
let N: UInt16 = 45, U: UInt16 = 32, I: UInt16 = 34, SL: UInt16 = 44, P: UInt16 = 35
let CM: UInt16 = 43, DT: UInt16 = 47, L: UInt16 = 37, SM: UInt16 = 41

var total = 0
var failures = 0

func check(_ name: String, _ cond: Bool, _ detail: String = "") {
    total += 1
    if !cond {
        failures += 1
        print("FAIL: \(name) \(detail)")
    }
}

/// 打鍵列を新しいエンジンに与え、（読み，指示列）を返す
func run(_ keys: [UInt16]) -> (String, [EngineInstruction]) {
    var engine = ShirabeEngine()
    var instructions: [EngineInstruction] = []
    for code in keys {
        instructions += engine.keyDown(EngineKey(char: "", shift: false, keyCode: code))
    }
    return (engine.reading.kana, instructions)
}

func expect(_ name: String, _ keys: [UInt16], _ kana: String,
            _ instructions: [EngineInstruction] = []) {
    let (got, ins) = run(keys)
    check(name, got == kana && ins == instructions,
          "expected (\(kana), \(instructions)) got (\(got), \(ins))")
}

// 1. 「コンピュータ」の打鍵列（H・G／S／P・R／V／B／J・F）
expect("コンピュータ", [H, G, S, P, R, V, B, J, F], "こんぴゅーた")

// 2. 通常の音節（代表）
expect("か行5段", [H, F, H, R, H, E, H, T, H, G], "かきくけこ")
expect("し", [M, R], "し")
expect("ち・つ", [J, R, J, E], "ちつ")
expect("ぬ", [U, E], "ぬ")
expect("ふ", [I, E], "ふ")
expect("む", [CM, E], "む")
expect("ゆ", [DT, E], "ゆ")
expect("り", [L, R], "り")
expect("を", [SM, G], "を")
expect("ご", [O, G], "ご")
expect("じ", [Y, R], "じ")
expect("づ", [N, E], "づ")
expect("ぶ", [SL, E], "ぶ")
expect("ぴ", [P, R], "ぴ")

// 3. ゐ・ゑ・ゔ（わ行の並び）
expect("ゐ", [SM, R], "ゐ")
expect("ゑ", [SM, T], "ゑ")
expect("ゔ", [SM, E], "ゔ")

// 4. 拗音
expect("ちゅ", [J, V], "ちゅ")
expect("きゃ", [H, C], "きゃ")
expect("ぎょ", [O, W], "ぎょ")
expect("しゅ", [M, V], "しゅ")

// 5. や行・わ行＋ゃゅょ → 共通原則で単独化
expect("や＋ゃ", [DT, C], "ゃ")
expect("わ＋ゅ", [SM, V], "ゅ")

// 6. や行＋い／え（欠け段）→ 共通原則で母音単独
expect("や＋い", [DT, R], "い")
expect("や＋え", [DT, T], "え")

// 7. 小書き母音（◇左→母音）
expect("ぁ", [D, F], "ぁ")
expect("ぃ", [D, R], "ぃ")
expect("ぅ", [D, E], "ぅ")
expect("ぇ・ぉ", [D, T, D, G], "ぇぉ")

// 8. S4（子音＋◇左→母音）
expect("てぃ", [J, D, R], "てぃ")
expect("ふぁ", [I, D, F], "ふぁ")
expect("くぇ", [H, D, T], "くぇ")
expect("うぁ（わ行S4）", [SM, D, F], "うぁ")
expect("いぇ（や行S4）", [DT, D, T], "いぇ")
expect("か行S4う段はなし→無出力でS0", [H, D, E, F], "あ")

// 9. S6（特殊かな面）
expect("ゕ", [D, H, F], "ゕ")
expect("ゖ", [D, H, T], "ゖ")
expect("ヷ", [D, SM, F], "ヷ")
expect("ヸ", [D, SM, R], "ヸ")
expect("ヹ", [D, SM, T], "ヹ")
expect("ヺ", [D, SM, G], "ヺ")
expect("か行S6い段はなし→無出力でS0", [D, H, R, F], "あ")
expect("さ行S6は全段なし", [D, M, F, F], "あ")

// 10. S3 句読点の面（v0.32、スタック10：5つとも選んだら確定指示）
expect("、", [K, F], "、", [.commit])
expect("。", [K, G], "。", [.commit])
expect("・", [K, R], "・", [.commit])
expect("…", [K, T], "…", [.commit])
expect("〜", [K, B], "〜", [.commit])
expect("S3の面にない左手キー（っ）", [K, A], "っ")
expect("S3の面にない母音（う）", [K, E], "う")
expect("読みの途中で句読点→読みごと確定指示", [H, F, K, G], "か。", [.commit])
expect("句読点の後はS0（続きはエンジン側に残る）", [K, F, F], "、あ", [.commit])

// 11. シフト対シーケンス
expect("◇左→◇左＝BS指示", [D, D], "", [.backspace])
expect("◇右→◇右＝Enter指示", [K, K], "", [.enter])
expect("◇右→◇左＝取消指示", [K, D], "", [.cancel])
expect("◇左→◇右＝モード移行指示", [D, K], "", [.switchToRomaji])
expect("S4経由の◇左＝BS指示", [H, D, D], "", [.backspace])
expect("S4経由の◇右＝モード移行（子音だけ解除）", [H, D, K, F], "あ", [.switchToRomaji])
expect("S6中の◇右→◇左＝取消優先", [D, H, K, D], "", [.cancel])
expect("BS指示の後はS0", [D, D, F], "あ", [.backspace])

// 12. 子音保留中の◇右（保留破棄＋S3）
expect("子音保留＋◇右→S3", [H, K, F], "、", [.commit])

// 13. 無効な継続（共通原則）と子音の置き換え
expect("S1＋っ", [H, A], "っ")
expect("S1＋ー", [H, B], "ー")
expect("S1で子音置換", [H, J, F], "た")
expect("S2＋っ", [D, A], "っ")
expect("S3＋子音→S1", [K, H, F], "か")
expect("S4＋子音", [H, D, J, F], "た")
expect("S4＋ゅ", [H, D, V], "ゅ")
expect("S6＋っ", [D, H, A], "っ")
expect("S6＋子音", [D, H, J, F], "た")

// 14. 拡張キー Q は何もしない（状態も変えない）。Z・X は v0.30 で
//     特殊鍵盤の入口になった（詳しくは 21）
expect("拡張キーで保留が落ちない", [H, Q, F], "か")
expect("拡張キー単独", [Q], "")
expect("S2でも Q は無効", [D, Q, F], "ぁ")

// 15. reset／hasInput／rest
do {
    var e = ShirabeEngine()
    check("初期は hasInput=false", !e.hasInput)
    _ = e.keyDown(EngineKey(char: "", shift: false, keyCode: H))
    check("子音保留中は hasInput=true", e.hasInput)
    check("子音保留中は reading が空", e.reading.kana == "" && e.reading.rest == "")
    _ = e.keyDown(EngineKey(char: "", shift: false, keyCode: F))
    check("確定後は hasInput=true", e.hasInput && e.reading.kana == "か")
    e.reset()
    check("reset で空に戻る", !e.hasInput && e.reading.kana == "")
    _ = e.keyDown(EngineKey(char: "", shift: false, keyCode: F))
    check("reset 後は S0（あ）", e.reading.kana == "あ")
}

// 16. backspace()：保留の取消が先、次に読みの1単位
do {
    var e = ShirabeEngine()
    _ = e.keyDown(EngineKey(char: "", shift: false, keyCode: H))
    e.backspace()
    _ = e.keyDown(EngineKey(char: "", shift: false, keyCode: F))
    check("backspace で子音保留が消える", e.reading.kana == "あ")

    var e2 = ShirabeEngine()
    _ = e2.keyDown(EngineKey(char: "", shift: false, keyCode: J))
    _ = e2.keyDown(EngineKey(char: "", shift: false, keyCode: D))
    _ = e2.keyDown(EngineKey(char: "", shift: false, keyCode: R))
    check("てぃ が入る", e2.reading.kana == "てぃ")
    e2.backspace()
    check("backspace は1単位（てぃ）ごと消える", e2.reading.kana == "")
}

// 17. sealReading／sealPendingN
do {
    var e = ShirabeEngine()
    _ = e.keyDown(EngineKey(char: "", shift: false, keyCode: H))
    _ = e.keyDown(EngineKey(char: "", shift: false, keyCode: F))
    e.sealPendingN()
    check("sealPendingN は調では無動作", e.reading.kana == "か")
    e.sealReading(appending: "っ")
    check("sealReading で末尾に足す", e.reading.kana == "かっ")
}

// 18. keyUp は何もしない
do {
    var e = ShirabeEngine()
    _ = e.keyDown(EngineKey(char: "", shift: false, keyCode: H))
    let ins = e.keyUp(EngineKey(char: "", shift: false, keyCode: H))
    _ = e.keyDown(EngineKey(char: "", shift: false, keyCode: F))
    check("keyUp は無動作", ins.isEmpty && e.reading.kana == "か")
}

// 19. RomajiEngine が従来どおり動く（口の改修で壊れていないこと）
do {
    var e = RomajiEngine()
    _ = e.keyDown(EngineKey(char: "k", shift: false))
    _ = e.keyDown(EngineKey(char: "a", shift: false))
    check("RomajiEngine: ka→か", e.reading.kana == "か")
    var e2 = RomajiEngine()
    for ch in "fj" { _ = e2.keyDown(EngineKey(char: String(ch), shift: false)) }
    check("RomajiEngine: sealedKana/pendingInput", e2.sealedKana == "" && e2.pendingInput == "fj")
}

// 20. 鍵盤パネル（panelInfo、v0.28）。セルの並びは keyOrder 順：
//     q w e r t y u i o p / a s d f g h j k l ; / z x c v b n m , . /
//     F は15番目（index 14）、R は4番目（index 3）、D は13番目（index 12）
do {
    var e = ShirabeEngine()
    var info = e.panelInfo()
    check("パネル S0: 件数と見出し", info.cells.count == 30 && info.title == "調",
          "got \(info.cells.count), \(info.title)")
    check("パネル S0: F=あ・H=か行・D=◇左", info.cells[13] == "あ" && info.cells[15] == "か行" && info.cells[12] == "◇左",
          "got F=\(info.cells[13]) H=\(info.cells[15]) D=\(info.cells[12])")
    _ = e.keyDown(EngineKey(char: "", shift: false, keyCode: H))
    info = e.panelInfo()
    check("パネル S1か行: 見出しと母音", info.title == "調：か行" && info.cells[13] == "か" && info.cells[3] == "き",
          "got \(info.title) F=\(info.cells[13]) R=\(info.cells[3])")
    check("パネル S1か行: V=きゅ", info.cells[23] == "きゅ", "got \(info.cells[23])")
    var e2 = ShirabeEngine()
    _ = e2.keyDown(EngineKey(char: "", shift: false, keyCode: D))
    let info2 = e2.panelInfo()
    check("パネル S2: 見出しと小書き・BS", info2.title == "調：◇左" && info2.cells[13] == "ぁ" && info2.cells[12] == "BS",
          "got \(info2.title) F=\(info2.cells[13]) D=\(info2.cells[12])")
    var e3 = ShirabeEngine()
    _ = e3.keyDown(EngineKey(char: "", shift: false, keyCode: J))
    _ = e3.keyDown(EngineKey(char: "", shift: false, keyCode: D))
    let info3 = e3.panelInfo()
    check("パネル S4た行: てぃ", info3.title == "調：た行＋◇左" && info3.cells[3] == "てぃ",
          "got \(info3.title) R=\(info3.cells[3])")
}

// 21. Z・X＝特殊鍵盤の入口（v0.30、スタック6。engine-spec「拡張キー Z・X」節）
expect("Z単独＝fj", [Z], "", [.openSpecial("fj")])
expect("X単独＝dk", [X], "", [.openSpecial("dk")])
expect("◇右→Z＝jf（句読点より優先）", [K, Z], "", [.openSpecial("jf")])
expect("◇右→X＝kd", [K, X], "", [.openSpecial("kd")])
expect("S1で Z：子音だけ解除し読みは引き継ぐ", [H, F, J, Z], "か", [.openSpecial("fj")])
expect("S2で X：◇左を破棄して dk", [D, X], "", [.openSpecial("dk")])
expect("S4で Z：子音だけ解除して fj", [H, D, Z], "", [.openSpecial("fj")])
expect("S6で X：子音だけ解除して dk", [D, H, X], "", [.openSpecial("dk")])
expect("開いた後は S0", [Z, F], "あ", [.openSpecial("fj")])

/// Shift 付きの打鍵列を新しいエンジンに与え、（読み，指示列）を返す
func runShift(_ keys: [(UInt16, Bool)]) -> (String, [EngineInstruction]) {
    var engine = ShirabeEngine()
    var instructions: [EngineInstruction] = []
    for (code, shift) in keys {
        instructions += engine.keyDown(EngineKey(char: "", shift: shift, keyCode: code))
    }
    return (engine.reading.kana, instructions)
}

func expectShift(_ name: String, _ keys: [(UInt16, Bool)], _ kana: String,
                 _ instructions: [EngineInstruction] = []) {
    let (got, ins) = runShift(keys)
    check(name, got == kana && ins == instructions,
          "expected (\(kana), \(instructions)) got (\(got), \(ins))")
}

expectShift("物理Shift＋Z＝kf", [(Z, true)], "", [.openSpecial("kf")])
expectShift("S1＋物理Shift＋Z＝kf（読みは引き継ぐ）",
            [(H, false), (F, false), (J, false), (Z, true)], "か", [.openSpecial("kf")])
expectShift("物理Shift＋X は X として扱う", [(X, true)], "", [.openSpecial("dk")])

// 22. パネルの色分け分類と Z・X のラベル（v0.30、スタック4・6）。
//     セルの並びは 20 と同じ keyOrder 順
do {
    var e = ShirabeEngine()
    var info = e.panelInfo()
    check("パネル S0: 色（母音・清音・濁音・ぱ行）",
          info.styles[13] == .vowel && info.styles[15] == .seion
            && info.styles[8] == .dakuon && info.styles[9] == .paon,
          "got F=\(info.styles[13]) H=\(info.styles[15]) O=\(info.styles[8]) P=\(info.styles[9])")
    check("パネル S0: 色（シフト・拗音・独立・拡張）",
          info.styles[12] == .shift && info.styles[17] == .shift
            && info.styles[1] == .yoon && info.styles[10] == .independent
            && info.styles[20] == .extKey && info.styles[0] == .extKey,
          "got D=\(info.styles[12]) K=\(info.styles[17]) W=\(info.styles[1]) A=\(info.styles[10]) Z=\(info.styles[20]) Q=\(info.styles[0])")
    check("パネル S0: Z=FJ・X=DK・Q=表示",
          info.cells[20] == "FJ" && info.cells[21] == "DK" && info.cells[0] == "表示",
          "got Z=\(info.cells[20]) X=\(info.cells[21]) Q=\(info.cells[0])")
    _ = e.keyDown(EngineKey(char: "", shift: false, keyCode: H))
    info = e.panelInfo()
    check("パネル S1か行: 母音キーは行の色（清音）", info.styles[13] == .seion,
          "got \(info.styles[13])")
    var e3 = ShirabeEngine()
    _ = e3.keyDown(EngineKey(char: "", shift: false, keyCode: K))
    let info3 = e3.panelInfo()
    check("パネル S3: Z=JF・X=KD、母音キーは無地",
          info3.cells[20] == "JF" && info3.cells[21] == "KD" && info3.styles[13] == .plain,
          "got Z=\(info3.cells[20]) X=\(info3.cells[21]) F色=\(info3.styles[13])")
}

print("----")
print("total: \(total), failures: \(failures)")
if failures > 0 { exit(1) }
print("ALL PASS")
