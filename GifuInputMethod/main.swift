import Cocoa
import InputMethodKit

// 擬風 第2段：InputMethodKit 骨格
// IMKServer を起動し、コントローラ（GifuInputController）へ入力を渡すだけの最小構成。

let bundleID = Bundle.main.bundleIdentifier ?? "org.utakaze.inputmethod.utakaze"
let connectionName = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String
    ?? "org.utakaze.inputmethod.utakaze_Connection"

// 詩風の既定値（公開版）：shiftAsAlphabet=true（Shift+英字は大文字をそのまま
// 確定入力）、panelLayout="square"（正方配置）。利用者が defaults で明示的に
// 変えた場合はそちらが優先される（register は未設定時の fallback）
UserDefaults.standard.register(defaults: [
    "shiftAsAlphabet": true,
    "panelLayout": "square",
])

guard let server = IMKServer(name: connectionName, bundleIdentifier: bundleID) else {
    NSLog("擬風: IMKServer の生成に失敗")
    exit(1)
}
_ = server

NSApplication.shared.run()
