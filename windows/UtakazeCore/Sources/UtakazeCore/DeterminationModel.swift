import Foundation

// 確定モデルの受け口（第B段、v0.34。設計は ime/MODEL-INTERFACE-DESIGN.md）。
//
// 詩風本体（コントローラ）は、確定の進め方をこの口越しにだけ触る。
// 口1（かな入力部、KanaEngine）と同じ流儀で、モデルは IMKTextInput を
// 直接触らず、本体への頼みは ModelInstruction として返し、表示は
// markedText／faceRequest を本体が読み直して行う。
//
// 設計メモからの確定事項（◆儘風のレビュー反映分を含む）：
//   * 即確定（insertText）は一級の出力。読みを抱えないモデルでも成立する
//   * 面はモデルが要求した時だけ開く。本体は勝手に開かない
//   * 面の材料は本体の辞書だけとは限らない。モデルが自分のデータから
//     組み立てた面も、そのまま cells として渡せる（Abbrev 面など。
//     設計メモの serviceBuilt／modelBuilt の区別は、モデルが cells を
//     どう用意するかという内側の話で、この口では cells に一本化する）
//   * モード（かな／英字／▽等）はモデルの内部状態。本体は知らない
//   * reset／deactivate も指示を返せる形にする（後片付けで確定を
//     出したいモデルのために。純風では常に空）
//   * 指示の実行順序：本体は指示を並んだ順に実行し、consumed が
//     false の時はその後に元のキーをアプリへ素通しする
//
// 設計メモにあった ModelInstruction.openSpecial は、この口では
// faceRequest（特殊鍵盤も1つの面として要求する）に吸収した。
// ビープの口（.beep）は、儘風モデルの「候補なしで面が開けない」
// 経路のために追加した（第C段の差異2の解消。単体儘風の
// tryOpenFaces の NSSound.beep() が参照実装）。

/// モデルへ渡すキーの情報。文字は本体側で正規化済み
/// （BS＝"\u{7F}"、Esc＝"\u{1B}"、Enter＝"\r"、それ以外は小文字化した文字）
struct ModelKey {
    var char: String
    var shift: Bool
    var control: Bool
    /// キーの論理位置（KeyPosition。W3C UI Events の code 体系。
    /// 英数／かなの判定、Ctrl+文字の判定、絞り込みの調入力などに
    /// 使う。移植の第2段で macOS の物理キーコードから置き換えた）
    var position: KeyPosition
    /// 正規化前の文字（Shift+英字の大文字判定、英字モードの素通し判定用）
    var rawChars: String
    /// 修飾を除いた文字（Ctrl+文字の判定の予備。キーコード表に無い時だけ使う）
    var rawIgnoringModifiers: String
}

/// モデルから本体への指示
enum ModelInstruction: Equatable {
    /// 確定してアプリへ入れる
    case insertText(String)
    /// 合成キーイベントをアプリへ送る（DK の動作マス用。
    /// 文字の挿入では表せないため、指示として用意する）。
    /// キーは論理位置で運び、殻が OS のキーイベントへ写す
    case postKeyEvent(position: KeyPosition)
    /// ビープを鳴らす（候補が無い読みで面を開けない時など）
    case beep
}

/// 面の要求。本体はこれを読んで FaceWindow へ表示する
/// （表示の分類 FaceCategory は SettingsModel.swift 側に定義がある）
struct FaceRequest {
    /// 見出し（読みの表示文字列、特殊鍵盤の題、調パネルの題）
    var title: String
    /// 面ごとのセル配列（キー順に並んだ表示文字列）
    var cells: [[String]]
    /// セルのキー順（特殊鍵盤と調パネルは30キー固定、辞書面は現在の配置）
    var keyOrder: [Character]
    /// 表示中の面番号と総面数
    var faceIndex: Int
    var totalFaces: Int
    /// セルごとの色分け（調パネル用。それ以外は nil）
    var cellStyles: [FaceCellStyle]?
    /// 閉じるボタンを出すか（特殊鍵盤のみ）
    var showsCloseButton: Bool
    /// 特殊鍵盤の種類（"dk" 等。本体の表示化粧＝DK テンキーのラベル
    /// 差し替えに使う。通常の面と調パネルでは nil）
    var specialKind: String?
    /// セルの寸法ヒント（第C段 C4 で追加）。セルの一辺（pt）と
    /// 横幅（pt、0＝一辺と同じ）。nil は標準（37pt）。
    /// 儘風モデルの Abbrev 面が 46pt・横69pt で使う
    var cellSize: Double? = nil
    var cellWidth: Double? = nil
    /// 段ごとのキー数（鍵盤パネルの段組み用。JSON 配列のガイド面が
    /// 使う。nil の時は従来どおり10キーずつの段組み。詩風0.3a で追加）
    var rowCounts: [Int]? = nil
    /// 表示トグルの振り分け（詩風0.3b）。指定しない面は .other
    /// （どちらの切り替えにも属さず、常に出す）
    var category: FaceCategory = .other
}

/// 本体がモデルへ提供するサービス（辞書・面の組み立て・記号表）。
/// 辞書のファイル形式や読み込み方法は本体の側に閉じ、モデルは知らない
protocol ModelServices: AnyObject {
    /// 読み→候補（無ければ nil）
    func entries(for reading: String) -> [(Int, String, String)]?
    /// 全候補（読み無しの合成の入口用）
    var allEntries: [(Int, String, String)] { get }
    /// 字→その字の読み全部（読み絞り込みの照合用）
    func readings(for kanji: String) -> Set<String>?
    /// 「/」の言葉を部品フィルタへ解釈する（解釈できなければ nil）
    func resolveComponent(_ kana: String) -> ComponentFilter?
    /// 字が部品フィルタを満たすか
    func matches(_ ch: String, filter: ComponentFilter) -> Bool
    /// 候補から面のセル配列を組む（現在のキー配置で）
    func buildFaces(entries: [(Int, String, String)]) -> [[String]]
    /// 現在のキー配置のキー順（辞書面用）
    var keyOrder: [Character] { get }
    /// 30キーのキー順（特殊鍵盤・調パネル用）
    var keyOrder30: [Character] { get }
    /// 特殊鍵盤の面を用意する（見出し・面・面ごとのキー順）
    func specialFaces(kind: String) -> (title: String, faces: [[String]], keyOrders: [[Character]])?
    /// 記号・括弧の全角変換（変換が無ければ nil）。位置（論理位置＋
    /// Shift）と文字の両方を渡し、実装側が位置ベースで引く
    /// （スタック25、ime/JIS-ANSI-DESIGN.md 4節）
    func fullwidthSymbol(position: KeyPosition, shift: Bool, char: String) -> String?
    /// 診断ログ（Ctrl+文字の届き方の切り分け用）
    func diagLog(_ text: String)
}

protocol DeterminationModel: AnyObject {
    /// 本体が提供するサービス（辞書・面の組み立て等）
    var services: ModelServices? { get set }
    /// 未確定の表示文字列。本体が marked text にする。
    /// nil は「触らない」（確定の挿入で消えた直後など）
    var markedText: String? { get }
    /// 漢字面・特殊鍵盤を表示すべき間はその内容
    var faceRequest: FaceRequest? { get }
    /// 調の鍵盤パネル（常時表示用）を表示すべき間はその内容。
    /// 面が出ている間は本体が面を優先する
    var panelRequest: FaceRequest? { get }
    /// 素の状態か（未確定・面・絞り込み・モードのいずれも無い）。
    /// 本体側の設定追随（キー配置の切り替え）の可否判定に使う
    var isIdle: Bool { get }

    /// キーを1つ渡す。消費したかどうかと、本体への指示が返る
    func keyDown(_ key: ModelKey) -> (consumed: Bool, instructions: [ModelInstruction])
    /// 本体の逃げ道（Option+記号など）用：抱えている未確定を
    /// ひらがなで確定して取り出す。セッションは初期化される。
    /// 取り出すものが無ければ nil
    func flushAsKana() -> String?
    /// 鍵盤の閉じるボタンが押された（特殊鍵盤を閉じる）
    func panelCloseRequested() -> [ModelInstruction]
    /// 入力先が有効になった。本体はこの後に panelRequest を表示する
    func activate()
    /// 入力先が無効になった。後片付けの指示を返せる
    func deactivate() -> [ModelInstruction]
    /// モデル固有リソースの再読み込み（任意要件。第C段 C6 で追加）。
    /// 入力メニューの「my.rule を再読み込み」から呼ばれる。
    /// 既定では何もしない
    func reloadModelResources()
}

extension DeterminationModel {
    func reloadModelResources() {}
}
