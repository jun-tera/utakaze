import Foundation

// ローマ字かな入力部（KanaEngine の裏側、第1段の唯一の実装）。
//
// 状態モデルは v0.15 以来のもの：sealedKana（かなとして固定した前半）＋
// romajiBuffer（現在の区間のローマ字そのまま）を持ち、毎打鍵
// Romaji.toKana にかけ直す。v0.25 まではコントローラが直接持っていた
// 状態と処理を、そのままこの部品へ移したもの（調の第1段、v0.26）。

struct RomajiEngine: KanaEngine {
    private var sealed = ""   // かなとして固定した前半
    private var buffer = ""   // 現在の区間のローマ字（未変換分を含む）

    var reading: (kana: String, rest: String) {
        let (kana, rest) = Romaji.toKana(buffer)
        return (sealed + kana, rest)
    }

    var hasInput: Bool {
        !sealed.isEmpty || !buffer.isEmpty
    }

    var sealedKana: String { sealed }
    var pendingInput: String { buffer }

    /// 特殊鍵盤の起動文字列。ローマ字としてはあり得ない並びなので、
    /// 通常の入力の邪魔にならない（v0.18／v0.21／v0.23）
    private static let launchers: Set<String> = ["fj", "jf", "dk", "kd", "kf"]

    mutating func keyDown(_ key: EngineKey) -> [EngineInstruction] {
        buffer += key.char
        // 起動文字列の検出は、固定したかなが無い時だけ（従来の条件）
        if sealed.isEmpty, Self.launchers.contains(buffer) {
            return [.openSpecial(buffer)]
        }
        return []
    }

    mutating func keyUp(_ key: EngineKey) -> [EngineInstruction] {
        // ローマ字は離す動作を使わない。同時押し系のエンジン用の口
        []
    }

    mutating func backspace() {
        if !buffer.isEmpty {
            buffer.removeLast()
        } else if !sealed.isEmpty {
            sealed.removeLast()
        }
    }

    mutating func reset() {
        sealed = ""
        buffer = ""
    }

    mutating func sealPendingN() {
        let (kana, rest) = Romaji.toKana(buffer)
        if rest == "n" {
            sealed += kana + "ん"
            buffer = ""
        }
    }

    mutating func sealReading(appending suffix: String) {
        sealed = reading.kana + suffix
        buffer = ""
    }

    mutating func replace(sealed newSealed: String, pending newPending: String) {
        sealed = newSealed
        buffer = newPending
    }
}
