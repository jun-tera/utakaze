import Foundation

// ローマ字→ひらがな変換（第5段 v0.15 で本格化）。
// 第1段プロトタイプ（prototype/engine.py）の表を土台に、一般的な綴り（si/ti/hu 等）、
// 拗音の別綴り（sya/tya 等）、外来音（fa/va/thi 等）、小書き（xa/la 等）を足した。
// 促音は子音の重ねと「tch」、撥音は n の文脈処理（v0.20 の規則：nn＝ん）と m＋b/p/m。
// 本人の個人設定（2026-11-30）：「ds」→「です」「ms」→「ます」の短縮を表に入れてある。
// 詩風化の際はこの 2 件を切る（2026-12-01 本人指示。汚い処理の行き先は儘風）
//
// 変換は「確定できた分のかな＋未確定の残りローマ字」を返す。残りは次の打鍵で
// 決まる部分（末尾の子音、拗音の途中、末尾の n 等）。呼び出し側は現在の区間の
// ローマ字を丸ごと保持して毎打鍵この関数にかけ直すので、先読みが効く。
// 撥音の規則（v0.20、本人の指定）：「nn」は2文字で「ん」になる
// （sonna→そんあ、sonnna→そんな、sona→そな、ba'jonnappu→バージョンアップ）。

enum Romaji {
    // 儘風モデルの中核（MamakazeEngine）も基本表として参照する
    // （第C段 C1。儘風側では l 始まりを除いて使う）
    static let table: [String: String] = [
        "a": "あ", "i": "い", "u": "う", "e": "え", "o": "お",
        "ka": "か", "ki": "き", "ku": "く", "ke": "け", "ko": "こ",
        "sa": "さ", "si": "し", "shi": "し", "su": "す", "se": "せ", "so": "そ",
        "ta": "た", "ti": "ち", "chi": "ち", "tu": "つ", "tsu": "つ", "te": "て", "to": "と",
        "na": "な", "ni": "に", "nu": "ぬ", "ne": "ね", "no": "の",
        "ha": "は", "hi": "ひ", "hu": "ふ", "fu": "ふ", "he": "へ", "ho": "ほ",
        "ma": "ま", "mi": "み", "mu": "む", "me": "め", "mo": "も",
        "ya": "や", "yu": "ゆ", "yo": "よ",
        "ra": "ら", "ri": "り", "ru": "る", "re": "れ", "ro": "ろ",
        "wa": "わ", "wi": "ゐ", "we": "ゑ", "wo": "を",
        "ga": "が", "gi": "ぎ", "gu": "ぐ", "ge": "げ", "go": "ご",
        "za": "ざ", "zi": "じ", "ji": "じ", "zu": "ず", "ze": "ぜ", "zo": "ぞ",
        "da": "だ", "di": "ぢ", "du": "づ", "de": "で", "do": "ど",
        "ds": "です", "ms": "ます",
        "ba": "ば", "bi": "び", "bu": "ぶ", "be": "べ", "bo": "ぼ",
        "pa": "ぱ", "pi": "ぴ", "pu": "ぷ", "pe": "ぺ", "po": "ぽ",
        "ca": "か", "ci": "し", "cu": "く", "ce": "せ", "co": "こ",
        "kya": "きゃ", "kyu": "きゅ", "kyo": "きょ",
        "sya": "しゃ", "syu": "しゅ", "syo": "しょ",
        "sha": "しゃ", "shu": "しゅ", "sho": "しょ", "she": "しぇ",
        "tya": "ちゃ", "tyu": "ちゅ", "tyo": "ちょ",
        "cha": "ちゃ", "chu": "ちゅ", "cho": "ちょ", "che": "ちぇ",
        "nya": "にゃ", "nyu": "にゅ", "nyo": "にょ",
        "hya": "ひゃ", "hyu": "ひゅ", "hyo": "ひょ",
        "mya": "みゃ", "myu": "みゅ", "myo": "みょ",
        "rya": "りゃ", "ryu": "りゅ", "ryo": "りょ",
        "gya": "ぎゃ", "gyu": "ぎゅ", "gyo": "ぎょ",
        "ja": "じゃ", "ju": "じゅ", "jo": "じょ", "je": "じぇ",
        "jya": "じゃ", "jyu": "じゅ", "jyo": "じょ",
        "zya": "じゃ", "zyu": "じゅ", "zyo": "じょ",
        "bya": "びゃ", "byu": "びゅ", "byo": "びょ",
        "pya": "ぴゃ", "pyu": "ぴゅ", "pyo": "ぴょ",
        "dya": "ぢゃ", "dyu": "ぢゅ", "dyo": "ぢょ",
        "fa": "ふぁ", "fi": "ふぃ", "fe": "ふぇ", "fo": "ふぉ",
        "fya": "ふゃ", "fyu": "ふゅ", "fyo": "ふょ",
        "va": "ゔぁ", "vi": "ゔぃ", "vu": "ゔ", "ve": "ゔぇ", "vo": "ゔぉ",
        "vya": "ゔゃ", "vyu": "ゔゅ", "vyo": "ゔょ",
        "thi": "てぃ", "thu": "てゅ", "dhi": "でぃ", "dhu": "でゅ",
        "xa": "ぁ", "xi": "ぃ", "xu": "ぅ", "xe": "ぇ", "xo": "ぉ",
        "xya": "ゃ", "xyu": "ゅ", "xyo": "ょ", "xwa": "ゎ", "xtu": "っ",
        "xka": "ヵ", "xke": "ヶ",
        "la": "ぁ", "li": "ぃ", "lu": "ぅ", "le": "ぇ", "lo": "ぉ",
        "lya": "ゃ", "lyu": "ゅ", "lyo": "ょ", "lwa": "ゎ", "ltu": "っ",
        "lka": "ヵ", "lke": "ヶ",
    ]

    /// 表のキーの接頭辞になりうる2文字（未確定かどうかの判定用）
    private static let livePrefixes: Set<String> = {
        var s = Set<String>()
        for k in table.keys where k.count >= 2 { s.insert(String(k.prefix(2))) }
        return s
    }()

    /// 変換できた分のかなと、未変換の残りローマ字を返す。
    static func toKana(_ input: String) -> (kana: String, rest: String) {
        let chars = Array(input)
        var kana = ""
        var i = 0
        while i < chars.count {
            let c = chars[i]
            let remaining = chars.count - i
            // 撥音：n の処理（v0.20 で規則変更、本人の指定）
            //   「nn」は2文字で「ん」（両方の n を消費する）：
            //   sonna→そんあ、sonnna→そんな、sona→そな。
            //   n＋子音は「ん」、末尾の n は保留、n＋母音・y は「な」行として通常処理。
            //   旧オプション nRunCollapse はこの規則に置き換えて廃止。
            if c == "n" {
                if remaining == 1 { break }   // 保留（次の打鍵で「な」行か「ん」か決まる）
                let d = chars[i + 1]
                if d == "n" {
                    kana += "ん"
                    i += 2
                    continue
                }
                if !"aiueoy".contains(d) {
                    kana += "ん"
                    i += 1
                    continue
                }
                // na／ni／nya 等は通常の最長一致で処理する
            }
            // 促音：同じ子音が重なったら「っ」（母音と n は除く）
            if !"aiueon".contains(c), remaining >= 2, chars[i + 1] == c {
                kana += "っ"
                i += 1
                continue
            }
            // 促音：tch（まっちゃ等）。"tc" で終わっていたら未確定として保留
            if c == "t", remaining >= 2, chars[i + 1] == "c" {
                if remaining == 2 { break }
                if chars[i + 2] == "h" {
                    kana += "っ"
                    i += 1
                    continue
                }
            }
            // 撥音：m の後が b／p／m なら「ん」（shimbun 等）。mm は促音が先に処理する
            if c == "m", remaining >= 2, "bpm".contains(chars[i + 1]) {
                kana += "ん"
                i += 1
                continue
            }
            // 最長一致
            var matched = false
            for len in stride(from: min(3, remaining), through: 1, by: -1) {
                let head = String(chars[i ..< i + len])
                if let k = table[head] {
                    kana += k
                    i += len
                    matched = true
                    break
                }
            }
            if matched { continue }
            // 先頭の文字が今は決まらない場合
            if remaining == 1 { break }   // 末尾の子音などは保留
            let two = String(chars[i ..< i + 2])
            if livePrefixes.contains(two) { break }   // 拗音などの途中なので保留
            // どうしても決まらない子音（変換表に無い綴り）が出たら、そこで止めて
            // 残りを未確定として返す（v0.22）。従来は捨てて次へ進んでいたため、
            // 「bs」の b が画面表示からも消えて、打ち間違いに気づけなかった
            break
        }
        return (kana, i < chars.count ? String(chars[i...]) : "")
    }
}
