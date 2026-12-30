import Carbon
import Foundation

// 純風モデル（JunpuModel）の駆動テスト（第B段、v0.34）。
// 第C段で儘風モデル（MamakazeModel）のケース群も追加した。
// DeterminationModel.swift＋JunpuModel.swift＋MamakazeModel.swift＋
// MamakazeEngine.swift＋MamakazeUserDictionary.swift＋CodeTable.swift＋
// SettingsModel.swift（ガイド面の表示判定を読むため）＋
// KeyboardKind.swift＋SymbolKeys.swift（スタック25）＋
// かな入力部一式＋Dictionary.swift（ComponentFilter の型だけ使う）と
// 一緒に swiftc でコンパイルして実行する。辞書サービスは小さな固定
// データで代用する。

final class StubServices: ModelServices {
    // か の候補（面0：q=蚊 w=鹿 e=蚊…ではなく実物の並びに寄せた最小限）
    let kaEntries: [(Int, String, String)] = [
        (0, "q", "蚊"), (0, "w", "鹿"), (0, "e", "蚊"), (1, "q", "彼"),
    ]
    func entries(for reading: String) -> [(Int, String, String)]? {
        if reading == "か" { return kaEntries }
        return nil
    }
    var allEntries: [(Int, String, String)] { kaEntries }
    func readings(for kanji: String) -> Set<String>? {
        if kanji == "蚊" || kanji == "鹿" || kanji == "彼" { return ["か"] }
        return nil
    }
    func resolveComponent(_ kana: String) -> ComponentFilter? { nil }
    func matches(_ ch: String, filter: ComponentFilter) -> Bool { false }
    let order30: [Character] = Array("qwertyuiopasdfghjkl;zxcvbnm,./")
    func buildFaces(entries: [(Int, String, String)]) -> [[String]] {
        let maxFace = entries.map { $0.0 }.max() ?? 0
        var result = [[String]](repeating: [String](repeating: "", count: order30.count), count: maxFace + 1)
        for (face, key, kanji) in entries {
            if let pos = order30.firstIndex(of: Character(key)) {
                result[face][pos] = kanji
            }
        }
        return result
    }
    var keyOrder: [Character] { order30 }
    var keyOrder30: [Character] { order30 }
    func specialFaces(kind: String) -> (title: String, faces: [[String]], keyOrders: [[Character]])? {
        var cells = [String](repeating: "", count: order30.count)
        cells[0] = "「"
        return ("FJ 括弧", [cells], [order30])
    }
    func fullwidthSymbol(keyCode: UInt16, shift: Bool, char: String) -> String? {
        // 本体（GifuInputController）と同じ流儀：位置ベースを先に引き、
        // 記号位置では文字ベースへ落とさず、記号位置以外だけ文字の
        // 小さい表へ落とす。表は種別で同一のため .ansi で引く
        // （スタック25）
        if let s = SymbolKeys.fullwidth(kind: .ansi, keyCode: keyCode, shift: shift) {
            return s
        }
        if SymbolKeys.isSymbolPosition(keyCode) { return nil }
        let map = [",": "、", ".": "。"]
        return map[char]
    }
    func diagLog(_ text: String) {}
}

var total = 0
var failures = 0
func check(_ name: String, _ cond: Bool, _ detail: String = "") {
    total += 1
    if !cond {
        failures += 1
        print("FAIL: \(name) \(detail)")
    }
}

func key(_ c: String, shift: Bool = false, control: Bool = false, code: UInt16 = 0, raw: String? = nil) -> ModelKey {
    ModelKey(char: c, shift: shift, control: control, keyCode: code,
             rawChars: raw ?? c, rawIgnoringModifiers: c)
}

let services = StubServices()
func freshModel() -> JunpuModel {
    let m = JunpuModel()
    m.services = services
    return m
}

// 1. ローマ字で「か」を打つと未確定表示になる
do {
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    check("k で保留", m.markedText == "k", "got \(String(describing: m.markedText))")
    let r = m.keyDown(key("a", code: 0))
    check("ka で か", m.markedText == "か", "got \(String(describing: m.markedText))")
    check("ka は消費", r.consumed)
    check("ka は挿入なし", r.instructions.isEmpty)
}

// 2. Space で面が開き、見出しは読み、セルに候補が入る
do {
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    let r = m.keyDown(key(" ", code: 49))
    check("space 消費", r.consumed)
    check("面が開く", m.faceRequest != nil)
    check("漢字面の分類は kanji", m.faceRequest?.category == .kanji)
    check("見出しは か", m.faceRequest?.title == "か")
    check("面は2面", m.faceRequest?.totalFaces == 2)
    check("1面目 q は蚊", m.faceRequest?.cells[0][0] == "蚊")
    check("未確定表示は か", m.markedText == "か")
}

// 3. 面でキーを選ぶとその字が確定し、面が閉じる
do {
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    _ = m.keyDown(key(" ", code: 49))
    let r = m.keyDown(key("w", code: 13))
    check("選択で挿入", r.instructions == [.insertText("鹿")], "got \(r.instructions)")
    check("面が閉じる", m.faceRequest == nil)
    check("確定後は未確定に触らない", m.markedText == nil)
}

// 4. 面送り（Space）と面戻し（Shift+Space）
do {
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    _ = m.keyDown(key(" ", code: 49))
    _ = m.keyDown(key(" ", code: 49))
    check("2面目", m.faceRequest?.faceIndex == 1)
    _ = m.keyDown(key(" ", shift: true, code: 49))
    check("Shift+Space で1面目へ戻る", m.faceRequest?.faceIndex == 0)
}

// 5. 面表示中の Esc は面を閉じて読みを未確定に戻す
do {
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    _ = m.keyDown(key(" ", code: 49))
    _ = m.keyDown(key("\u{1B}", code: 53))
    check("Esc で面が閉じる", m.faceRequest == nil)
    check("読みが戻る", m.markedText == "か", "got \(String(describing: m.markedText))")
}

// ※このコピーは公開版（~/utakaze-build）専用の調整版：公開版のローマ字の
// Enter は半角（英字）確定（2026-12-17 本人決定）で、開発版の個人仕様
// （ひらがな確定＋素通し）とは両立しないため、期待値を公開版の仕様に
// 合わせてある。開発ツリー側の正本（~/gifu-build/tests-model）は
// 開発版の期待値のまま

// 6. Enter はローマ字を半角（英字）確定する（公開版の仕様）
do {
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    let r = m.keyDown(key("\r", code: 36))
    check("Enter で ka を半角確定（公開版）", r.instructions == [.insertText("ka")], "got \(r.instructions)")
    check("Enter は消費される（公開版）", r.consumed == true)
}

// 7. Ctrl+J＝ひらがな確定、Ctrl+K＝カタカナ確定
do {
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    let r = m.keyDown(key("j", control: true, code: 38))
    check("Ctrl+J で か", r.instructions == [.insertText("か")] && r.consumed, "got \(r.instructions)")
    let m2 = freshModel()
    _ = m2.keyDown(key("k", code: 40))
    _ = m2.keyDown(key("a", code: 0))
    let r2 = m2.keyDown(key("k", control: true, code: 40))
    check("Ctrl+K で カ", r2.instructions == [.insertText("カ")], "got \(r2.instructions)")
}

// 8. 英数キー（102）＝ひらがな確定、かなキー（104）＝カタカナ確定
do {
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    let r = m.keyDown(key("", code: 102))
    check("英数で か", r.instructions == [.insertText("か")], "got \(r.instructions)")
    let m2 = freshModel()
    _ = m2.keyDown(key("k", code: 40))
    _ = m2.keyDown(key("a", code: 0))
    let r2 = m2.keyDown(key("", code: 104))
    check("かなで カ", r2.instructions == [.insertText("カ")], "got \(r2.instructions)")
}

// 9. 「:」でスペース前の絞り込みが始まる（基底読み＋入力中の表示）
do {
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    _ = m.keyDown(key(":", shift: true, code: 41, raw: ":"))
    check("基底読みの表示", m.markedText == "か:", "got \(String(describing: m.markedText))")
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    check("指定入力中の表示", m.markedText == "か:か", "got \(String(describing: m.markedText))")
    // Space で適用して面を開く（読み「か」を持つ字だけが残る）
    _ = m.keyDown(key(" ", code: 49))
    check("適用後に面が開く", m.faceRequest != nil)
    check("見出しに指定が付く", m.faceRequest?.title == "か:か", "got \(String(describing: m.faceRequest?.title))")
}

// 10. 「/」で部品指定が始まる（解釈できない言葉は適用されない）
do {
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    _ = m.keyDown(key("/", code: 44))
    check("部品指定の表示", m.markedText == "か/", "got \(String(describing: m.markedText))")
}

// 11. 英字モード：Ctrl+L で入り、打った文字がそのまま入り、Esc で抜ける
do {
    let m = freshModel()
    let r0 = m.keyDown(key("l", control: true, code: 37))
    check("Ctrl+L で入る", r0.consumed && r0.instructions.isEmpty)
    let r = m.keyDown(key("a", code: 0))
    check("英字はそのまま挿入", r.instructions == [.insertText("a")], "got \(r.instructions)")
    _ = m.keyDown(key("\u{1B}", code: 53))
    let r2 = m.keyDown(key("k", code: 40))
    check("抜けた後はローマ字入力", r2.instructions.isEmpty && m.markedText == "k",
          "got \(r2.instructions) / \(String(describing: m.markedText))")
}

// 12. 記号は未確定を確定してから全角で入る
do {
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    let r = m.keyDown(key(",", code: 43))
    check("読点", r.instructions == [.insertText("か"), .insertText("、")], "got \(r.instructions)")
}

// 13. flushAsKana（本体の逃げ道用）：抱えた読みを取り出して空になる
do {
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    check("flush で か", m.flushAsKana() == "か")
    check("flush 後は空", m.isIdle && m.markedText == nil)
    check("空なら nil", m.flushAsKana() == nil)
}

// 14. 未確定が無い時の BS と Enter はアプリへ返す
do {
    let m = freshModel()
    check("BS は素通し", m.keyDown(key("\u{7F}", code: 51)).consumed == false)
    check("Enter は素通し", m.keyDown(key("\r", code: 36)).consumed == false)
}

// 15. 面表示中の BS（1面目）は読みの末尾を消して未確定に戻る
do {
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    _ = m.keyDown(key(" ", code: 49))
    _ = m.keyDown(key("\u{7F}", code: 51))
    check("面が閉じる", m.faceRequest == nil)
    check("末尾を消した読み（空）", m.markedText == "", "got \(String(describing: m.markedText))")
}

// MARK: - MamakazeModel のケース（第C段 C2：骨格）
// 中核の単体テスト（tests-mamakaze）がエンジン等価を担い、ここは
// 「ModelKey への写し・即確定・モード遷移・▽の素通り」を見る

func mkey(_ c: String, shift: Bool = false, control: Bool = false, code: UInt16 = 0) -> ModelKey {
    ModelKey(char: c.lowercased(), shift: shift, control: control, keyCode: code,
             rawChars: c, rawIgnoringModifiers: c.lowercased())
}
func freshMamakaze() -> MamakazeModel {
    let m = MamakazeModel(ruleFilePath: "/tmp/tests-model-no-rule.rule",
                          userDictionaryPath: "/tmp/tests-model-user-dict.txt")
    m.services = services
    return m
}
/// 文字列を1字ずつ打って、返ってきた指示を全部つなげて返す
func mtype(_ m: MamakazeModel, _ s: String) -> [ModelInstruction] {
    var all: [ModelInstruction] = []
    for ch in s {
        all += m.keyDown(mkey(String(ch))).instructions
    }
    return all
}

do {
    // 即確定：ka → か が打鍵の場で insertText になる
    let m = freshMamakaze()
    check("儘風：k ではまだ出ない", m.keyDown(mkey("k")).instructions.isEmpty)
    check("儘風：k の未確定表示は k", m.markedText == "k")
    check("儘風：ka で か を即確定", m.keyDown(mkey("a")).instructions == [.insertText("か")])
    check("儘風：確定後の未確定表示は空", m.markedText == "")
    check("儘風：確定後は idle", m.isIdle)
    // 英字モード：l で入り、文字は素通し、Ctrl+J で戻る
    check("儘風：l は飲み込む", m.keyDown(mkey("l")).consumed)
    check("儘風：英字モードの a は素通し", !m.keyDown(mkey("a")).consumed)
    check("儘風：Ctrl+J でひらがなへ", m.keyDown(mkey("j", control: true, code: 38)).consumed)
    check("儘風：戻れば a で あ", m.keyDown(mkey("a")).instructions == [.insertText("あ")])
    // 全角英字モード：L で入り、a → ａ が即確定する
    let m2 = freshMamakaze()
    check("儘風：L は飲み込む", m2.keyDown(mkey("L", shift: true)).consumed)
    check("儘風：全角英字の a は ａ", m2.keyDown(mkey("a")).instructions == [.insertText("ａ")])
    // カタカナモード：q で入り、ka → カ
    let m3 = freshMamakaze()
    check("儘風：q は飲み込む", m3.keyDown(mkey("q")).consumed)
    check("儘風：カタカナの ka は カ", mtype(m3, "ka") == [.insertText("カ")])
    // ▽入場と表示：Haru → ▽はる。Space の面出し依頼は C2 では捨てる
    let m4 = freshMamakaze()
    _ = mtype(m4, "Haru")
    check("儘風：▽の表示は ▽はる", m4.markedText == "▽はる")
    check("儘風：▽中は idle でない", !m4.isIdle)
    let sp = m4.keyDown(mkey(" ", code: 49))
    check("儘風：▽の Space は飲み込む", sp.consumed)
    check("儘風：候補の無い読みでは面が開かない", m4.faceRequest == nil)
    check("儘風：面なしでも▽は続く", m4.markedText == "▽はる")
    // ▽を Enter でかな確定
    check("儘風：▽の Enter は読みを確定",
          m4.keyDown(mkey("\r", code: 36)).instructions == [.insertText("はる")])
    check("儘風：確定で▽が閉じる", m4.markedText == "" && m4.isIdle)
    // かなの Space は半角空白が即確定する
    let m5 = freshMamakaze()
    _ = mtype(m5, "a")
    check("儘風：かなの Space は空白",
          m5.keyDown(mkey(" ", code: 49)).instructions == [.insertText(" ")])
    // Ctrl+J の確定：kan ＋ Ctrl+J → 残りの n が ん になる
    // （か は打鍵中に既に即確定している）
    let m6 = freshMamakaze()
    _ = mtype(m6, "kan")
    check("儘風：Ctrl+J は未確定を確定する",
          m6.keyDown(mkey("j", control: true, code: 38)).instructions == [.insertText("ん")])
    // 素通し時の flush：未確定を持ったまま Control 付きキー → 先に確定して返す
    let m7 = freshMamakaze()
    _ = mtype(m7, "kan")
    let pass = m7.keyDown(mkey("c", control: true, code: 8))
    check("儘風：Control 付きは素通し", !pass.consumed)
    check("儘風：素通し前に ん を出す", pass.instructions == [.insertText("ん")])
    // deactivate：未確定を flush して返す
    let m8 = freshMamakaze()
    _ = mtype(m8, "kan")
    check("儘風：deactivate は ん を返す", m8.deactivate() == [.insertText("ん")])
}

// MARK: - MamakazeModel のケース（第C段 C3：漢字面と絞り込み）

do {
    // 漢字面：Ka で ▽か、Space で面が開く
    let m = freshMamakaze()
    _ = mtype(m, "Ka")
    check("儘風C3：▽か の表示", m.markedText == "▽か")
    _ = m.keyDown(mkey(" ", code: 49))
    check("儘風C3：Space で面が開く", m.faceRequest != nil)
    check("儘風C3：変換面は分類なし（other）", m.faceRequest?.category == .other)
    check("儘風C3：見出しは か", m.faceRequest?.title == "か")
    check("儘風C3：1面目の q は 蚊", m.faceRequest?.cells[0][0] == "蚊")
    // Space で面送り、Shift+Space で戻る
    _ = m.keyDown(mkey(" ", code: 49))
    check("儘風C3：面送りで2面目", m.faceRequest?.faceIndex == 1)
    _ = m.keyDown(mkey(" ", shift: true, code: 49))
    check("儘風C3：Shift+Space で1面目へ戻る", m.faceRequest?.faceIndex == 0)
    // 選択：q → 蚊 を確定して面が閉じる
    let sel = m.keyDown(mkey("q"))
    check("儘風C3：選択で 蚊 を確定", sel.instructions == [.insertText("蚊")])
    check("儘風C3：選択で面が閉じる", m.faceRequest == nil)
    check("儘風C3：選択後は idle", m.isIdle)
}

do {
    // 送り仮名の自動面出し：KaI（か＋送り い）で面が開く
    let m = freshMamakaze()
    _ = mtype(m, "KaI")
    check("儘風C3：送り仮名で自動で面が開く", m.faceRequest != nil)
    check("儘風C3：自動面出しの見出しは か", m.faceRequest?.title == "か")
    // 選択すると漢字＋送り仮名が確定する
    let sel = m.keyDown(mkey("q"))
    check("儘風C3：選択で 蚊い を確定", sel.instructions == [.insertText("蚊い")])
}

do {
    // Esc：面を閉じて▽に戻る。BS（1面目）：面を閉じて読みを1字消す
    let m = freshMamakaze()
    _ = mtype(m, "Ka")
    _ = m.keyDown(mkey(" ", code: 49))
    _ = m.keyDown(mkey("\u{1B}", code: 53))
    check("儘風C3：Esc で面が閉じる", m.faceRequest == nil)
    check("儘風C3：Esc 後は ▽か", m.markedText == "▽か")
    _ = m.keyDown(mkey(" ", code: 49))
    _ = m.keyDown(mkey("\u{7F}", code: 51))
    check("儘風C3：BS で面が閉じる", m.faceRequest == nil)
    check("儘風C3：BS 後は ▽k", m.markedText == "▽k")
    // Enter：読みをかなのまま確定する
    let m2 = freshMamakaze()
    _ = mtype(m2, "Ka")
    _ = m2.keyDown(mkey(" ", code: 49))
    let ent = m2.keyDown(mkey("\r", code: 36))
    check("儘風C3：面の Enter は か を確定", ent.instructions == [.insertText("か")])
    check("儘風C3：Enter で面が閉じる", m2.faceRequest == nil)
}

do {
    // 読み絞り込み：「:」で開始、適用できる指定は残り、
    // 空になる指定は適用されず入力が続く
    let m = freshMamakaze()
    _ = mtype(m, "Ka")
    _ = m.keyDown(mkey(" ", code: 49))
    _ = m.keyDown(mkey(":"))
    check("儘風C3：絞り込み開始の見出し", m.faceRequest?.title == "か:")
    _ = mtype(m, "ka")
    check("儘風C3：入力中の見出し", m.faceRequest?.title == "か:か")
    _ = m.keyDown(mkey(" ", code: 49))
    check("儘風C3：適用後の見出し", m.faceRequest?.title == "か:か")
    check("儘風C3：適用後も候補は残る", m.faceRequest != nil)
    _ = m.keyDown(mkey(":"))
    _ = mtype(m, "i")
    _ = m.keyDown(mkey(" ", code: 49))
    check("儘風C3：空になる指定は適用されず入力が続く", m.faceRequest?.title == "か:か:い")
}

// MARK: - MamakazeModel のケース（第C段 C4：Abbrev と登録）

do {
    let dictPath = "/tmp/tests-model-user-dict.txt"
    // ユーザー辞書を種まきしてからモデルを作る
    try! "abc /単語甲/単語乙/\nxyz /唯一/\n".write(toFile: dictPath, atomically: true, encoding: .utf8)
    let m = freshMamakaze()
    // Abbrev 面：/abc ＋ Space で候補面が開く（セルは大＝46／69）
    _ = mtype(m, "/abc")
    _ = m.keyDown(mkey(" ", code: 49))
    check("儘風C4：Abbrev 面が開く", m.faceRequest != nil)
    check("儘風C4：Abbrev 面の見出し", m.faceRequest?.title == "/abc")
    check("儘風C4：Abbrev 面のセル寸法", m.faceRequest?.cellSize == 46 && m.faceRequest?.cellWidth == 69)
    // 先頭候補（f のマス）を選ぶと確定する
    let sel = m.keyDown(mkey("f"))
    check("儘風C4：選択で 単語甲 を確定", sel.instructions == [.insertText("単語甲")])
    check("儘風C4：選択で面が閉じる", m.faceRequest == nil)
    // Abbrev 面の BS（1面目）：面を閉じて略語の末尾を消す
    _ = mtype(m, "/abc")
    _ = m.keyDown(mkey(" ", code: 49))
    _ = m.keyDown(mkey("\u{7F}", code: 51))
    check("儘風C4：BS で略語入力に戻る", m.faceRequest == nil && m.markedText == "▽ab")
    _ = m.keyDown(mkey("\u{1B}", code: 53))   // Abbrev をやめる
    // 単独候補プレビュー：/xyz ＋ Space → 面でなくプレビュー、文字キーで確定＋持ち越し
    _ = mtype(m, "/xyz")
    _ = m.keyDown(mkey(" ", code: 49))
    check("儘風C4：単独候補はプレビュー", m.faceRequest == nil && m.markedText == "▽唯一")
    check("儘風C4：プレビューの持ち越し", m.keyDown(mkey("a")).instructions == [.insertText("唯一あ")])
    // 候補なし → 登録へ。▽で打って面から選び、Enter で登録が確定・保存される
    _ = mtype(m, "/new")
    _ = m.keyDown(mkey(" ", code: 49))
    check("儘風C4：候補なしは登録が始まる", m.markedText?.contains("【登録 new】") == true)
    _ = mtype(m, "Ka")
    _ = m.keyDown(mkey(" ", code: 49))
    check("儘風C4：登録中も面が開く", m.faceRequest != nil)
    let pick = m.keyDown(mkey("q"))
    check("儘風C4：登録中の選択は文書へ出ない", pick.instructions.isEmpty)
    check("儘風C4：登録バッファに 蚊", m.markedText?.contains("蚊") == true)
    let done = m.keyDown(mkey("\r", code: 36))
    check("儘風C4：登録の確定で 蚊 が出る", done.instructions == [.insertText("蚊")])
    check("儘風C4：登録が保存された",
          MamakazeUserDictionary(filePath: dictPath).candidates(for: "new") == ["蚊"])
    // 削除モード：X で入り、位置キーで1件消して面を閉じる
    try! "abc /単語甲/単語乙/\n".write(toFile: dictPath, atomically: true, encoding: .utf8)
    let m2 = freshMamakaze()
    _ = mtype(m2, "/abc")
    _ = m2.keyDown(mkey(" ", code: 49))
    _ = m2.keyDown(mkey("X"))
    check("儘風C4：削除モードの見出し", m2.faceRequest?.title == "【削除】/abc")
    _ = m2.keyDown(mkey("f"))
    check("儘風C4：削除で面が閉じる", m2.faceRequest == nil)
    check("儘風C4：単語甲 が消えた",
          MamakazeUserDictionary(filePath: dictPath).candidates(for: "abc") == ["単語乙"])
}

// MARK: - MamakazeModel のケース（第C段 C5：特殊鍵盤）
// StubServices の特殊面は種類によらず「FJ 括弧」（q のマスに「）を返す

do {
    // FJ：fj で開き、q で選んで閉じる
    let m = freshMamakaze()
    _ = mtype(m, "fj")
    check("儘風C5：FJ が開く", m.faceRequest?.specialKind == "fj")
    check("儘風C5：特殊鍵盤の分類は kanji", m.faceRequest?.category == .kanji)
    check("儘風C5：特殊鍵盤は閉じるボタンを出す", m.faceRequest?.showsCloseButton == true)
    check("儘風C5：特殊鍵盤中は未確定が空", m.markedText == "")
    let sel = m.keyDown(mkey("q"))
    check("儘風C5：選択で 「 が入る", sel.instructions == [.insertText("「")])
    check("儘風C5：FJ は選択で閉じる", m.faceRequest == nil)
    // DK：開いたままの作法、動作マス、数字の直接入力、BS の素通し
    let m2 = freshMamakaze()
    _ = mtype(m2, "dk")
    check("儘風C5：DK が開く", m2.faceRequest?.specialKind == "dk")
    check("儘風C5：DK の E は Enter のキーイベント",
          m2.keyDown(mkey("e")).instructions == [.postKeyEvent(keyCode: 36)])
    check("儘風C5：DK の数字はそのまま入る",
          m2.keyDown(mkey("5")).instructions == [.insertText("5")])
    check("儘風C5：DK の選択", m2.keyDown(mkey("q")).instructions == [.insertText("「")])
    check("儘風C5：DK は1面目では開いたまま", m2.faceRequest != nil)
    check("儘風C5：DK の BS は素通し", !m2.keyDown(mkey("\u{7F}", code: 51)).consumed)
    _ = m2.keyDown(mkey("\u{1B}", code: 53))
    check("儘風C5：Esc で閉じる", m2.faceRequest == nil)
    // 閉じるボタン経路
    let m3 = freshMamakaze()
    _ = mtype(m3, "fj")
    _ = m3.panelCloseRequested()
    check("儘風C5：閉じるボタンで閉じる", m3.faceRequest == nil)
}

// MARK: - MamakazeModel のケース（スタック21：コード表とガイド面、候補なしビープ）

do {
    let ruleText = """
        qa,収,収,,
        fh,愛,愛,,
        qty,智,智,,
        jj,か,か,,
        jk,き,き,,
        q,“,“,,
        """
    let table = CodeTable(name: "tcode", ruleText: ruleText)!
    func freshCode() -> MamakazeModel {
        let m = MamakazeModel(ruleFilePath: "/tmp/tests-model-no-rule.rule",
                              userDictionaryPath: "/tmp/tests-model-user-dict.txt",
                              codeTable: table)
        m.services = services
        return m
    }
    // 選択＝モード（2026-12-25 本人決定）：コード表つきで作ったモデルは
    // 最初からコードモード。1打鍵目でガイド面が出る。2打鍵で確定し、
    // 面は引っ込む
    let m = freshCode()
    check("コード：選択した時点でコードモード", m.markedText == "【T-Code】")
    check("コード：打鍵列が空では面なし", m.faceRequest == nil)
    check("コード：打鍵列が空なら isIdle", m.isIdle)
    _ = mtype(m, "q")
    check("コード：ガイド面が出る", m.faceRequest != nil)
    check("コード：ガイド面の分類は guide", m.faceRequest?.category == .guide)
    check("コード：ガイド面の a は収", m.faceRequest?.cells[0][CodeTable.guideKeyOrder.firstIndex(of: "a")!] == "収")
    check("コード：ガイド面は1面だけ", m.faceRequest?.totalFaces == 1)
    check("コード：打鍵列がある間は isIdle でない", !m.isIdle)
    check("コード：qa で収を確定", mtype(m, "a") == [.insertText("収")])
    check("コード：確定後は面が引っ込む", m.faceRequest == nil)
    // 行き止まりはビープの指示
    let m2 = freshCode()
    _ = mtype(m2, "q")
    check("コード：行き止まりはビープ", m2.keyDown(mkey("z")).instructions.contains(.beep))
    // 別表：Space で開き、位置キーで確定して閉じる（コードモードは継続）
    let m3 = freshCode()
    _ = m3.keyDown(mkey(" ", code: 49))
    check("コード：別表が開く", m3.faceRequest?.title == "T-Code 別表")
    check("コード：別表の分類は guide", m3.faceRequest?.category == .guide)
    check("コード：別表の q は “", m3.faceRequest?.cells[0][CodeTable.guideKeyOrder.firstIndex(of: "q")!] == "“")
    check("コード：別表の q で “ が入る", m3.keyDown(mkey("q")).instructions == [.insertText("“")])
    check("コード：別表は選択で閉じる", m3.faceRequest == nil)
    check("コード：別表の後もコードモード", m3.markedText == "【T-Code】")
    // 候補なしビープ（第1.5部）：候補の無い読みで▽→Space はビープし、面は開かない
    let m4 = freshMamakaze()
    _ = mtype(m4, "Baka")
    let r4 = m4.keyDown(mkey(" ", code: 49))
    check("ビープ：候補なしでビープ", r4.instructions.contains(.beep))
    check("ビープ：候補なしでは面が開かない", m4.faceRequest == nil)
    // 候補のある読みではビープせず面が開く（従来どおり）
    let m5 = freshMamakaze()
    _ = mtype(m5, "Ka")
    let r5 = m5.keyDown(mkey(" ", code: 49))
    check("ビープ：候補ありではビープしない", !r5.instructions.contains(.beep))
    check("ビープ：候補ありでは面が開く", m5.faceRequest != nil)
    // 素通し時のバナー抑制（詩風0.3b）：打鍵列が空の BS はアプリへ
    // 素通しされるが、その回の未確定表示は空になる（バナーの組成を
    // 解いてから渡す。「TUT で BS を打つと文字化けする」という
    // mini 実機報告への回帰。T-Code でも同じ経路）
    let m6 = freshCode()
    let r6 = m6.keyDown(mkey("\u{7F}", code: 51))
    check("コード：空の BS は素通し", !r6.consumed)
    check("コード：素通しの回の未確定表示は空", m6.markedText == "")
    _ = m6.keyDown(mkey("q"))
    check("コード：次の打鍵でバナーが戻る", m6.markedText == "【T-Code】q")
    let r6b = m6.keyDown(mkey("\u{7F}", code: 51))
    check("コード：打鍵列のある BS は消費", r6b.consumed)
    check("コード：打鍵列のある BS ではバナーが残る", m6.markedText == "【T-Code】")
    // Enter の素通しでも同じく組成を解く
    let m7 = freshCode()
    let r7 = m7.keyDown(mkey("\r", code: 36))
    check("コード：空の Enter は素通し", !r7.consumed)
    check("コード：Enter 素通しの回の未確定表示は空", m7.markedText == "")
    // TUT のアイドル面（詩風0.3d、本人要望）：打鍵列が空の間は
    // 第1ストロークの面（ひらがなの割当を持つ行だけに絞った面）を
    // 出し、打鍵が始まったら通常のガイド面に切り替わる。T-Code は
    // 従来どおりアイドルでは出さない（上の「打鍵列が空では面なし」）
    let tutTable = CodeTable(name: "tut", ruleText: """
        ru,う,う,,
        ri,い,い,,
        rh,え,え,,
        rj,お,お,,
        rk,あ,あ,,
        eu,く,く,,
        sj,そ,そ,,
        qa,念,念,,
        za,漢,漢,,
        1a,数,数,,
        q,“,“,,
        """)!
    func freshTut() -> MamakazeModel {
        let m = MamakazeModel(ruleFilePath: "/tmp/tests-model-no-rule.rule",
                              userDictionaryPath: "/tmp/tests-model-user-dict.txt",
                              codeTable: tutTable)
        m.services = services
        return m
    }
    let tm = freshTut()
    check("TUT：アイドルで第1面が出る", tm.faceRequest != nil)
    check("TUT：アイドル面の分類は guide", tm.faceRequest?.category == .guide)
    check("TUT：アイドル面の見出し", tm.faceRequest?.title == "TUT")
    check("TUT：アイドル面は2行に詰まる", tm.faceRequest?.rowCounts == [10, 10])
    check("TUT：アイドル面のキー順", tm.faceRequest.map { String($0.keyOrder) } == "qwertyuiopasdfghjkl;")
    check("TUT：アイドル面のセルは20個", tm.faceRequest?.cells[0].count == 20)
    check("TUT：アイドルでも isIdle", tm.isIdle)
    // 色分け（調パネルと同じ分類の延長）：r は母音、e は清音行、
    // ひらがなの無い q は分類なし
    let tmKeys = tm.faceRequest!.keyOrder
    check("TUT：r は母音色", tm.faceRequest?.cellStyles?[tmKeys.firstIndex(of: "r")!] == .vowel)
    check("TUT：e は清音行色", tm.faceRequest?.cellStyles?[tmKeys.firstIndex(of: "e")!] == .seion)
    check("TUT：q は分類なし", tm.faceRequest?.cellStyles?[tmKeys.firstIndex(of: "q")!] == .plain)
    // 五十音の行ラベル（詩風0.3e、スタック23）：ひらがなの割当を持つ
    // キーのセルは、そのキーが率いる行（X行）になる
    check("TUT：r のセルは あ行", tm.faceRequest?.cells[0][tmKeys.firstIndex(of: "r")!] == "あ行")
    check("TUT：e のセルは か行", tm.faceRequest?.cells[0][tmKeys.firstIndex(of: "e")!] == "か行")
    check("TUT：s のセルは さ行", tm.faceRequest?.cells[0][tmKeys.firstIndex(of: "s")!] == "さ行")
    check("TUT：q のセルは ▸ のまま", tm.faceRequest?.cells[0][tmKeys.firstIndex(of: "q")!] == "▸")
    // 打鍵が始まったら通常のガイド面（40キー・行の詰めなし・色なし）
    _ = mtype(tm, "e")
    check("TUT：打鍵後は通常のガイド面", tm.faceRequest?.cells[0].count == 40)
    check("TUT：打鍵後の面は行を詰めない", tm.faceRequest?.rowCounts == nil)
    check("TUT：打鍵後の面に色分けは無い", tm.faceRequest?.cellStyles == nil)
    check("TUT：打鍵後のガイド面の u は く", tm.faceRequest?.cells[0][CodeTable.guideKeyOrder.firstIndex(of: "u")!] == "く")
    // 確定したらアイドル面へ戻る
    _ = mtype(tm, "u")
    check("TUT：確定後はアイドル面に戻る", tm.faceRequest?.rowCounts == [10, 10])
    // Esc で打鍵列を捨ててもアイドル面に戻る
    let tm2 = freshTut()
    _ = mtype(tm2, "e")
    _ = tm2.keyDown(mkey("\u{1B}", code: 53))
    check("TUT：Esc 後はアイドル面に戻る", tm2.faceRequest?.rowCounts == [10, 10])
    // 風呼び出し（詩風0.3b で仕様変更）：コードモードで大文字を打つと
    // ▽ に入るが、読みの構築はコード表のまま（普遍ルール：入力方式は
    // 変換セッションの中でも変わらない）。大文字は小文字化して打鍵
    // として投入する。読みが決まれば Space で漢字面が開き、選ぶと
    // 確定してコードモードへ戻り、Esc でもコードモードへ戻る
    let m8 = freshCode()
    _ = m8.keyDown(mkey("J"))
    check("風呼び出し：大文字で ▽ に入り打鍵になる", m8.markedText == "▽j")
    check("風呼び出し：構築中もガイド面が出る", m8.faceRequest != nil)
    check("風呼び出し：ガイド面の分類は guide", m8.faceRequest?.category == .guide)
    _ = m8.keyDown(mkey("j"))
    check("風呼び出し：コードで読みが組める", m8.markedText == "▽か")
    check("風呼び出し：打鍵列が無ければガイド面は引っ込む", m8.faceRequest == nil)
    _ = m8.keyDown(mkey(" ", code: 49))
    check("風呼び出し：Space で漢字面が開く", m8.faceRequest != nil)
    check("風呼び出し：漢字面の見出しは か", m8.faceRequest?.title == "か")
    let r8 = m8.keyDown(mkey("q"))
    check("風呼び出し：選択で確定", r8.instructions == [.insertText("蚊")])
    check("風呼び出し：確定後はコードモードへ戻る", m8.markedText == "【T-Code】")
    let m9 = freshCode()
    _ = m9.keyDown(mkey("J"))
    _ = m9.keyDown(mkey("j"))
    _ = m9.keyDown(mkey("\u{1B}", code: 53))
    check("風呼び出し：Esc でもコードモードへ戻る", m9.markedText == "【T-Code】")
    _ = m9.keyDown(mkey("q"))
    check("風呼び出し：Esc の後もコード入力が続く", m9.faceRequest != nil)
    // 読みは複数エントリを連結して組める（jj＝か、jk＝き）
    let m10 = freshCode()
    _ = mtype(m10, "Jjjk")
    check("風呼び出し：読みを連結して組める", m10.markedText == "▽かき")
    // BS は打鍵列→読みの順に削り、空で▽を抜けてコードモードへ戻る
    let m11 = freshCode()
    _ = m11.keyDown(mkey("J"))
    _ = m11.keyDown(mkey("\u{7F}", code: 51))
    check("風呼び出し：BS で打鍵列を削る", m11.markedText == "▽")
    _ = m11.keyDown(mkey("\u{7F}", code: 51))
    check("風呼び出し：空の BS でコードモードへ戻る", m11.markedText == "【T-Code】")
    let m12 = freshCode()
    _ = mtype(m12, "Jj")
    _ = m12.keyDown(mkey("\u{7F}", code: 51))
    check("風呼び出し：BS で読みの末尾を削る", m12.markedText == "▽")
    // Enter はコードで組んだ読みをそのまま確定する
    let m13 = freshCode()
    _ = mtype(m13, "Jj")
    let r13 = m13.keyDown(mkey("\r", code: 36))
    check("風呼び出し：Enter で読みを確定", r13.instructions == [.insertText("か")])
    check("風呼び出し：Enter 後はコードモード", m13.markedText == "【T-Code】")
    // 行き止まりの打鍵はビープ（▽は続く）
    let m14 = freshCode()
    let r14 = m14.keyDown(mkey("Z"))
    check("風呼び出し：行き止まりはビープ", r14.instructions.contains(.beep))
    check("風呼び出し：ビープ後も ▽ は続く", m14.markedText == "▽")
    // コード由来の面では、絞り込みの読みもコード表で組む（普遍ルール。
    // ローマ字で組むと jj は「っj」になり、指定が適用できない）
    let m15 = freshCode()
    _ = mtype(m15, "Jj")
    _ = m15.keyDown(mkey(" ", code: 49))
    _ = m15.keyDown(mkey(":"))
    check("コード絞り込み：開始の見出し", m15.faceRequest?.title == "か:")
    _ = m15.keyDown(mkey("j"))
    check("コード絞り込み：打鍵列が見出しに出る", m15.faceRequest?.title == "か:j")
    _ = m15.keyDown(mkey("j"))
    check("コード絞り込み：コードで読みが組める", m15.faceRequest?.title == "か:か")
    _ = m15.keyDown(mkey(" ", code: 49))
    check("コード絞り込み：適用できる", m15.faceRequest?.title == "か:か")
    check("コード絞り込み：適用後も面は残る", m15.faceRequest != nil)
}

// MARK: - MamakazeModel のケース（入力メニューからのコード表切り替え。詩風0.3c）
// 入力メニューの儘風側「かな入力：ローマ字／T-Code／TUT-Code」は、
// 設定画面の配列リストと同じ保存キー（mamakaze.codeTable）へ書き込み、
// モデルの applyCodeTableSetting で反映する。その反映経路を見る
// （メニュー本体は IMK 依存のため、ここでは書き込み後の同期を見る）

do {
    let d = UserDefaults.standard
    let dir = "/tmp/tests-model-codetables-\(ProcessInfo.processInfo.processIdentifier)"
    try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let ruleText = """
        qa,収,収,,
        jj,か,か,,
        """
    try! ruleText.write(toFile: dir + "/tcode.rule", atomically: true, encoding: .utf8)
    d.set(dir, forKey: "mamakaze.codeTableDir")
    d.removeObject(forKey: "mamakaze.codeTable")
    func freshNoTable() -> MamakazeModel {
        let m = MamakazeModel(ruleFilePath: "/tmp/tests-model-no-rule.rule",
                              userDictionaryPath: "/tmp/tests-model-user-dict.txt")
        m.services = services
        return m
    }
    // キーが無い間はローマ字（コードモードのバナーは出ない）
    let m = freshNoTable()
    check("メニュー切替：未選択ではコードモードでない", m.markedText != "【T-Code】")
    // メニューで T-Code を選ぶ＝キーへ書いて applyCodeTableSetting
    d.set("tcode", forKey: "mamakaze.codeTable")
    m.applyCodeTableSetting()
    check("メニュー切替：T-Code が即反映される", m.markedText == "【T-Code】")
    check("メニュー切替：qa で収を確定", mtype(m, "qa") == [.insertText("収")])
    // メニューでローマ字へ戻す＝キーを消して applyCodeTableSetting
    d.removeObject(forKey: "mamakaze.codeTable")
    m.applyCodeTableSetting()
    check("メニュー切替：ローマ字へ戻る", m.markedText != "【T-Code】")
    check("メニュー切替：ka で か を即確定", mtype(m, "ka") == [.insertText("か")])
    // 明示指定のモデル（単体テスト用）は defaults に引きずられない
    let explicit = MamakazeModel(ruleFilePath: "/tmp/tests-model-no-rule.rule",
                                 userDictionaryPath: "/tmp/tests-model-user-dict.txt",
                                 codeTable: CodeTable(name: "tcode", ruleText: ruleText)!)
    explicit.services = services
    explicit.applyCodeTableSetting()
    check("メニュー切替：明示指定は defaults で外れない", explicit.markedText == "【T-Code】")
    // 後片付け（他のケースへ持ち越さない）
    d.removeObject(forKey: "mamakaze.codeTable")
    d.removeObject(forKey: "mamakaze.codeTableDir")
    try? FileManager.default.removeItem(atPath: dir)
}

// MARK: - JunpuModel のケース（JSON 配列のガイド面。詩風0.3a で接続）

do {
    let d = UserDefaults.standard
    let here = URL(fileURLWithPath: #file).deletingLastPathComponent()
    let tkPath = here.appendingPathComponent("../tests-layout/tk-mini.json").standardizedFileURL.path
    let hanaPath = here.appendingPathComponent("../GifuInputMethod/Resources/layouts/hana.json").standardizedFileURL.path
    d.set("json", forKey: "kanaEngine")
    d.set(tkPath, forKey: "kanaLayout")
    d.set(false, forKey: "guidePanelVisible")
    // 面が閉じている間は、常時表示オフではガイド面は出ない
    let m = freshModel()
    m.activate()
    check("JSON：面が閉じている間はガイド面なし", m.panelRequest == nil)
    // Q（qface を開くシフトキー）で面が開くとガイド面が出る
    _ = m.keyDown(key("q", code: 12))
    check("JSON：面が開くとガイド面が出る", m.panelRequest != nil)
    check("JSON：ガイド面の分類は guide", m.panelRequest?.category == .guide)
    check("JSON：見出しは配列名と面名", m.panelRequest?.title == "TK形式テスト表：Q面")
    check("JSON：キー順は物理キー順", m.panelRequest.map { String($0.keyOrder) } == "qweasd")
    check("JSON：段ごとのキー数", m.panelRequest?.rowCounts == [3, 3])
    check("JSON：開いた面の D は さ", m.panelRequest?.cells[0][5] == "さ")
    // 常時表示オンなら、面が閉じていても基本面のガイドが出る（花で確認）。
    // パネルのキーラベルはキーボード種別で変わる（詩風0.3e）ため、
    // 円記号の期待値は JIS に固定して見る。JIS のラベルはデータ側の
    // jis 欄から引く（スタック25 第2段）ので「￥」になる
    d.set(hanaPath, forKey: "kanaLayout")
    d.set(true, forKey: "guidePanelVisible")
    let m2 = freshModel()
    m2.keyboardKindOverride = .jis
    m2.activate()
    check("JSON：常時表示オンで基本面が出る", m2.panelRequest != nil)
    check("JSON：花の見出し", m2.panelRequest?.title == "花配列")
    check("JSON：花は34キー", m2.panelRequest?.keyOrder.count == 34)
    check("JSON：花の先頭キーは円記号", m2.panelRequest?.keyOrder.first == "￥")
    check("JSON：花の段ごとのキー数", m2.panelRequest?.rowCounts == [1, 11, 11, 11])
    // 後片付け（他のケースへ持ち越さない）
    d.removeObject(forKey: "kanaEngine")
    d.removeObject(forKey: "kanaLayout")
    d.removeObject(forKey: "guidePanelVisible")
}

// MARK: - JunpuModel のケース（ANSI での花の JIS 専用位置。詩風0.3e、
// スタック24）：花の JisRo／JisYen は keyCodeAnsi（42／24）を持ち、
// ANSI キーボードの時だけ JunpuModel が \ と ＝ をエンジンへ回す。
// JIS の時は回さず、従来どおり素通し（記号として処理される）になる

do {
    let d = UserDefaults.standard
    let here = URL(fileURLWithPath: #file).deletingLastPathComponent()
    let hanaPath = here.appendingPathComponent("../GifuInputMethod/Resources/layouts/hana.json").standardizedFileURL.path
    d.set("json", forKey: "kanaEngine")
    d.set(hanaPath, forKey: "kanaLayout")
    // ANSI：\（42）でエ（読みは え）、＝（24）でもエ
    let mA = freshModel()
    mA.keyboardKindOverride = .ansi
    mA.activate()
    let rA = mA.keyDown(key("\\", code: 42))
    check("花ANSI：\\ は消費される", rA.consumed)
    check("花ANSI：\\ で え", mA.markedText == "え", "got \(String(describing: mA.markedText))")
    let mA2 = freshModel()
    mA2.keyboardKindOverride = .ansi
    mA2.activate()
    _ = mA2.keyDown(key("=", code: 24))
    check("花ANSI：＝ で え", mA2.markedText == "え", "got \(String(describing: mA2.markedText))")
    // ANSI：パネルのキーラベルも ＝ と \ になる
    d.set(true, forKey: "guidePanelVisible")
    let mA3 = freshModel()
    mA3.keyboardKindOverride = .ansi
    mA3.activate()
    check("花ANSI：パネル先頭は ＝", mA3.panelRequest?.keyOrder.first == "=")
    check("花ANSI：パネル末尾は \\", mA3.panelRequest?.keyOrder.last == "\\")
    d.removeObject(forKey: "guidePanelVisible")
    // JIS：\（42）はエンジンへ回らない（素通し）。＝（24）も同じ
    let mJ = freshModel()
    mJ.keyboardKindOverride = .jis
    mJ.activate()
    let rJ = mJ.keyDown(key("\\", code: 42))
    check("花JIS：\\ は素通し", !rJ.consumed)
    check("花JIS：未確定は出ない", mJ.markedText == nil)
    let rJ2 = mJ.keyDown(key("=", code: 24))
    check("花JIS：＝ は素通し", !rJ2.consumed)
    // 後片付け（他のケースへ持ち越さない）
    d.removeObject(forKey: "kanaEngine")
    d.removeObject(forKey: "kanaLayout")
}

// MARK: - JunpuModel のケース（調パネルと Q キー。詩風0.3b で
// 常時表示の切り替えを guidePanelVisible へ一本化）

do {
    let d = UserDefaults.standard
    d.set("shirabe", forKey: "kanaEngine")
    d.set(true, forKey: "guidePanelVisible")
    let m = freshModel()
    m.activate()
    check("調：ガイド面オンで調パネルが出る", m.panelRequest != nil)
    check("調：調パネルの分類は guide", m.panelRequest?.category == .guide)
    // Q キーでガイド面の表示が切り替わる（従来の shirabePanel トグル）
    _ = m.keyDown(key("q", code: 12))
    check("調：Q でガイド面オフになる", d.bool(forKey: "guidePanelVisible") == false)
    check("調：オフでは調パネルが出ない", m.panelRequest == nil)
    _ = m.keyDown(key("q", code: 12))
    check("調：Q でガイド面オンに戻る", d.bool(forKey: "guidePanelVisible") == true)
    check("調：オンで調パネルが戻る", m.panelRequest != nil)
    // 後片付け（他のケースへ持ち越さない）
    d.removeObject(forKey: "kanaEngine")
    d.removeObject(forKey: "guidePanelVisible")
}

// MARK: - 表示の切り替えとモデルの動作（詩風0.3b）
// 表示の2分類（guidePanelVisible／kanjiPanelVisible）は表示だけの話で、
// モデルはどちらの値でも面の要求を出し続け、面選択・確定・変換の
// 動作は変わらない（隠すのは本体のゲートの仕事）

do {
    let d = UserDefaults.standard
    d.set(false, forKey: "guidePanelVisible")
    d.set(false, forKey: "kanjiPanelVisible")
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    _ = m.keyDown(key(" ", code: 49))
    check("表示：漢字面オフでもモデルは面を要求する", m.faceRequest != nil)
    check("表示：漢字面オフでも分類は kanji", m.faceRequest?.category == .kanji)
    let r = m.keyDown(key("w", code: 13))
    check("表示：漢字面オフでも選択で確定する", r.instructions == [.insertText("鹿")])
    check("表示：確定後は面が閉じる", m.faceRequest == nil)
    // 後片付け（他のケースへ持ち越さない）
    d.removeObject(forKey: "guidePanelVisible")
    d.removeObject(forKey: "kanjiPanelVisible")
}

// MARK: - JunpuModel のケース（絞り込みの読み構築は今の方式のまま。
// 普遍ルール、詩風0.3b。方式ごとに「変換セッション内の読み構築が
// その方式のまま」であることを見る）

do {
    // JSON 配列（TK-Code 形式のテスト表）：絞り込みの指定も同じ
    // 配列の打鍵で組む。ローマ字規則に落ちると "s" はかなにならず、
    // 指定が組めない
    let d = UserDefaults.standard
    let here = URL(fileURLWithPath: #file).deletingLastPathComponent()
    let tkPath = here.appendingPathComponent("../tests-layout/tk-mini.json").standardizedFileURL.path
    d.set("json", forKey: "kanaEngine")
    d.set(tkPath, forKey: "kanaLayout")
    d.set(false, forKey: "guidePanelVisible")
    let m = freshModel()
    m.activate()
    // 基本面の S（キーコード1）＝か で基底読みを作る
    _ = m.keyDown(key("s", code: 1))
    check("TK絞り込み：基底読み か", m.markedText == "か", "got \(String(describing: m.markedText))")
    _ = m.keyDown(key(":", shift: true, code: 41, raw: ":"))
    check("TK絞り込み：開始の表示", m.markedText == "か:")
    _ = m.keyDown(key("s", code: 1))
    check("TK絞り込み：指定も TK で組む", m.markedText == "か:か", "got \(String(describing: m.markedText))")
    _ = m.keyDown(key(" ", code: 49))
    check("TK絞り込み：適用して面が開く", m.faceRequest != nil)
    check("TK絞り込み：見出しに指定が付く", m.faceRequest?.title == "か:か")
    // 後片付け（他のケースへ持ち越さない）
    d.removeObject(forKey: "kanaEngine")
    d.removeObject(forKey: "kanaLayout")
    d.removeObject(forKey: "guidePanelVisible")
}

do {
    // 調：絞り込みの指定も調で組む（v0.28 の前例を、口1の共通の口
    // makeSessionEngine で維持していることの確認）。
    // 調の か は H（か行、キーコード4）→F（あ段、キーコード3）
    let d = UserDefaults.standard
    d.set("shirabe", forKey: "kanaEngine")
    let m = freshModel()
    m.activate()
    _ = m.keyDown(key("h", code: 4))
    _ = m.keyDown(key("f", code: 3))
    check("調絞り込み：基底読み か", m.markedText == "か", "got \(String(describing: m.markedText))")
    _ = m.keyDown(key(":", shift: true, code: 41, raw: ":"))
    check("調絞り込み：開始の表示", m.markedText == "か:")
    _ = m.keyDown(key("h", code: 4))
    _ = m.keyDown(key("f", code: 3))
    check("調絞り込み：指定も調で組む", m.markedText == "か:か", "got \(String(describing: m.markedText))")
    _ = m.keyDown(key(" ", code: 49))
    check("調絞り込み：適用して面が開く", m.faceRequest?.title == "か:か")
    // 後片付け（他のケースへ持ち越さない）
    d.removeObject(forKey: "kanaEngine")
}

// MARK: - スタック25（記号キーの位置ベース化、JIS／ANSI）

// 種別の振り分け（純粋関数）
check("種別：ANSI", KeyboardKind.fromLayoutType(OSType(kKeyboardANSI)) == .ansi)
check("種別：JIS", KeyboardKind.fromLayoutType(OSType(kKeyboardJIS)) == .jis)
check("種別：ISO", KeyboardKind.fromLayoutType(OSType(kKeyboardISO)) == .iso)
check("種別：不明", KeyboardKind.fromLayoutType(0) == .unknown)

// 手動上書きの解決（スクラッチの UserDefaults で確認）
do {
    let suite = "org.utakaze.tests-model-stack25"
    let d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite)
    check("上書き：未設定は nil", KeyboardKind.manualOverride(in: d) == nil)
    d.set("jis", forKey: "keyboardKind")
    check("上書き：jis", KeyboardKind.manualOverride(in: d) == .jis)
    check("上書き：実効は上書き優先", KeyboardKind.effective(in: d) == .jis)
    d.set("auto", forKey: "keyboardKind")
    check("上書き：auto は nil", KeyboardKind.manualOverride(in: d) == nil)
    d.set("bogus", forKey: "keyboardKind")
    check("上書き：不明値は nil", KeyboardKind.manualOverride(in: d) == nil)
    d.removePersistentDomain(forName: suite)
}

// 特殊キーの表（ANSI／JIS で同じ対応。J1：位置で統一）
for kind in [KeyboardKind.ansi, .jis, .iso] {
    let tag = "\(kind)"
    check("特殊\(tag)：Shift+; は絞り込み",
          SymbolKeys.specialAction(kind: kind, keyCode: 41, shift: true) == .narrowStart)
    check("特殊\(tag)：; は促音キー",
          SymbolKeys.specialAction(kind: kind, keyCode: 41, shift: false) == .semicolonKey)
    check("特殊\(tag)：' は長音キー",
          SymbolKeys.specialAction(kind: kind, keyCode: 39, shift: false) == .quoteKey)
    check("特殊\(tag)：Shift+' は表に無い（〜は別経路）",
          SymbolKeys.specialAction(kind: kind, keyCode: 39, shift: true) == nil)
    check("特殊\(tag)：Shift+7 は該当なし",
          SymbolKeys.specialAction(kind: kind, keyCode: 26, shift: true) == nil)
    check("特殊\(tag)：[ は該当なし",
          SymbolKeys.specialAction(kind: kind, keyCode: 33, shift: false) == nil)
}

// 全角変換の表（ANSI／JIS で同じ対応）
for kind in [KeyboardKind.ansi, .jis] {
    let tag = "\(kind)"
    check("全角\(tag)：, → 、", SymbolKeys.fullwidth(kind: kind, keyCode: 43, shift: false) == "、")
    check("全角\(tag)：< → ・", SymbolKeys.fullwidth(kind: kind, keyCode: 43, shift: true) == "・")
    check("全角\(tag)：. → 。", SymbolKeys.fullwidth(kind: kind, keyCode: 47, shift: false) == "。")
    check("全角\(tag)：> → …", SymbolKeys.fullwidth(kind: kind, keyCode: 47, shift: true) == "…")
    check("全角\(tag)：/ → ・", SymbolKeys.fullwidth(kind: kind, keyCode: 44, shift: false) == "・")
    check("全角\(tag)：? → ？", SymbolKeys.fullwidth(kind: kind, keyCode: 44, shift: true) == "？")
    check("全角\(tag)：! → ！", SymbolKeys.fullwidth(kind: kind, keyCode: 18, shift: true) == "！")
    check("全角\(tag)：[ → 「", SymbolKeys.fullwidth(kind: kind, keyCode: 33, shift: false) == "「")
    check("全角\(tag)：{ → 『", SymbolKeys.fullwidth(kind: kind, keyCode: 33, shift: true) == "『")
    check("全角\(tag)：] → 」", SymbolKeys.fullwidth(kind: kind, keyCode: 30, shift: false) == "」")
    check("全角\(tag)：} → 』", SymbolKeys.fullwidth(kind: kind, keyCode: 30, shift: true) == "』")
    check("全角\(tag)：( → （", SymbolKeys.fullwidth(kind: kind, keyCode: 25, shift: true) == "（")
    check("全角\(tag)：) → ）", SymbolKeys.fullwidth(kind: kind, keyCode: 29, shift: true) == "）")
    check("全角\(tag)：\\ は該当なし", SymbolKeys.fullwidth(kind: kind, keyCode: 42, shift: false) == nil)
    check("全角\(tag)：= は該当なし", SymbolKeys.fullwidth(kind: kind, keyCode: 24, shift: false) == nil)
    check("全角\(tag)：@ は該当なし", SymbolKeys.fullwidth(kind: kind, keyCode: 19, shift: true) == nil)
}

// Option+記号の表（ANSI／JIS で同じ対応）
for kind in [KeyboardKind.ansi, .jis] {
    let tag = "\(kind)"
    check("Option\(tag)：Shift+1 → !", SymbolKeys.optionInsert(kind: kind, keyCode: 18, shift: true) == "!")
    check("Option\(tag)：Shift+2 → @", SymbolKeys.optionInsert(kind: kind, keyCode: 19, shift: true) == "@")
    check("Option\(tag)：Shift+[ → {", SymbolKeys.optionInsert(kind: kind, keyCode: 33, shift: true) == "{")
    check("Option\(tag)：Shift+] → }", SymbolKeys.optionInsert(kind: kind, keyCode: 30, shift: true) == "}")
    check("Option\(tag)：Shift+\\ → |", SymbolKeys.optionInsert(kind: kind, keyCode: 42, shift: true) == "|")
    check("Option\(tag)：Shift+; → :", SymbolKeys.optionInsert(kind: kind, keyCode: 41, shift: true) == ":")
    check("Option\(tag)：Shift+' → \"", SymbolKeys.optionInsert(kind: kind, keyCode: 39, shift: true) == "\"")
    check("Option\(tag)：Shift+- → _", SymbolKeys.optionInsert(kind: kind, keyCode: 27, shift: true) == "_")
    check("Option\(tag)：Shift+= → +", SymbolKeys.optionInsert(kind: kind, keyCode: 24, shift: true) == "+")
    check("Option\(tag)：[ → [", SymbolKeys.optionInsert(kind: kind, keyCode: 33, shift: false) == "[")
    check("Option\(tag)：] → ]", SymbolKeys.optionInsert(kind: kind, keyCode: 30, shift: false) == "]")
    check("Option\(tag)：; → ;", SymbolKeys.optionInsert(kind: kind, keyCode: 41, shift: false) == ";")
    check("Option\(tag)：/ → /", SymbolKeys.optionInsert(kind: kind, keyCode: 44, shift: false) == "/")
    check("Option\(tag)：, → ,", SymbolKeys.optionInsert(kind: kind, keyCode: 43, shift: false) == ",")
    check("Option\(tag)：. → .", SymbolKeys.optionInsert(kind: kind, keyCode: 47, shift: false) == ".")
    check("Option\(tag)：' は対象外", SymbolKeys.optionInsert(kind: kind, keyCode: 39, shift: false) == nil)
    check("Option\(tag)：- は対象外", SymbolKeys.optionInsert(kind: kind, keyCode: 27, shift: false) == nil)
    check("Option\(tag)：英字位置は対象外", SymbolKeys.optionInsert(kind: kind, keyCode: 12, shift: true) == nil)
}

// 記号位置の集合
check("記号位置：[ は記号位置", SymbolKeys.isSymbolPosition(33))
check("記号位置：\\ は記号位置", SymbolKeys.isSymbolPosition(42))
check("記号位置：A は記号位置でない", !SymbolKeys.isSymbolPosition(0))
check("記号位置：Space は記号位置でない", !SymbolKeys.isSymbolPosition(49))

// モデル級：JIS の実打鍵の再現（keyboardKindOverride で種別を固定）
// JIS では「:」キー（位置39）で文字「:」が来る → 長音として働く
do {
    let m = freshModel()
    m.keyboardKindOverride = .jis
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    let r = m.keyDown(key(":", code: 39))
    check("JIS：位置39の「:」は長音として消費", r.consumed)
    check("JIS：位置39の「:」で かー", m.markedText == "かー",
          "got \(String(describing: m.markedText))")
}
// JIS では Shift+;（位置41）で文字「+」が来る → 絞り込み開始として働く
do {
    let m = freshModel()
    m.keyboardKindOverride = .jis
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    let r = m.keyDown(key("+", shift: true, code: 41, raw: "+"))
    check("JIS：位置41 Shift の「+」は絞り込みとして消費", r.consumed)
    check("JIS：位置41 Shift の「+」で か:", m.markedText == "か:",
          "got \(String(describing: m.markedText))")
}
// JIS では Shift+7（位置26）で文字「'」が来ても長音にはならない
do {
    let m = freshModel()
    m.keyboardKindOverride = .jis
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    let r = m.keyDown(key("'", shift: true, code: 26, raw: "'"))
    check("JIS：位置26 Shift の「'」は未消費", !r.consumed)
    check("JIS：位置26 Shift の「'」で か のまま", m.markedText == "か",
          "got \(String(describing: m.markedText))")
}
// JIS では「]」キー（位置42）で文字「]」が来ても「」にはならない
// （位置42は ANSI の \\ 位置で、全角変換の表に無い。印字頼りの
// フォールバックは引かない）
do {
    let m = freshModel()
    m.keyboardKindOverride = .jis
    let r = m.keyDown(key("]", code: 42))
    check("JIS：位置42の「]」は未消費", !r.consumed)
    check("JIS：位置42の「]」では何も入らない", r.instructions.isEmpty,
          "got \(r.instructions)")
}
// ANSI では従来どおり（位置ベースでも同じ結果）
do {
    let m = freshModel()
    m.keyboardKindOverride = .ansi
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    let r = m.keyDown(key("'", code: 39))
    check("ANSI：位置39の「'」は長音として消費", r.consumed)
    check("ANSI：位置39の「'」で かー", m.markedText == "かー",
          "got \(String(describing: m.markedText))")
}
// 設定の手動上書きがモデルにも届くこと（UserDefaults.standard 経由）
do {
    let d = UserDefaults.standard
    d.set("jis", forKey: "keyboardKind")
    let m = freshModel()
    _ = m.keyDown(key("k", code: 40))
    _ = m.keyDown(key("a", code: 0))
    let r = m.keyDown(key("'", shift: true, code: 26, raw: "'"))
    check("上書き伝播：設定 jis で位置26の「'」は未消費", !r.consumed)
    d.removeObject(forKey: "keyboardKind")
    let m2 = freshModel()
    m2.keyboardKindOverride = .ansi
    _ = m2.keyDown(key("k", code: 40))
    _ = m2.keyDown(key("a", code: 0))
    let r2 = m2.keyDown(key("'", shift: true, code: 26, raw: "'"))
    check("上書き伝播：ANSI では位置26の「'」は長音（従来どおり）", r2.consumed
          && m2.markedText == "かー", "got \(String(describing: m2.markedText))")
}

print("----")
print("total: \(total), failures: \(failures)")
print(failures == 0 ? "ALL PASS" : "FAILED")
