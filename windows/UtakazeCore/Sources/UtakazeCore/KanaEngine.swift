import Foundation

// かな入力部の差し替え口（調の第1段、v0.26）。
//
// 擬風のコントローラは、かなへの変換の仕方をこの口越しにだけ触る。
// 第1段では裏側に RomajiEngine（従来のローマ字変換）が入っており、
// 挙動は従来と完全に同じ。第2段で調エンジン等を裏側に足し、
// オプションで選べるようにする。
//
// 設計の要点（SPEC 2.11 と ime/STAGE1-DESIGN.md）：
//   * 読みの引き継ぎは reading（かな＋残り）で行う
//   * 特殊鍵盤の呼び出しのような「エンジンからコントローラへの頼み」は
//     EngineInstruction として返す（調の ◇ 系の指示もここに足す）
//   * keyUp の口を最初から用意する（調の同時押し・親指シフト用。
//     ローマ字エンジンは使わない）
//   * 辞書・面・確定・表示はコントローラの仕事で、エンジンは持たない

/// エンジンへ渡すキーの情報。第1段では文字と Shift だけだったが、
/// 第2段でキー位置を足した。調のように物理キーの位置で判定する
/// エンジンは position を使う（「;」「,」等の記号キーは文字＋Shift では
/// 一意に決まらないため。ime/STAGE2-REVIEW.md の実装対応）。
/// 移植の第2段で、macOS の仮想キーコードから論理位置
/// （KeyPosition。W3C UI Events の code 体系）へ置き換えた
struct EngineKey {
    var char: String
    var shift: Bool
    /// キーの論理位置。渡さない呼び出しでは nil（未指定）になり、
    /// 既存の呼び出しは壊れない
    var position: KeyPosition? = nil
}

/// 鍵盤パネルのセルの色分け分類（v0.30、スタック4）。
/// 調パネルがセルごとに返し、FaceWindow が実際の色へ解決する。
/// 色の正本は Space「かな配列『調』（しらべ）」の CSS 変数（ライト／ダーク対）
enum FaceCellStyle: Equatable {
    case plain          // 分類なし（従来表示）
    case vowel          // 母音キー
    case shift          // シフトキー（◇左・◇右）
    case yoon           // 拗音キー（ゃ・ゅ・ょ）
    case independent    // 独立キー（っ・ん・ー）
    case seion          // 清音行（か・さ・た・な・は・ま・や・ら・わ）
    case dakuon         // 濁音行（が・ざ・だ・ば）。清音より一段目立たなく
    case paon           // ぱ行。濁音よりさらに一段目立たなく
    case extKey         // 拡張キー（Q・Z・X）
}

/// エンジンからコントローラへの指示
enum EngineInstruction: Equatable {
    /// 特殊鍵盤を開く（fj／jf／dk／kd／kf の検出はエンジン側の仕事）
    case openSpecial(String)
    /// BS 指示（調の ◇左→◇左）。本体側の通常の BS 動作に従う
    case backspace
    /// 確定＋Enter 指示（調の ◇右→◇右）。「確定で改行を送るか」は
    /// 本体の共通オプションに従う
    case enter
    /// 確定のみの指示（改行なし）。調の S3 で句読点を選んだ時に返る
    /// （v0.32、スタック10）：読みは句読点まで含めて確定済みの形に
    /// なっているので、本体はそのまま確定する（ローマ字側で句読点を
    /// 打った時の作法に合わせる）
    case commit
    /// 取消指示（調の ◇右→◇左）。現在の読み・未確定を本体の作法で取り消す
    case cancel
    /// ローマ字モードへ移行する指示（調の ◇左→◇右＝鍵盤呼び出し）。
    /// 移行後の fj／jf／dk／kd による鍵盤表示はローマ字エンジン側の仕事
    case switchToRomaji
}

protocol KanaEngine {
    /// 現在の読み：変換できたかなと、未確定の残り
    var reading: (kana: String, rest: String) { get }
    /// 未確定の入力があるか
    var hasInput: Bool { get }
    /// かなとして固定した前半（英字確定の分岐などでコントローラが参照する）
    var sealedKana: String { get }
    /// 現在の区間の未変換の生入力（ローマ字では打ったローマ字そのまま）
    var pendingInput: String { get }

    /// キーを押した。エンジンの状態が進み、必要なら指示が返る
    mutating func keyDown(_ key: EngineKey) -> [EngineInstruction]
    /// キーを離した。ローマ字では何もしない（同時押し系のエンジン用）
    mutating func keyUp(_ key: EngineKey) -> [EngineInstruction]
    /// 未確定を1単位消す（区間の生入力→固定したかな の順）
    mutating func backspace()
    /// 未確定を全部捨てる
    mutating func reset()
    /// 保留中の「n」を「ん」に確定して区間を閉じる（ローマ字固有の都合）
    mutating func sealPendingN()
    /// 現在の読みを固定し、末尾に文字列を足して区間を閉じる（「っ」「ー」の固定用）
    mutating func sealReading(appending suffix: String)
    /// 状態を直接差し替える（絞り込みの基底読みへの復帰、確定後の残りの保持など、
    /// コントローラ側の都合で読みを組み直す場面用）
    mutating func replace(sealed: String, pending: String)

    /// 変換セッション（絞り込み等）の中で読みの構築を担う、同じ方式の
    /// 新しい入力部を返す（普遍ルール：入力方式は、通常入力の時と
    /// 漢字の読みを入力する時とで変わらない。詩風0.3b で導入。
    /// 設計の正本は ime/MODEL-INTERFACE-DESIGN.md 第8節）。
    /// 既定は nil＝その方式はセッション専用の入力部を持たず、呼び出し
    /// 側の従来経路を使う（ローマ字は Romaji.toKana の経路そのものが
    /// ローマ字方式なので、nil でもルールに反しない）。方式が増えたら
    /// この口を実装するだけで変換セッションへ自動で入る。モデル側は
    /// 方式の種類を一切聞かない
    func makeSessionEngine() -> (any KanaEngine)?
}

extension KanaEngine {
    func makeSessionEngine() -> (any KanaEngine)? { nil }
}
