import Foundation

// 儘風モデル中核（MamakazeEngine）の単体テスト（Studio 上で swiftc して実行する）
// 儘風の tests/test_main.swift を、第C段 C1 で参照名だけ変えて流用したもの。
// 中核が無傷で移せたことの等価確認に使う（全パスが C1 の完了条件）
// 使い方：swiftc -o /tmp/tests-mamakaze GifuInputMethod/MamakazeEngine.swift \
//           GifuInputMethod/Romaji.swift GifuInputMethod/MamakazeUserDictionary.swift \
//           GifuInputMethod/CodeTable.swift \
//           tests-mamakaze/main.swift && /tmp/tests-mamakaze <my.rule のパス>

var failures = 0
var checks = 0

func check(_ label: String, _ actual: String, _ expected: String) {
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL \(label): got \"\(actual)\" expected \"\(expected)\"")
    }
}

func checkMode(_ label: String, _ actual: MamakazeMode, _ expected: MamakazeMode) {
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL \(label): mode \(actual) expected \(expected)")
    }
}

func actionDesc(_ a: MamakazeAction) -> String {
    switch a {
    case .none: return "none"
    case .openFaces(let r): return "openFaces:\(r)"
    case .openSpecial(let k): return "openSpecial:\(k)"
    case .openAbbrevFaces(let s): return "openAbbrevFaces:\(s)"
    case .registered(let ab, let w): return "registered:\(ab)=\(w)"
    case .openCodeAnnex: return "openCodeAnnex"
    case .beep: return "beep"
    }
}

/// 文字列を打鍵列として流し、確定文字列（アプリへ渡った文字はそのまま）を返す
func type(_ e: MamakazeEngine, _ s: String) -> String {
    var out = ""
    for ch in s {
        let r = e.handle(.char(ch))
        out += r.committed
        if !r.handled { out.append(ch) }  // アプリ側でそのまま入ったものとして扱う
    }
    return out
}

let rulePath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/my.rule"

func freshEngine() -> MamakazeEngine { MamakazeEngine(ruleFilePath: rulePath) }

// --- 基本のかな変換（第0段の継続確認） ---
check("asada", type(freshEngine(), "asada"), "あさだ")
check("sonna", type(freshEngine(), "sonna"), "そんあ")
check("sonnna", type(freshEngine(), "sonnna"), "そんな")
check("sona", type(freshEngine(), "sona"), "そな")
check("akka", type(freshEngine(), "akka"), "あっか")
do {
    let e = freshEngine()
    check("shimbun", type(e, "shimbun") + e.flush(), "しんぶん")
}
check("mattya", type(freshEngine(), "mattya"), "まっちゃ")
check("tc-rule", type(freshEngine(), "tc"), "立")  // 本人の my.rule では tc が規則として優先（tch 促音より）
check("kana", type(freshEngine(), "kana"), "かな")
check("xtu", type(freshEngine(), "xtu"), "っ")
check("ds/ms", type(freshEngine(), "dsms"), "ですます")

// 末尾 n の確定（flush）
do {
    let e = freshEngine()
    _ = type(e, "kan")
    check("kan+flush", e.flush(), "ん")  // か は打鍵中に確定済み。残りの n が ん になる
}

// --- モード遷移 ---
do {  // l → 英字モード、Ctrl+J で復帰
    let e = freshEngine()
    var out = type(e, "l")
    checkMode("l-mode", e.mode, .ascii)
    out += type(e, "abc")
    check("ascii-passthrough", out, "abc")
    _ = e.handle(.ctrlJ)
    checkMode("ctrlJ-mode", e.mode, .hiragana)
    check("after-ctrlJ", type(e, "a"), "あ")
}
do {  // L → 全角英字モード
    let e = freshEngine()
    _ = type(e, "L")
    checkMode("L-mode", e.mode, .zenkaku)
    check("zenkaku", type(e, "aA1!"), "ａＡ１！")
    _ = e.handle(.ctrlJ)
    checkMode("zenkaku-ctrlJ", e.mode, .hiragana)
}
do {  // q → カタカナ（一方通行）、Ctrl+J でひらがなへ
    let e = freshEngine()
    _ = type(e, "q")
    checkMode("q-mode", e.mode, .katakana)
    check("katakana", type(e, "asada"), "アサダ")
    check("katakana-sokuon", type(e, "akka"), "アッカ")
    _ = type(e, "q")  // 一方通行なのでカタカナのまま
    checkMode("q-oneway", e.mode, .katakana)
    check("katakana-after-q", type(e, "a"), "ア")
    _ = e.handle(.ctrlJ)
    checkMode("kata-ctrlJ", e.mode, .hiragana)
}
do {  // ltu は小書きにならない（l がモードキーになるのが SKK の作法）
    let e = freshEngine()
    let out = type(e, "ltu")
    checkMode("ltu-mode", e.mode, .ascii)
    check("ltu", out, "tu")
}

// --- my.rule（本人の実物） ---
check("tj", type(freshEngine(), "tj"), "寺井淳")
// my.rule 2026-12-16 本人改訂：dk/jf/kf の漢直は dh/gf へ移転、ddk/dddk は dg/ddg へ、wk は 駅→解
// dh は基本表の dhi（でぃ）/dhu（でゅ）の接頭辞でもあるため、単独では確定を
// 待つ（AquaSKK と同じ挙動）。次の音で 読 が確定することを見る
check("myrule-dh", type(freshEngine(), "dha"), "読あ")
check("myrule-gf", type(freshEngine(), "gf"), "前")
check("myrule-dg", type(freshEngine(), "dg"), "所")
check("myrule-ddg", type(freshEngine(), "ddg"), "処")
check("myrule-wk", type(freshEngine(), "wk"), "解")
check("k1", type(freshEngine(), "k1"), "一")
check("z.", type(freshEngine(), "z."), "…")
check("bl", type(freshEngine(), "bl"), "青")
check("bq", type(freshEngine(), "bq"), "売")
check("bbq", type(freshEngine(), "bbq"), "倍")
check("kq", type(freshEngine(), "kq"), "回")
check("kl", type(freshEngine(), "kl"), "今")

// --- 句読点 ---
check("a,a.", type(freshEngine(), "a,a."), "あ、あ。")
check("n,", type(freshEngine(), "n,"), "ん、")

// --- BS／Enter ---
do {
    let e = freshEngine()
    _ = type(e, "k")
    check("marked-k", e.markedText(), "k")
    _ = e.handle(.backspace)
    check("bs-clear", e.markedText(), "")
    _ = type(e, "k")
    let r = e.handle(.enter)
    check("enter-flush", r.committed, "k")
}

// --- ▽モード（第2段。入口は大文字：2026-12-03 改定） ---
do {  // 大文字で入り、読みを溜め、Space で面を開く依頼が出る
    let e = freshEngine()
    let leaked = type(e, "Haru")
    check("tri-no-leak", leaked, "")
    check("tri-active", e.triangleActive ? "t" : "f", "t")
    check("tri-marked", e.markedText(), "▽はる")
    let r1 = e.handle(.space)
    switch r1.action {
    case .openFaces(let reading):
        check("tri-reading", reading, "はる")
    default:
        check("tri-reading", "no-action", "はる")
    }
    check("tri-face-commit", e.commitFromFace("春"), "春")
    check("tri-after-commit", e.triangleActive ? "t" : "f", "f")
}
do {  // 送り仮名：最初の大文字で▽に入り、途中の大文字から送り仮名
    let e = freshEngine()
    _ = type(e, "UtaU")  // Shift+U の1打鍵が送り仮名の始まりで、そのまま「う」になる
    check("okuri-marked", e.markedText(), "▽うたう")
    check("okuri-reading", e.triangleReading, "うた")
    check("okuri-commit", e.commitFromFace("歌"), "歌う")
}
do {  // 打ちかけのローマ字がある所で大文字→▽へ移る。読みがまだ仮名に
    // なっていないので、大文字は送り仮名でなく読みの続きになる
    // （旧仕様は「▽kあ」だったが、仮名になっていない読みは引けないので行き止まりだった。
    // 2026-12-04 の Shift 離し遅れ対策と原則を揃えた）
    let e = freshEngine()
    _ = type(e, "k")
    _ = e.handle(.char("A"))
    check("tri-pending-transfer", e.markedText(), "▽か")
}
do {  // Enter でかなのまま確定、Esc で取消、BS で削って空なら抜ける
    let e = freshEngine()
    _ = type(e, "Haru")
    let r = e.handle(.enter)
    check("tri-enter-commit", r.committed, "はる")
    _ = type(e, "Ha")
    _ = e.handle(.escape)
    check("tri-esc", e.markedText(), "")
    _ = type(e, "Ha")
    _ = e.handle(.backspace)
    check("tri-bs1", e.markedText(), "▽h")
    _ = e.handle(.backspace)
    _ = e.handle(.backspace)
    check("tri-bs-exit", e.triangleActive ? "t" : "f", "f")
}
do {  // モードごとの Space：英字では素通り、かな・全角では半角空白。
      // Shift+Space は全角空白（Space は解放された。2026-12-03）
    let e = freshEngine()
    _ = type(e, "l")
    check("space-ascii", e.handle(.space).handled ? "t" : "f", "f")
    _ = e.handle(.ctrlJ)
    _ = type(e, "L")
    check("space-zenkaku", e.handle(.space).committed, " ")
    check("shiftspace-zenkaku", e.handle(.shiftSpace).committed, "　")
    _ = e.handle(.ctrlJ)
    _ = type(e, "k")
    let r = e.handle(.space)
    check("space-flush", r.committed, "k ")
    check("space-no-tri", e.triangleActive ? "t" : "f", "f")
    check("shiftspace-kana", e.handle(.shiftSpace).committed, "　")
}
do {  // 送り仮名の自動面出し（2026-12-03）：最初のかなが確定した瞬間に依頼が出る
    let e = freshEngine()
    _ = e.handle(.char("U"))
    _ = e.handle(.char("t"))
    _ = e.handle(.char("a"))
    let r = e.handle(.char("U"))  // 母音の送り仮名はこの1打鍵で確定する
    switch r.action {
    case .openFaces(let y): check("auto-face-vowel", y, "うた")
    default: check("auto-face-vowel", "none", "うた")
    }
    // 自動面出しは1度だけ（面を閉じて続きを打っても再発しない）
    let r2 = e.handle(.char("r"))
    switch r2.action {
    case .none: check("auto-face-once", "none", "none")
    default: check("auto-face-once", "fired", "none")
    }
}
do {  // 子音始まりの送り仮名：k では出ず、u で「く」が確定した時に出る
    let e = freshEngine()
    _ = type(e, "Uta")
    let rk = e.handle(.char("K"))
    switch rk.action {
    case .none: check("auto-face-cons-pending", "none", "none")
    default: check("auto-face-cons-pending", "fired", "none")
    }
    let ru = e.handle(.char("u"))
    switch ru.action {
    case .openFaces(let y): check("auto-face-cons", y, "うた")
    default: check("auto-face-cons", "none", "うた")
    }
    check("auto-face-cons-commit", e.commitFromFace("歌"), "歌く")
}
do {  // 「:」＝送り仮名の合図＋「っ」（2026-12-03）。貯めたら面を出す
    let e = freshEngine()
    _ = e.handle(.char("I"))
    let r = e.handle(.char(":"))
    switch r.action {
    case .openFaces(let y): check("colon-face", y, "い")
    default: check("colon-face", "none", "い")
    }
    check("colon-marked", e.markedText(), "▽いっ")
    check("colon-commit", e.commitFromFace("言"), "言っ")
    // 通常モードでは ";" も ":" も従来どおり「っ」（本人の my.rule）
    check("semicolon-normal", type(freshEngine(), ";"), "っ")
    check("colon-normal", type(freshEngine(), ":"), "っ")
}
do {  // 特殊鍵盤の呼び出し（fj／jf／dk／kd／kf）。my.rule の漢直は使わない
    let e = freshEngine()
    _ = e.handle(.char("f"))
    let r = e.handle(.char("j"))
    switch r.action {
    case .openSpecial(let kind): check("special-fj", kind, "fj")
    default: check("special-fj", "none", "fj")
    }
    check("special-fj-nocommit", type(freshEngine(), "fj"), "")
    check("special-dk-nocommit", type(freshEngine(), "dk"), "")
    check("special-kd-nocommit", type(freshEngine(), "kd"), "")
}
do {  // Shift の離し遅れ（ToRi の O が大文字で届く）と取りこぼし（2026-12-04 本人報告）
    let e = freshEngine()
    for c in "ToRi" { _ = e.handle(.char(c)) }
    check("shift-lag-ToRi", e.markedText(), "▽とり")
    let e2 = freshEngine()
    for c in "TOri" { _ = e2.handle(.char(c)) }
    check("shift-lag-TOri", e2.markedText(), "▽とり")
    // 読みが仮名になった後の大文字は、従来どおり送り仮名の始まり
    let e3 = freshEngine()
    for c in "UtaU" { _ = e3.handle(.char(c)) }
    check("okuri-after-kana", e3.markedText(), "▽うたう")
}
do {  // 案2：読みが母音1仮名の時、同音母音の大文字は読みの続き（2026-12-04 本人決定）
    let e = freshEngine()
    var lastAction = ""
    for c in "OOI" {
        let r = e.handle(.char(c))
        if case .openFaces(let y) = r.action { lastAction = y }
    }
    check("vowel-oo-reading", lastAction, "おお")
    check("vowel-oo-marked", e.markedText(), "▽おおい")
    // 「言い」の打ち方が変わる（語幹 い＋送り い → 読み いい になる。本人了承済み）
    let e2 = freshEngine()
    for c in "II" { _ = e2.handle(.char(c)) }
    check("vowel-ii-reading", e2.triangleReading, "いい")
    // 違う母音は従来どおり送り仮名（追う＝お＋う は無傷）
    let e3 = freshEngine()
    for c in "OU" { _ = e3.handle(.char(c)) }
    check("vowel-ou-okuri", e3.markedText(), "▽おう")
    check("vowel-ou-reading", e3.triangleReading, "お")
}
do {  // 絞り込み読みの変換（コントローラの適用・表示が使う）
    let e = freshEngine()
    check("narrow-kan", e.kanaFromRomaji("kan", finalize: true).committed, "かん")
    let disp = e.kanaFromRomaji("kan", finalize: false)
    check("narrow-disp", disp.committed + disp.rest, "かn")
    check("narrow-ky", e.kanaFromRomaji("ky", finalize: true).committed, "")
}
do {  // 送り仮名が無ければ自動面出しはしない（読みの終わりは Space で示す）
    let e = freshEngine()
    var fired = false
    for c in "Haru" {
        if case .openFaces = e.handle(.char(c)).action { fired = true }
    }
    check("auto-face-none-without-okuri", fired ? "t" : "f", "f")
}

// --- 第4段：Abbrev と単語登録 ---
do {  // Abbrev の入口と表示、Space で候補面の依頼が出る
    let e = freshEngine()
    _ = e.handle(.char("/"))
    check("abbrev-on", e.abbrevActive ? "t" : "f", "t")
    _ = type(e, "tj")
    check("abbrev-marked", e.markedText(), "▽tj")
    let r = e.handle(.space)
    check("abbrev-space-action", actionDesc(r.action), "openAbbrevFaces:tj")
}
do {  // Abbrev の Enter は略語そのまま、Esc は取り消し、BS は末尾を消して空なら抜ける
    let e = freshEngine()
    _ = e.handle(.char("/")); _ = type(e, "tj")
    let r = e.handle(.enter)
    check("abbrev-enter", r.committed, "tj")
    check("abbrev-enter-off", e.abbrevActive ? "t" : "f", "f")
    let e2 = freshEngine()
    _ = e2.handle(.char("/")); _ = type(e2, "tj")
    _ = e2.handle(.escape)
    check("abbrev-esc", e2.markedText(), "")
    let e3 = freshEngine()
    _ = e3.handle(.char("/")); _ = type(e3, "tj")
    _ = e3.handle(.backspace)
    check("abbrev-bs", e3.markedText(), "▽t")
    _ = e3.handle(.backspace)
    _ = e3.handle(.backspace)
    check("abbrev-bs-off", e3.abbrevActive ? "t" : "f", "f")
}
do {  // 登録の基本：打ったかなは文書でなくバッファへ、Enter で確定
    let e = freshEngine()
    e.beginRegistration(abbrev: "tj")
    check("reg-on", e.isRegistering ? "t" : "f", "t")
    let out = type(e, "terai")
    check("reg-diverted", out, "")
    check("reg-buffer", e.registrationBuffer, "てらい")
    check("reg-marked", e.markedText(), "【登録 tj】てらい")
    let r = e.handle(.enter)
    check("reg-commit", r.committed, "てらい")
    check("reg-action", actionDesc(r.action), "registered:tj=てらい")
    check("reg-off", e.isRegistering ? "t" : "f", "f")
}
do {  // 登録中の▽変換（面で選んだ漢字がバッファへ入る流れを再現）
    let e = freshEngine()
    e.beginRegistration(abbrev: "uta")
    _ = type(e, "Uta")
    check("reg-tri-marked", e.markedText(), "【登録 uta】▽うた")
    e.appendToRegistration(e.commitFromFace("歌"))
    let r = e.handle(.enter)
    check("reg-tri-word", r.committed, "歌")
    check("reg-tri-action", actionDesc(r.action), "registered:uta=歌")
}
do {  // 再帰的登録：登録の中で / → 入れ子の登録 → 外側へ戻る
    let e = freshEngine()
    e.beginRegistration(abbrev: "a")
    _ = type(e, "ka")
    _ = e.handle(.char("/"))
    _ = type(e, "b")
    let sp = e.handle(.space)
    check("reg-nest-action", actionDesc(sp.action), "openAbbrevFaces:b")
    e.beginRegistration(abbrev: "b")
    check("reg-depth", "\(e.registrationDepth)", "2")
    _ = type(e, "ki")
    let inner = e.handle(.enter)
    check("reg-nest-inner-action", actionDesc(inner.action), "registered:b=き")
    check("reg-nest-inner-commit", inner.committed, "")
    check("reg-nest-buffer", e.registrationBuffer, "かき")
    let outer = e.handle(.enter)
    check("reg-nest-outer", outer.committed, "かき")
    check("reg-nest-outer-action", actionDesc(outer.action), "registered:a=かき")
}
do {  // 登録の取り消し、バッファの BS、変換できない文字（数字）の素通し
    let e = freshEngine()
    e.beginRegistration(abbrev: "x")
    _ = type(e, "ka")
    _ = e.handle(.escape)
    check("reg-esc", e.isRegistering ? "t" : "f", "f")
    let e2 = freshEngine()
    e2.beginRegistration(abbrev: "d")
    _ = type(e2, "3")
    check("reg-digit", e2.registrationBuffer, "3")
    _ = type(e2, "ka")
    _ = e2.handle(.backspace)  // 未確定が無いのでバッファ側を消す
    check("reg-bs", e2.registrationBuffer, "3")
    let r = e2.handle(.enter)
    check("reg-bs-word", r.committed, "3")
}
do {  // 登録中の英字モード：文字はバッファへ入り、Ctrl+J でかなに戻れる
    let e = freshEngine()
    e.beginRegistration(abbrev: "en")
    _ = e.handle(.char("l"))
    checkMode("reg-ascii", e.mode, .ascii)
    _ = type(e, "abc")
    check("reg-ascii-buffer", e.registrationBuffer, "abc")
    _ = e.handle(.ctrlJ)
    let r = e.handle(.enter)
    check("reg-ascii-word", r.committed, "abc")
}
do {  // ユーザー辞書：登録・候補の順序・保存と読み直し
    let path = "/tmp/mamakaze-user-dict-test.txt"
    try? FileManager.default.removeItem(atPath: path)
    let d = MamakazeUserDictionary(filePath: path)
    check("dict-empty", "\(d.candidates(for: "tj").count)", "0")
    d.register(key: "tj", word: "寺井淳")
    d.register(key: "tj", word: "寺井 淳")
    d.register(key: "tj", word: "寺井淳")  // 重複は先頭へ寄せて1件に
    check("dict-cands", d.candidates(for: "tj").joined(separator: ","), "寺井淳,寺井 淳")
    let d2 = MamakazeUserDictionary(filePath: path)
    check("dict-reload", d2.candidates(for: "tj").joined(separator: ","), "寺井淳,寺井 淳")
    // 0.33：削除（削除モード用）。1件消し、最後の1件でキーごと消える、保存される
    d2.remove(key: "tj", word: "寺井 淳")
    check("dict-remove-one", d2.candidates(for: "tj").joined(separator: ","), "寺井淳")
    d2.remove(key: "tj", word: "寺井淳")
    check("dict-remove-last", "\(d2.candidates(for: "tj").count)", "0")
    let d3 = MamakazeUserDictionary(filePath: path)
    check("dict-remove-persist", "\(d3.candidates(for: "tj").count)", "0")
    d3.remove(key: "tj", word: "無い単語")  // 無いキーの削除は無事に素通り
    check("dict-remove-missing", "\(d3.candidates(for: "tj").count)", "0")
    try? FileManager.default.removeItem(atPath: path)
}

// --- 0.30b：矢印（AquaSKK 基本表）と、変換できない綴りでのジャム解消 ---
do {  // 矢印4種と、文の中での zl
    let e = freshEngine()
    check("arrow-zl", type(e, "zl"), "→")
    check("arrow-zh", type(e, "zh"), "←")
    check("arrow-zj", type(e, "zj"), "↓")
    check("arrow-zk", type(e, "zk"), "↑")
    let e2 = freshEngine()
    check("arrow-mid", type(e2, "kazl"), "か→")
}
do {  // 基本表に無い綴り：先頭文字は生で出て、後ろは通常どおり変換される（詰まらない）
    let e = freshEngine()
    check("jam-bca", type(e, "bca"), "bか")
    check("jam-pending", e.pending, "")
    let e2 = freshEngine()
    _ = type(e2, "bc")
    check("jam-then-kana", type(e2, "a"), "か")
}

// --- 0.30c：制御文字・数字は変換で吐かず、アプリへ渡す（0.30b の回帰の固定） ---
do {  // Ctrl+F／N／P は committed にならず handled=false（アプリ側のカーソル移動が効く）
    let e = freshEngine()
    for (label, ch) in [("ctrl-f", "\u{06}"), ("ctrl-n", "\u{0E}"), ("ctrl-p", "\u{10}")] {
        let r = e.handle(.char(ch.first!))
        check(label + "-committed", r.committed, "")
        check(label + "-handled", r.handled ? "t" : "f", "f")
    }
    let r3 = e.handle(.char("3"))
    check("digit-committed", r3.committed, "")
    check("digit-handled", r3.handled ? "t" : "f", "f")
}

// --- 0.31：Shift+, （<）→ ・（本人の my.rule にも同規則。<fu 等の一族の起点を
// 兼ねるため、単独では未確定で待ち、確定時に ・ になる） ---
do {
    let e = freshEngine()
    check("shift-comma", type(e, "<") + e.flush(), "・")
    let e2 = freshEngine()
    check("shift-comma-mid", type(e2, "ka<na"), "か・な")
}

// --- 0.31：Abbrev 単独候補プレビュー（入口はコントローラの振り分けを模す） ---
do {  // 文字キー＝候補を確定＋その文字を持ち越し
    let e = freshEngine()
    _ = e.handle(.char("/")); _ = e.handle(.char("t")); _ = e.handle(.char("j"))
    e.beginAbbrevPreview(abbrev: "tj", word: "寺井淳")
    check("preview-marked", e.markedText(), "▽寺井淳")
    let r = e.handle(.char("k"))
    check("preview-carry-committed", r.committed, "寺井淳")
    check("preview-carry-marked", e.markedText(), "k")
    check("preview-carry-flush", type(e, "aze"), "かぜ")
}
do {  // Enter＝候補を確定
    let e = freshEngine()
    e.beginAbbrevPreview(abbrev: "tj", word: "寺井淳")
    let r = e.handle(.enter)
    check("preview-enter", r.committed, "寺井淳")
    check("preview-enter-marked", e.markedText(), "")
}
do {  // Space＝その略語の登録へ
    let e = freshEngine()
    e.beginAbbrevPreview(abbrev: "tj", word: "寺井淳")
    _ = e.handle(.space)
    check("preview-space-registering", e.isRegistering ? "t" : "f", "t")
    check("preview-space-marked", e.markedText(), "【登録 tj】")
    _ = e.handle(.escape)  // 登録を取り消して戻る
    check("preview-space-cancel", e.isRegistering ? "t" : "f", "f")
}
do {  // Esc／BS＝略語入力に戻る
    let e = freshEngine()
    e.beginAbbrevPreview(abbrev: "tj", word: "寺井淳")
    _ = e.handle(.escape)
    check("preview-esc-marked", e.markedText(), "▽tj")
    let e2 = freshEngine()
    e2.beginAbbrevPreview(abbrev: "tj", word: "寺井淳")
    _ = e2.handle(.backspace)
    check("preview-bs-marked", e2.markedText(), "▽tj")
}
do {  // プレビューからの持ち越しで ▽ にも入れる
    let e = freshEngine()
    e.beginAbbrevPreview(abbrev: "tj", word: "寺井淳")
    let r = e.handle(.char("K"))
    check("preview-carry-triangle", r.committed, "寺井淳")
    check("preview-carry-triangle-marked", e.markedText(), "▽k")
}

do {  // 入力の合間の my.rule 再読み込み（0.34）：同じエンジンが次の打鍵で新しい規則に追いつく
    let dir = NSTemporaryDirectory() + "mmreload-test"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let path = dir + "/my.rule"
    try? "".write(toFile: path, atomically: true, encoding: .utf8)
    let e = MamakazeEngine(ruleFilePath: path)
    check("reload-before", type(e, "gw") + e.flush(), "gw")   // 規則が無いので素通り
    if let data = "gw,語,語,gw\n".data(using: .japaneseEUC) {
        try? data.write(to: URL(fileURLWithPath: path))
        // 更新時刻を確実に進める（同一秒の書き換えで時刻が変わらない場合の備え）
        try? FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(2)], ofItemAtPath: path)
        check("reload-after", type(e, "gw") + e.flush(), "語")
    }
}
do {  // 再読み込みで「変更」と「削除」も効くか（0.34a）：追加だけ効いて
      // 削除が残る事故があったため、3種をまとめて確認する
    let dir = NSTemporaryDirectory() + "mmreload-test2"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let path = dir + "/my.rule"
    func writeRules(_ text: String, _ bump: TimeInterval) {
        if let data = text.data(using: .japaneseEUC) {
            try? data.write(to: URL(fileURLWithPath: path))
            try? FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(bump)], ofItemAtPath: path)
        }
    }
    writeRules("gw,語,語,gw\nhb,葉,葉,hb\n", 0)
    let e = MamakazeEngine(ruleFilePath: path)
    check("reload2-v1-gw", type(e, "gw") + e.flush(), "語")
    check("reload2-v1-hb", type(e, "hb") + e.flush(), "葉")
    // v2：gw は 川 へ変更、hb は削除、新規に zz→山 を追加
    writeRules("gw,川,川,gw\nzz,山,山,zz\n", 2)
    check("reload2-v2-change", type(e, "gw") + e.flush(), "川")
    check("reload2-v2-delete", type(e, "hb") + e.flush(), "hb")   // 消えていれば素通り
    check("reload2-v2-add", type(e, "zz") + e.flush(), "山")
}

// MARK: - AZIK の層（第C段の追加決定、2026-12-21）
// azik.rule は、同梱ファイルの写しを /tmp/azik.rule に置いて使う
do {
    let noRule = "/tmp/tests-mamakaze-no-rule.rule"
    // 基本表のみ：ds／ms は AZIK の特殊拡張なので出ない（生文字のまま）
    let e1 = MamakazeEngine(ruleFilePath: noRule)
    check("azik-off-ds", type(e1, "ds") + e1.flush(), "ds")
    let e2 = MamakazeEngine(ruleFilePath: noRule)
    check("azik-off-ms", type(e2, "ms") + e2.flush(), "ms")
    // 矢印は基本表に残る
    let e3 = MamakazeEngine(ruleFilePath: noRule)
    check("azik-off-zh", type(e3, "zh") + e3.flush(), "←")
    // ；は基本表では全角セミコロンのまま
    let e4 = MamakazeEngine(ruleFilePath: noRule)
    check("azik-off-semicolon", type(e4, ";") + e4.flush(), "；")
    // AZIK 有効：ds／ms／;（っ）／kz（かん）／kq（かい）が出る
    let a1 = MamakazeEngine(ruleFilePath: noRule, azikEnabled: true, azikRulePath: "/tmp/azik.rule")
    check("azik-on-ds", type(a1, "ds") + a1.flush(), "です")
    let a2 = MamakazeEngine(ruleFilePath: noRule, azikEnabled: true, azikRulePath: "/tmp/azik.rule")
    check("azik-on-ms", type(a2, "ms") + a2.flush(), "ます")
    let a3 = MamakazeEngine(ruleFilePath: noRule, azikEnabled: true, azikRulePath: "/tmp/azik.rule")
    check("azik-on-semicolon", type(a3, ";") + a3.flush(), "っ")
    let a4 = MamakazeEngine(ruleFilePath: noRule, azikEnabled: true, azikRulePath: "/tmp/azik.rule")
    check("azik-on-kz", type(a4, "kz") + a4.flush(), "かん")
    let a5 = MamakazeEngine(ruleFilePath: noRule, azikEnabled: true, azikRulePath: "/tmp/azik.rule")
    check("azik-on-kq", type(a5, "kq") + a5.flush(), "かい")
    // AZIK 有効時は zh が AZIK の読み（ずう）になる（矢印は基本表＝AZIK 無効時）
    let a6 = MamakazeEngine(ruleFilePath: noRule, azikEnabled: true, azikRulePath: "/tmp/azik.rule")
    check("azik-on-zh", type(a6, "zh") + a6.flush(), "ずう")
    // 層の順序：my.rule が最後に勝つ（my.rule の ds は AZIK 無効でも効く）
    let m1 = MamakazeEngine(ruleFilePath: rulePath)
    check("azik-layer-myrule-ds", type(m1, "ds") + m1.flush(), "です")
    // 切り替え：setAzikEnabled で規則が組み直される
    let s1 = MamakazeEngine(ruleFilePath: noRule, azikEnabled: false, azikRulePath: "/tmp/azik.rule")
    s1.setAzikEnabled(true)
    check("azik-switch-on", type(s1, "ds") + s1.flush(), "です")
    s1.setAzikEnabled(false)
    check("azik-switch-off", type(s1, "ds") + s1.flush(), "ds")
}

// --- コード表とコードモード（スタック21） ---
do {
    // テスト用の小さい表（T-Code の実物から qa＝収、fh＝愛、
    // TUT の実物から qty＝智 を借りた。1打鍵の q は別表）
    let ruleText = """
        # test code table
        qa,収,収,,
        fh,愛,愛,,
        qty,智,智,,
        q,“,“,,
        """
    let table = CodeTable(name: "tcode", ruleText: ruleText)!
    check("code-entries", "\(table.entries.count)", "3")
    check("code-annex-count", "\(table.annex.count)", "1")
    check("code-annex-q", table.annex["q"] ?? "", "“")
    check("code-display", table.displayName, "T-Code")
    check("code-stroke-prefix", table.stroke("q") == .prefix ? "p" : "x", "p")
    check("code-stroke-entry", table.stroke("qa") == .entry("収") ? "e" : "x", "e")
    check("code-stroke-3", table.stroke("qty") == .entry("智") ? "e" : "x", "e")
    check("code-stroke-dead", table.stroke("qz") == .dead ? "d" : "x", "d")
    // ガイド面（JSON 無しはトライ導出）：a で収、t は続き（qty）の印
    let guide = table.guideFace(forStrokes: "q")!
    let posA = CodeTable.guideKeyOrder.firstIndex(of: "a")!
    let posT = CodeTable.guideKeyOrder.firstIndex(of: "t")!
    let posZ = CodeTable.guideKeyOrder.firstIndex(of: "z")!
    check("code-guide-a", guide.cells[posA], "収")
    check("code-guide-t", guide.cells[posT], "▸")
    check("code-guide-z", guide.cells[posZ], "")
    check("code-guide-title", guide.title, "T-Code：q")
    // ガイド面 JSON を読むと、見出しとセルが JSON 側になる
    let json = """
        {"format":"utakaze.kana-layout","version":1,
         "faces":[{"id":"f-Q","name":"q の面 (第2打鍵)","access":{"type":"prefix","key":"Q"}}],
         "assign":{"f-Q":{"A":{"out":"収","commit":true},"T":{"action":"shift","to":"f-Q-T"}}}}
        """
    let table2 = CodeTable(name: "tcode", ruleText: ruleText)!
    check("code-guide-json-load", table2.loadGuide(data: Data(json.utf8)) ? "y" : "n", "y")
    let guide2 = table2.guideFace(forStrokes: "q")!
    check("code-guide-json-title", guide2.title, "q の面 (第2打鍵)")
    check("code-guide-json-a", guide2.cells[posA], "収")
    check("code-guide-json-t", guide2.cells[posT], "▸")
    // 別表の面
    let annex = table.annexFace()!
    let posQ = CodeTable.guideKeyOrder.firstIndex(of: "q")!
    check("code-annex-face", annex.cells[posQ], "“")
    check("code-annex-title", annex.title, "T-Code 別表")
    // 第1ストロークの面（詩風0.3d）：ひらがなの割当が無い表では出ない
    check("code-idle-none", table.firstStrokeFace() == nil ? "y" : "n", "y")
    // TUT 式の小さい表：ひらがなは r（あ行）・e（か行）・s（さ行）だけ。
    // 数字段（1a＝数）と Z 段（za＝漢）はエントリがあっても
    // ひらがなが無いので落ち、Q 段と A 段だけが残る
    let tutRule = """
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
        """
    let tutTable = CodeTable(name: "tut", ruleText: tutRule)!
    let idle = tutTable.firstStrokeFace()!
    check("tut-idle-title", idle.title, "TUT")
    check("tut-idle-keys", String(idle.keyOrder), "qwertyuiopasdfghjkl;")
    check("tut-idle-rows", "\(idle.rowCounts)", "[10, 10]")
    check("tut-idle-cell-count", "\(idle.cells.count)", "20")
    check("tut-idle-cell-q", idle.cells[0], "▸")
    // 色分け（調パネルと同じ分類の延長）：r は母音、e は清音行、
    // ひらがなの無い q は分類なし
    let idlePosR = idle.keyOrder.firstIndex(of: "r")!
    let idlePosE = idle.keyOrder.firstIndex(of: "e")!
    let idlePosQ = idle.keyOrder.firstIndex(of: "q")!
    check("tut-idle-style-r", "\(idle.styles[idlePosR])", "vowel")
    check("tut-idle-style-e", "\(idle.styles[idlePosE])", "seion")
    check("tut-idle-style-q", "\(idle.styles[idlePosQ])", "plain")
    // 五十音の行ラベル（詩風0.3e、スタック23）：ひらがなの割当を持つ
    // キーは「▸」でなく、そのキーが率いる行を「X行」の形で出す。
    // ひらがなの無い q は従来どおり「▸」
    let idlePosS = idle.keyOrder.firstIndex(of: "s")!
    check("tut-idle-cell-r", idle.cells[idlePosR], "あ行")
    check("tut-idle-cell-e", idle.cells[idlePosE], "か行")
    check("tut-idle-cell-s", idle.cells[idlePosS], "さ行")
    // 行の振り分け：濁音は清音の行、っ はた行、ん は独立
    check("gojuon-ga", CodeTable.gojuonGroup(of: "が") ?? "", "か")
    check("gojuon-pa", CodeTable.gojuonGroup(of: "ぱ") ?? "", "は")
    check("gojuon-tsu", CodeTable.gojuonGroup(of: "っ") ?? "", "た")
    check("gojuon-n", CodeTable.gojuonGroup(of: "ん") ?? "", "ん")
    check("gojuon-kanji", CodeTable.gojuonGroup(of: "漢") ?? "nil", "nil")
    // 複数行にまたがるキー（な行＋ん）は「・」でつないで全部出す
    let fRule = """
        fk,な,な,,
        fi,に,に,,
        fu,ぬ,ぬ,,
        fh,ね,ね,,
        fj,の,の,,
        fl,ん,ん,,
        """
    let fIdle = CodeTable(name: "tut", ruleText: fRule)!.firstStrokeFace()!
    check("tut-idle-f-keys", String(fIdle.keyOrder), "asdfghjkl;")
    check("tut-idle-f-cell", fIdle.cells[fIdle.keyOrder.firstIndex(of: "f")!], "な行・ん")
    check("tut-idle-f-style", "\(fIdle.styles[fIdle.keyOrder.firstIndex(of: "f")!])", "seion")

    let noRule = "/tmp/tests-mamakaze-no-rule.rule"
    func codeEngine() -> MamakazeEngine {
        MamakazeEngine(ruleFilePath: noRule, codeTable: table)
    }
    // 選択＝モード（2026-12-25 本人決定）：コード表つきで作った
    // エンジンは最初からコードモードで、2打鍵で即確定する
    let e1 = codeEngine()
    check("code-mode-from-start", e1.codeMode ? "t" : "f", "t")
    check("code-qa", type(e1, "qa"), "収")
    check("code-still-in", e1.codeMode ? "t" : "f", "t")
    check("code-fh", type(e1, "fh"), "愛")
    // 3打鍵（TUT 式）
    let e2 = codeEngine()
    check("code-qty", type(e2, "qty"), "智")
    // 未確定表示は【表名】＋打鍵列
    let e3 = codeEngine()
    _ = type(e3, "q")
    check("code-marked", e3.markedText(), "【T-Code】q")
    // 行き止まりはビープして打鍵列を空に戻す（モードは継続）
    let e4 = codeEngine()
    _ = type(e4, "q")
    let dead = e4.handle(.char("z"))
    check("code-dead-action", actionDesc(dead.action), "beep")
    check("code-dead-strokes", e4.codeStrokes, "")
    check("code-dead-still", e4.codeMode ? "t" : "f", "t")
    // BS：打鍵列を削る。空の BS はアプリへ素通し（モードは継続）
    let e5 = codeEngine()
    _ = type(e5, "q")
    _ = e5.handle(.backspace)
    check("code-bs-strokes", e5.codeStrokes, "")
    check("code-bs-still", e5.codeMode ? "t" : "f", "t")
    let bsEmpty = e5.handle(.backspace)
    check("code-bs-passthrough", bsEmpty.handled ? "t" : "f", "f")
    check("code-bs-still2", e5.codeMode ? "t" : "f", "t")
    // Esc は打鍵列を捨てるだけ（モードは継続）
    let e6 = codeEngine()
    _ = type(e6, "q")
    _ = e6.handle(.escape)
    check("code-esc-strokes", e6.codeStrokes, "")
    check("code-esc-still", e6.codeMode ? "t" : "f", "t")
    // Enter は打鍵列を捨てて素通し（モードは継続）
    let e6b = codeEngine()
    _ = type(e6b, "q")
    let enterResult = e6b.handle(.enter)
    check("code-enter-passthrough", enterResult.handled ? "t" : "f", "f")
    check("code-enter-strokes", e6b.codeStrokes, "")
    check("code-enter-still", e6b.codeMode ? "t" : "f", "t")
    // Ctrl+J は打鍵列を捨てるだけ（モードは継続）
    let e6c = codeEngine()
    _ = type(e6c, "q")
    _ = e6c.handle(.ctrlJ)
    check("code-ctrlj-strokes", e6c.codeStrokes, "")
    check("code-ctrlj-still", e6c.codeMode ? "t" : "f", "t")
    // 風呼び出し：大文字で▽へ出て、▽を抜けるとコードモードへ戻る
    let e7 = codeEngine()
    _ = e7.handle(.char("K"))
    check("code-kaze-mode", e7.codeMode ? "t" : "f", "f")
    check("code-kaze-tri", e7.triangleActive ? "t" : "f", "t")
    _ = e7.handle(.escape)
    check("code-kaze-return", e7.codeMode ? "t" : "f", "t")
    // 風呼び出しの▽では、読みの構築もコード表のまま（詩風0.3b、
    // 普遍ルール）。Qa の打鍵でエントリ出力「収」が読みとして組まれ、
    // そのまま確定する。確定してもコードモードへ戻る
    let e7b = codeEngine()
    _ = e7b.handle(.char("Q"))
    check("code-kaze-marked", e7b.markedText(), "▽q")
    _ = e7b.handle(.char("a"))
    check("code-kaze-reading", e7b.triangleReading, "収")
    check("code-kaze-commit", e7b.commitTriangleAsKana(), "収")
    check("code-kaze-commit-return", e7b.codeMode ? "t" : "f", "t")
    // 打鍵列が空の Space は別表を開く
    let e8 = codeEngine()
    let sp = e8.handle(.space)
    check("code-space-annex", actionDesc(sp.action), "openCodeAnnex")
    // cd は入り口ではなくなった：c も d も行き止まりとして処理され、
    // 何も確定せず、モードは継続する
    let e8b = codeEngine()
    check("code-cd-not-entry", type(e8b, "cd"), "")
    check("code-cd-strokes", e8b.codeStrokes, "")
    check("code-cd-still", e8b.codeMode ? "t" : "f", "t")
    // コード表が無いエンジンでは cd は通常の変換に流れる
    let e9 = MamakazeEngine(ruleFilePath: noRule)
    _ = type(e9, "cd")
    check("code-no-table", e9.codeMode ? "t" : "f", "f")
    // setCodeTable の付け外しにモードが付いてくる
    let e10 = MamakazeEngine(ruleFilePath: noRule)
    check("code-set-none", e10.codeMode ? "t" : "f", "f")
    e10.setCodeTable(table)
    check("code-set-on", e10.codeMode ? "t" : "f", "t")
    e10.setCodeTable(nil)
    check("code-set-off", e10.codeMode ? "t" : "f", "f")
}

print("\(checks - failures)/\(checks) passed")
if failures > 0 { exit(1) }
