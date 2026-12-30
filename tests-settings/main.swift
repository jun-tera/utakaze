import Foundation

// 設定画面（スタック20）の SettingsModel の単体テスト。
// SettingsModel.swift と一緒に swiftc でコンパイルして実行する。
// 使い方：swiftc -o /tmp/tests-settings GifuInputMethod/SettingsModel.swift \
//           tests-settings/main.swift && /tmp/tests-settings

var total = 0
var failures = 0
func check(_ name: String, _ cond: Bool, _ detail: String = "") {
    total += 1
    if !cond {
        failures += 1
        print("FAIL: \(name) \(detail)")
    }
}

let suiteName = "org.utakaze.tests-settings"
let defaults = UserDefaults(suiteName: suiteName)!
defaults.removePersistentDomain(forName: suiteName)

// テスト用の JSON 置き場
let root = NSTemporaryDirectory() + "tests-settings-\(ProcessInfo.processInfo.processIdentifier)"
let userDir = URL(fileURLWithPath: root + "/user")
let bundledDir = URL(fileURLWithPath: root + "/bundled")
try! FileManager.default.createDirectory(at: userDir, withIntermediateDirectories: true)
try! FileManager.default.createDirectory(at: bundledDir, withIntermediateDirectories: true)

func writeJSON(_ dir: URL, _ file: String, _ body: String) {
    try! body.write(to: dir.appendingPathComponent(file), atomically: true, encoding: .utf8)
}
writeJSON(userDir, "testface.json",
          #"{"format":"utakaze.kana-layout","version":1,"id":"testface","name":"テスト面型","engine":{"type":"prefix-face"}}"#)
writeJSON(userDir, "testtable.json",
          #"{"format":"utakaze.kana-layout","version":1,"id":"testtable","name":"テスト表型","engine":{"type":"romaji-table"}}"#)
writeJSON(userDir, "testchord.json",
          #"{"format":"utakaze.kana-layout","version":1,"id":"testchord","name":"テスト同時打鍵","engine":{"type":"chord-face"}}"#)
writeJSON(userDir, "broken.json", "これは JSON ではない")
writeJSON(bundledDir, "hana.json",
          #"{"format":"utakaze.kana-layout","version":1,"id":"hana","name":"花配列","engine":{"type":"prefix-face"}}"#)

let settings = SettingsModel(defaults: defaults, userLayoutsDir: userDir,
                             bundledLayoutsDir: bundledDir)

// 純風の選択肢：ローマ字／調／利用者 JSON（ファイル名順）／同梱 JSON／
// TK-Code（データ無しは理由つきで選べない）
let junpu = settings.layoutChoices()
check("純風：先頭はローマ字", junpu[0].id == "romaji")
check("純風：2つ目は調", junpu[1].id == "shirabe")
let byID = Dictionary(uniqueKeysWithValues: junpu.map { ($0.id, $0) })
check("純風：面型 JSON は選べる", byID["json:testface"]?.enabled == true)
check("純風：面型 JSON の名前", byID["json:testface"]?.title == "テスト面型")
check("純風：表型 JSON は選べる", byID["json:testtable"]?.enabled == true)
check("純風：同時打鍵は選べない", byID["json:testchord"]?.enabled == false)
check("純風：同時打鍵の理由", byID["json:testchord"]?.detail?.contains("同時打鍵") == true)
check("純風：壊れた JSON は選べない", byID["json:broken"]?.enabled == false)
check("純風：同梱の花も並ぶ", byID["json:hana"]?.title == "花配列")
check("純風：TK-Code は理由つきで並ぶ", byID["json:tk-code"]?.enabled == false
      && byID["json:tk-code"]?.detail?.contains("未同梱") == true)

// 選択の書き込みと読み戻し（純風）
check("純風：初期選択はローマ字", settings.selectedChoiceID() == "romaji")
settings.select(choiceID: "shirabe")
check("純風：調を選ぶと kanaEngine=shirabe", defaults.string(forKey: "kanaEngine") == "shirabe")
check("純風：選択の読み戻し（調）", settings.selectedChoiceID() == "shirabe")
settings.select(choiceID: "json:testface")
check("純風：JSON を選ぶと kanaEngine=json", defaults.string(forKey: "kanaEngine") == "json")
check("純風：JSON を選ぶと kanaLayout=testface", defaults.string(forKey: "kanaLayout") == "testface")
check("純風：選択の読み戻し（JSON）", settings.selectedChoiceID() == "json:testface")
settings.select(choiceID: "romaji")
check("純風：ローマ字へ戻す", settings.selectedChoiceID() == "romaji")

// TK-Code のデータがある時は、通常の JSON として選べる
writeJSON(bundledDir, "tk-code.json",
          #"{"format":"utakaze.kana-layout","version":1,"id":"tk-code","name":"TK-Code","engine":{"type":"prefix-face"}}"#)
let junpu2 = settings.layoutChoices()
let tk = junpu2.first { $0.id == "json:tk-code" }
check("純風：TK-Code のデータがあれば選べる", tk?.enabled == true && tk?.detail?.contains("未同梱") != true)

// 儘風の選択肢：ローマ字系／T-Code／TUT（データの有無で有効・無効）
settings.setMamakaze(true)
check("儘風：モデル切り替え", settings.isMamakaze)
settings.codeTableAvailable = { $0 == "tcode" }
let mama = settings.layoutChoices()
check("儘風：JSON 配列は出ない", mama.allSatisfy { !$0.id.hasPrefix("json:") })
let mamaByID = Dictionary(uniqueKeysWithValues: mama.map { ($0.id, $0) })
check("儘風：ローマ字系が先頭", mama[0].id == "romaji-rules")
check("儘風：T-Code はデータがあれば選べる", mamaByID["code:tcode"]?.enabled == true)
check("儘風：TUT はデータ無しで選べない", mamaByID["code:tut"]?.enabled == false)
check("儘風：TUT の理由", mamaByID["code:tut"]?.detail == "データが見つかりません")
check("儘風：初期選択はローマ字系", settings.selectedChoiceID() == "romaji-rules")
settings.select(choiceID: "code:tcode")
check("儘風：T-Code を選ぶと mamakaze.codeTable=tcode",
      defaults.string(forKey: "mamakaze.codeTable") == "tcode")
check("儘風：選択の読み戻し", settings.selectedChoiceID() == "code:tcode")
settings.select(choiceID: "romaji-rules")
check("儘風：ローマ字系へ戻すと codeTable が消える",
      defaults.string(forKey: "mamakaze.codeTable") == nil)
settings.setMamakaze(false)
check("純風へ戻すとキーが消える", !settings.isMamakaze
      && defaults.string(forKey: "determinationModel") == nil)

// その他の項目の読み書き
settings.keyLayout = "40"
check("キー配置 40", settings.keyLayout == "40")
settings.keyLayout = "30"
check("キー配置 30", settings.keyLayout == "30")
settings.panelIsSquare = true
check("パネル配置は square で正方形", defaults.string(forKey: "panelLayout") == "square" && settings.panelIsSquare)
settings.panelIsSquare = false
check("パネル配置は staggered でずらし", defaults.string(forKey: "panelLayout") == "staggered" && !settings.panelIsSquare)
settings.azikEnabled = true
check("AZIK on", settings.azikEnabled)
settings.ruleFilePath = "/tmp/x/my.rule"
check("my.rule パス", settings.ruleFilePath == "/tmp/x/my.rule")
settings.ruleFilePath = nil
check("my.rule パスを消すと nil", settings.ruleFilePath == nil)
settings.userDictionaryPath = "/tmp/x/dict.txt"
check("辞書パス", settings.userDictionaryPath == "/tmp/x/dict.txt")

// パネルの表示の2分類（詩風0.3b）：ガイド面／漢字面。
// どちらも未設定時は true。旧 panelVisible からの移行もここで確認する
do {
    let panelSuite = "org.utakaze.tests-settings-panel"
    let pd = UserDefaults(suiteName: panelSuite)!
    pd.removePersistentDomain(forName: panelSuite)
    let ps = SettingsModel(defaults: pd, userLayoutsDir: userDir, bundledLayoutsDir: bundledDir)
    check("ガイド面：未設定時は true", ps.guidePanelVisible)
    check("漢字面：未設定時は true", ps.kanjiPanelVisible)
    ps.guidePanelVisible = false
    check("ガイド面：false を書くと false", !ps.guidePanelVisible
          && pd.object(forKey: "guidePanelVisible") as? Bool == false)
    check("ガイド面 off でも漢字面は true のまま", ps.kanjiPanelVisible)
    ps.guidePanelVisible = true
    ps.kanjiPanelVisible = false
    check("漢字面：false を書くと false", !ps.kanjiPanelVisible && ps.guidePanelVisible)
    // 移行：新キーが未設定で旧 panelVisible が明示 false なら両方 false
    pd.removeObject(forKey: "guidePanelVisible")
    pd.removeObject(forKey: "kanjiPanelVisible")
    pd.set(false, forKey: "panelVisible")
    check("移行：旧 panelVisible=false でガイド面も false", !ps.guidePanelVisible)
    check("移行：旧 panelVisible=false で漢字面も false", !ps.kanjiPanelVisible)
    // 移行：旧 panelVisible が true なら両方 true
    pd.set(true, forKey: "panelVisible")
    check("移行：旧 panelVisible=true で両方 true", ps.guidePanelVisible && ps.kanjiPanelVisible)
    // 移行：新キーが書かれていれば旧キーより優先する
    pd.set(false, forKey: "panelVisible")
    pd.set(true, forKey: "guidePanelVisible")
    check("移行：新キーが旧キーより優先", ps.guidePanelVisible && !ps.kanjiPanelVisible)
    // 旧 shirabePanel は新キーへ引き継がない
    pd.removePersistentDomain(forName: panelSuite)
    pd.set(false, forKey: "shirabePanel")
    check("移行：旧 shirabePanel は引き継がない", ps.guidePanelVisible && ps.kanjiPanelVisible)
    pd.removePersistentDomain(forName: panelSuite)
}

// ゲート判定（分類ごとの振り分け。面が優先し、面が隠れる時は
// 常時表示パネルへ落ちる）
let gateGuideOff = SettingsModel.panelGate(guideVisible: false, kanjiVisible: true, face: .guide, panel: nil)
check("ゲート：ガイド面 off ではガイド面は出ない", !gateGuideOff.showFace && !gateGuideOff.showPanel)
let gateKanjiOff = SettingsModel.panelGate(guideVisible: true, kanjiVisible: false, face: .kanji, panel: nil)
check("ゲート：漢字面 off では漢字面は出ない", !gateKanjiOff.showFace && !gateKanjiOff.showPanel)
let gateSpecialOff = SettingsModel.panelGate(guideVisible: true, kanjiVisible: false, face: .kanji, panel: nil)
check("ゲート：特殊鍵盤も漢字面側（off で出ない）", !gateSpecialOff.showFace)
let gateOther = SettingsModel.panelGate(guideVisible: false, kanjiVisible: false, face: .other, panel: nil)
check("ゲート：分類なしの面は両方 off でも出る", gateOther.showFace && !gateOther.showPanel)
let gateFace = SettingsModel.panelGate(guideVisible: true, kanjiVisible: true, face: .kanji, panel: .guide)
check("ゲート：面の要求が常時表示パネルより優先", gateFace.showFace && !gateFace.showPanel)
let gatePanel = SettingsModel.panelGate(guideVisible: true, kanjiVisible: true, face: nil, panel: .guide)
check("ゲート：面が無ければ常時表示パネル", !gatePanel.showFace && gatePanel.showPanel)
let gatePanelOff = SettingsModel.panelGate(guideVisible: false, kanjiVisible: true, face: nil, panel: .guide)
check("ゲート：ガイド面 off では常時表示パネルも出ない", !gatePanelOff.showFace && !gatePanelOff.showPanel)
let gateFall = SettingsModel.panelGate(guideVisible: true, kanjiVisible: false, face: .kanji, panel: .guide)
check("ゲート：面が隠れる時は常時表示パネルへ落ちる", !gateFall.showFace && gateFall.showPanel)
let gateNone = SettingsModel.panelGate(guideVisible: true, kanjiVisible: true, face: nil, panel: nil)
check("ゲート：要求が無ければどちらも出ない", !gateNone.showFace && !gateNone.showPanel)

// キーボード種別の手動上書き（スタック25）
check("種別上書き：初期は nil（自動判別）", settings.keyboardKindOverride == nil)
settings.keyboardKindOverride = "jis"
check("種別上書き：jis を書ける", settings.keyboardKindOverride == "jis")
check("種別上書き：defaults の keyboardKind に入る",
      defaults.string(forKey: "keyboardKind") == "jis")
settings.keyboardKindOverride = "ansi"
check("種別上書き：ansi へ書き換え", settings.keyboardKindOverride == "ansi")
settings.keyboardKindOverride = nil
check("種別上書き：nil で消える", settings.keyboardKindOverride == nil
      && defaults.object(forKey: "keyboardKind") == nil)

try? FileManager.default.removeItem(atPath: root)
defaults.removePersistentDomain(forName: suiteName)

print("----")
print("total: \(total), failures: \(failures)")
print(failures == 0 ? "ALL PASS" : "FAILED")
if failures > 0 { exit(1) }
