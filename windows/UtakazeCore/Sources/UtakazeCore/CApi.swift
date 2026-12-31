import Foundation
import UtakazeCoreC

// C の口の実装（詩風・窓 移植の第4段）
//
// 契約の正本は UtakazeCoreC の include/utakaze_core.h。型はヘッダから
// 取り込んだものをそのまま使う（@_cdecl は Swift 定義の構造体を
// 引数に取れないため）。エンジンのハンドルだけは、不完全型のため
// Swift へ取り込めないので UnsafeMutableRawPointer で受ける
// （C 側の utakaze_engine_t* と ABI 上は同じポインタ）。
// このファイルはアプリ本体のビルドには含めない（本体は Swift の口を
// 直接使う）。SwiftPM と tests-capi でのみ組む。
//
// 実装の要点はヘッダのコメントと対で読むこと：
// * host は最初の生成でプロセス全体に差し込まれる（installBridgeIfNeeded）
// * 返す文字列はエンジンごとのアリーナに保持し、次の状態変更系の
//   呼び出しまで有効
// * 面は faceRequest（選択面）と panelRequest（常時パネル）の2本を
//   which 0／1 へ写す。表示の振り分け（ガイド面／漢字面の切り替え）は
//   本体（GifuInputController.render）と同じく SettingsModel.panelGate
//   をここで適用し、隠す対象は present=false で返す

// MARK: - host の Swift 側の受け皿
//
// 取り込んだ C 構造体の関数ポインタは、任意項目もありうるので
// 自前の型（全て任意）へ写してから使う。代入は取り込み側の任意・
// 非任意のどちらでも受けられる。

private typealias FnGetString = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafeMutablePointer<CChar>?, Int) -> Int32
private typealias FnGetBool = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Bool
private typealias FnHasValue = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Bool
private typealias FnSetString = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
private typealias FnSetBool = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, Bool) -> Void
private typealias FnRemove = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void
private typealias FnLocate = @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?, Int32, UnsafeMutablePointer<CChar>?, Int) -> Int32
private typealias FnKbDetect = @convention(c) (UnsafeMutableRawPointer?) -> Int32
private typealias FnDiag = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void

private struct HostFns {
    var context: UnsafeMutableRawPointer?
    var getString: FnGetString?
    var getBool: FnGetBool?
    var hasValue: FnHasValue?
    var setString: FnSetString?
    var setBool: FnSetBool?
    var remove: FnRemove?
    var locate: FnLocate?
    var kbDetect: FnKbDetect?
    var diag: FnDiag?

    init(_ h: utakaze_host_t) {
        context = h.context
        getString = h.settings_get_string
        getBool = h.settings_get_bool
        hasValue = h.settings_has_value
        setString = h.settings_set_string
        setBool = h.settings_set_bool
        remove = h.settings_remove
        locate = h.resource_locate
        kbDetect = h.keyboard_kind_detect
        diag = h.diag_log
    }
}

// MARK: - SettingsStore の host 実装

private final class HostSettingsStore: SettingsStore {
    private let host: HostFns

    init(host: HostFns) { self.host = host }

    func string(forKey key: String) -> String? {
        guard let fn = host.getString else { return nil }
        var len: Int32 = 0
        key.withCString { len = fn(host.context, $0, nil, 0) }
        if len < 0 { return nil }
        var buf = [CChar](repeating: 0, count: Int(len) + 1)
        let written = key.withCString { fn(host.context, $0, &buf, buf.count) }
        if written < 0 { return nil }
        return String(cString: buf)
    }

    func bool(forKey key: String) -> Bool {
        guard let fn = host.getBool else { return false }
        return key.withCString { fn(host.context, $0) }
    }

    func object(forKey key: String) -> Any? {
        // has_value がある時だけ Bool を箱詰めして返す。本体の作法
        // （利用側は「有無判定」と `as? Bool` の2通り）では
        // UserDefaults と同じ答えになる（第4段の設計判断）
        guard let fn = host.hasValue else { return nil }
        let has = key.withCString { fn(host.context, $0) }
        return has ? bool(forKey: key) : nil
    }

    func set(_ value: String, forKey key: String) {
        guard let fn = host.setString else { return }
        key.withCString { k in value.withCString { v in fn(host.context, k, v) } }
    }

    func set(_ value: Bool, forKey key: String) {
        guard let fn = host.setBool else { return }
        key.withCString { fn(host.context, $0, value) }
    }

    func removeObject(forKey key: String) {
        guard let fn = host.remove else { return }
        key.withCString { fn(host.context, $0) }
    }
}

// MARK: - ResourceLocating の host 実装

private final class HostResourceLocator: ResourceLocating {
    private let host: HostFns

    init(host: HostFns) { self.host = host }

    private func locate(kind: Int32, name: String?, ext: String?,
                        subdirectory: String?, index: Int32) -> String? {
        guard let fn = host.locate else { return nil }
        func call(_ buf: UnsafeMutablePointer<CChar>?, _ size: Int) -> Int32 {
            // 任意引数は withCString の入れ子で渡す（深さ最大4）
            func withName<T>(_ body: (UnsafePointer<CChar>?) -> T) -> T {
                if let name { return name.withCString { body($0) } }
                return body(nil)
            }
            func withExt<T>(_ n: UnsafePointer<CChar>?, _ body: (UnsafePointer<CChar>?) -> T) -> T {
                if let ext { return ext.withCString { body($0) } }
                return body(nil)
            }
            func withSub<T>(_ n: UnsafePointer<CChar>?, _ e: UnsafePointer<CChar>?, _ body: (UnsafePointer<CChar>?) -> T) -> T {
                if let subdirectory { return subdirectory.withCString { body($0) } }
                return body(nil)
            }
            return withName { n in withExt(n) { e in withSub(n, e) { s in
                fn(host.context, kind, n, e, s, index, buf, size)
            } } }
        }
        let len = call(nil, 0)
        if len < 0 { return nil }
        var buf = [CChar](repeating: 0, count: Int(len) + 1)
        if call(&buf, buf.count) < 0 { return nil }
        return String(cString: buf)
    }

    /// index を 0 から数え上げ、尽きる（-1）までの候補を集める
    private func candidates(kind: Int32, name: String?, ext: String?,
                            subdirectory: String?) -> [URL] {
        var urls: [URL] = []
        var index: Int32 = 0
        while let path = locate(kind: kind, name: name, ext: ext,
                                 subdirectory: subdirectory, index: index) {
            urls.append(URL(fileURLWithPath: path))
            index += 1
        }
        return urls
    }

    func dataFileCandidates(name: String, ext: String) -> [URL] {
        candidates(kind: 0, name: name, ext: ext, subdirectory: nil)
    }

    func bundledURL(name: String, ext: String, subdirectory: String?) -> URL? {
        guard let path = locate(kind: 1, name: name, ext: ext,
                                 subdirectory: subdirectory, index: 0)
        else { return nil }
        return URL(fileURLWithPath: path)
    }

    func codeTableDirectories() -> [URL] {
        candidates(kind: 2, name: nil, ext: nil, subdirectory: nil)
    }

    var userDataDirectory: URL {
        if let path = locate(kind: 3, name: nil, ext: nil,
                              subdirectory: nil, index: 0) {
            return URL(fileURLWithPath: path)
        }
        // 殻が返さない場合は一時フォルダで受ける（口の形が非任意のため）
        return URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("Utakaze")
    }

    var userLayoutsDirectory: URL {
        if let path = locate(kind: 4, name: nil, ext: nil,
                              subdirectory: nil, index: 0) {
            return URL(fileURLWithPath: path)
        }
        return userDataDirectory.appendingPathComponent("layouts")
    }

    var bundledLayoutsDirectory: URL? {
        guard let path = locate(kind: 5, name: nil, ext: nil,
                                 subdirectory: nil, index: 0)
        else { return nil }
        return URL(fileURLWithPath: path)
    }
}

// MARK: - エンジンの箱

private final class UtakazeEngineBox {
    let model: any DeterminationModel
    let services: CoreServices
    let store: SettingsStore
    let host: HostFns

    // C へ返す文字列のアリーナ（次の状態変更系の呼び出しで空にする）
    private var arena: [UnsafeMutablePointer<CChar>] = []

    // 面のスナップショット（状態変更系の呼び出しまで保つ）
    struct FaceSnapshot {
        var title: String
        var category: Int32
        var showsCloseButton: Bool
        var specialKind: String?
        var cellSize: Double
        var cellWidth: Double
        var faceIndex: Int32
        var totalFaces: Int32
        /// 現在のページのセルを段に割ったもの
        var rows: [[String]]
        /// 現在のページのキー順（平らな列）
        var keyOrder: [Character]
        /// 現在のページのセル色分類（平らな列。無ければ nil）
        var styles: [FaceCellStyle]?
    }
    private var faceCache: [FaceSnapshot?]? = nil

    init?(params: UnsafePointer<utakaze_create_params_t>) {
        let p = params.pointee
        guard Int(p.struct_size) >= MemoryLayout<utakaze_create_params_t>.stride,
              let hostPtr = p.host
        else { return nil }
        let h = hostPtr.pointee
        guard Int(h.struct_size) >= MemoryLayout<utakaze_host_t>.stride
        else { return nil }
        host = HostFns(h)
        let store = HostSettingsStore(host: host)
        self.store = store
        let locator = HostResourceLocator(host: host)
        Self.installBridgeIfNeeded(store: store, locator: locator, host: host)
        services = CoreServices(store: store) { [host] text in
            host.diag?(host.context, text)
        }
        switch p.model {
        case Int32(UTAKAZE_MODEL_JUNPU.rawValue):
            let m = JunpuModel()
            m.settings = store
            m.services = services
            model = m
        case Int32(UTAKAZE_MODEL_MAMAKAZE.rawValue):
            let m = MamakazeModel(settings: store)
            m.services = services
            model = m
        default:
            return nil
        }
    }

    // host の差し込みはプロセス全体で最初の1組だけが効く
    // （ヘッダの契約。エンジンごとに別の殻は存在しないため）
    private static var bridgeInstalled = false
    private static func installBridgeIfNeeded(store: SettingsStore,
                                              locator: ResourceLocating,
                                              host: HostFns) {
        guard !bridgeInstalled else { return }
        bridgeInstalled = true
        SettingsStores.current = store
        ResourceLocators.current = locator
        if let fn = host.kbDetect {
            KeyboardKind.detector = {
                switch fn(host.context) {
                case Int32(UTAKAZE_KB_ANSI.rawValue): return .ansi
                case Int32(UTAKAZE_KB_JIS.rawValue): return .jis
                case Int32(UTAKAZE_KB_ISO.rawValue): return .iso
                default: return .unknown
                }
            }
        }
    }

    // MARK: 文字列のアリーナ

    // 状態変更系の呼び出しの頭でだけ、アリーナと面キャッシュを消す。
    // 読み取り系（marked_text／is_idle／面の各読み取り）は消さない
    // ——get_face で受けた見出しを、行・セルの読み取り後まで殻が
    // 保持できるようにするため。文字列の寿命はヘッダの契約どおり
    // 「次の状態変更系の呼び出しまで」。
    func beginMutatingCall() {
        for p in arena { free(p) }
        arena.removeAll()
        faceCache = nil
    }

    func vend(_ s: String?) -> UnsafePointer<CChar>? {
        guard let s else { return nil }
        let bytes = Array(s.utf8)
        guard let p = malloc(bytes.count + 1)?.assumingMemoryBound(to: CChar.self)
        else { return nil }
        for (i, b) in bytes.enumerated() { p[i] = CChar(bitPattern: b) }
        p[bytes.count] = 0
        arena.append(p)
        return UnsafePointer(p)
    }

    // MARK: キーと指示の変換

    func handleKey(_ key: UnsafePointer<utakaze_key_t>)
        -> (instructions: [ModelInstruction], consumed: Bool) {
        let k = key.pointee
        // 本体の syncKeyLayout と同じ：静かな時だけ配列を追随させる
        if model.isIdle { services.syncKeyLayout() }
        let mk = ModelKey(
            char: k.character.map { String(cString: $0) } ?? "",
            shift: k.shift, control: k.control,
            position: KeyPosition(k.position_code.map { String(cString: $0) } ?? ""),
            rawChars: k.raw_chars.map { String(cString: $0) } ?? "",
            rawIgnoringModifiers: k.raw_ignoring_modifiers.map { String(cString: $0) } ?? "")
        let (consumed, instructions) = model.keyDown(mk)
        return (instructions, consumed)
    }

    func writeInstructions(_ instructions: [ModelInstruction],
                           into out: UnsafeMutablePointer<utakaze_instruction_t>?,
                           capacity: Int) -> Int32 {
        if let out, capacity > 0 {
            for (i, inst) in instructions.enumerated() where i < capacity {
                var ci = utakaze_instruction_t()
                switch inst {
                case .insertText(let s):
                    ci.type = Int32(UTAKAZE_INST_INSERT_TEXT.rawValue)
                    ci.text = vend(s)
                case .postKeyEvent(let position):
                    ci.type = Int32(UTAKAZE_INST_POST_KEY.rawValue)
                    ci.position_code = vend(position.rawValue)
                case .beep:
                    ci.type = Int32(UTAKAZE_INST_BEEP.rawValue)
                }
                out[i] = ci
            }
        }
        return Int32(instructions.count)
    }

    // MARK: 面のスナップショット

    private func snapshot(of req: FaceRequest?) -> FaceSnapshot? {
        guard let req else { return nil }
        // 現在のページのセルを段に割る。本体（FaceWindow）の作法：
        // rowCounts があればそれ、無ければ10キーずつ
        let page = req.cells.indices.contains(req.faceIndex)
            ? req.cells[req.faceIndex] : []
        var rows: [[String]] = []
        if let counts = req.rowCounts {
            var idx = 0
            for c in counts {
                rows.append(Array(page[idx..<min(idx + c, page.count)]))
                idx += c
            }
            if idx < page.count { rows.append(Array(page[idx...])) }
        } else {
            var idx = 0
            while idx < page.count {
                let take = min(10, page.count - idx)
                rows.append(Array(page[idx..<(idx + take)]))
                idx += take
            }
        }
        let category: Int32
        switch req.category {
        case .guide: category = Int32(UTAKAZE_FACE_GUIDE.rawValue)
        case .kanji: category = Int32(UTAKAZE_FACE_KANJI.rawValue)
        case .other: category = Int32(UTAKAZE_FACE_OTHER.rawValue)
        }
        return FaceSnapshot(
            title: req.title, category: category,
            showsCloseButton: req.showsCloseButton,
            specialKind: req.specialKind,
            cellSize: req.cellSize ?? 0,
            cellWidth: req.cellWidth ?? 0,
            faceIndex: Int32(req.faceIndex),
            totalFaces: Int32(req.totalFaces),
            rows: rows, keyOrder: req.keyOrder,
            styles: req.cellStyles)
    }

    /// [選択面, 常時パネル]。表示の振り分けは本体と同じく
    /// panelGate を適用する（隠す対象は nil＝present=false）
    private func snapshots() -> [FaceSnapshot?] {
        if let faceCache { return faceCache }
        let gate = SettingsModel.panelGate(
            guideVisible: SettingsModel.guidePanelVisible(in: store),
            kanjiVisible: SettingsModel.kanjiPanelVisible(in: store),
            face: model.faceRequest?.category,
            panel: model.panelRequest?.category)
        let result: [FaceSnapshot?] = [
            gate.showFace ? snapshot(of: model.faceRequest) : nil,
            gate.showPanel ? snapshot(of: model.panelRequest) : nil,
        ]
        faceCache = result
        return result
    }

    func face(_ which: Int32) -> FaceSnapshot? {
        let all = snapshots()
        guard which >= 0, Int(which) < all.count else { return nil }
        return all[Int(which)]
    }

    func rowCells(face: Int32, row: Int32) -> Int {
        guard let snap = self.face(face) else { return 0 }
        guard row >= 0, Int(row) < snap.rows.count else { return 0 }
        return snap.rows[Int(row)].count
    }

    func cell(face: Int32, row: Int32, col: Int32) -> String? {
        guard let snap = self.face(face) else { return nil }
        guard row >= 0, Int(row) < snap.rows.count else { return nil }
        let r = snap.rows[Int(row)]
        guard col >= 0, Int(col) < r.count else { return nil }
        return r[Int(col)]
    }

    func keyOrder(face: Int32, row: Int32) -> String? {
        guard let snap = self.face(face) else { return nil }
        var start = 0
        var r: Int32 = 0
        while r < row {
            start += rowCells(face: face, row: r)
            r += 1
        }
        guard start < snap.keyOrder.count else { return nil }
        return snap.keyOrder[start...].map { String($0) }.joined()
    }

    func cellStyle(face: Int32, row: Int32, col: Int32) -> Int32 {
        guard let snap = self.face(face), let styles = snap.styles else { return 0 }
        var idx = 0
        var r: Int32 = 0
        while r < row {
            idx += rowCells(face: face, row: r)
            r += 1
        }
        idx += Int(col)
        guard idx >= 0, idx < styles.count else { return 0 }
        switch styles[idx] {
        case .plain: return 1
        case .vowel: return 2
        case .shift: return 3
        case .yoon: return 4
        case .independent: return 5
        case .seion: return 6
        case .dakuon: return 7
        case .paon: return 8
        case .extKey: return 9
        }
    }
}

// MARK: - 箱の受け渡し

private func boxFrom(_ ptr: UnsafeMutableRawPointer?) -> UtakazeEngineBox? {
    guard let ptr else { return nil }
    return Unmanaged<UtakazeEngineBox>.fromOpaque(ptr).takeUnretainedValue()
}

// MARK: - 輸出関数

@_cdecl("utakaze_abi_version")
public func utakaze_abi_version() -> UInt32 {
    UInt32(UTAKAZE_ABI_VERSION)
}

@_cdecl("utakaze_engine_create")
public func utakaze_engine_create(_ params: UnsafePointer<utakaze_create_params_t>?)
    -> UnsafeMutableRawPointer? {
    guard let params, let box = UtakazeEngineBox(params: params) else { return nil }
    return Unmanaged.passRetained(box).toOpaque()
}

@_cdecl("utakaze_engine_destroy")
public func utakaze_engine_destroy(_ ptr: UnsafeMutableRawPointer?) {
    guard let ptr else { return }
    Unmanaged<UtakazeEngineBox>.fromOpaque(ptr).release()
}

@_cdecl("utakaze_key_down")
public func utakaze_key_down(_ ptr: UnsafeMutableRawPointer?,
                             _ key: UnsafePointer<utakaze_key_t>?,
                             _ out: UnsafeMutablePointer<utakaze_instruction_t>?,
                             _ outCapacity: Int,
                             _ outConsumed: UnsafeMutablePointer<Bool>?) -> Int32 {
    guard let box = boxFrom(ptr), let key else { return 0 }
    box.beginMutatingCall()
    let (instructions, consumed) = box.handleKey(key)
    outConsumed?.pointee = consumed
    return box.writeInstructions(instructions, into: out, capacity: outCapacity)
}

@_cdecl("utakaze_activate")
public func utakaze_activate(_ ptr: UnsafeMutableRawPointer?) {
    guard let box = boxFrom(ptr) else { return }
    box.beginMutatingCall()
    box.model.activate()
}

@_cdecl("utakaze_deactivate")
public func utakaze_deactivate(_ ptr: UnsafeMutableRawPointer?,
                               _ out: UnsafeMutablePointer<utakaze_instruction_t>?,
                               _ outCapacity: Int) -> Int32 {
    guard let box = boxFrom(ptr) else { return 0 }
    box.beginMutatingCall()
    let instructions = box.model.deactivate()
    return box.writeInstructions(instructions, into: out, capacity: outCapacity)
}

@_cdecl("utakaze_panel_close_requested")
public func utakaze_panel_close_requested(_ ptr: UnsafeMutableRawPointer?,
                                          _ out: UnsafeMutablePointer<utakaze_instruction_t>?,
                                          _ outCapacity: Int) -> Int32 {
    guard let box = boxFrom(ptr) else { return 0 }
    box.beginMutatingCall()
    let instructions = box.model.panelCloseRequested()
    return box.writeInstructions(instructions, into: out, capacity: outCapacity)
}

@_cdecl("utakaze_flush_as_kana")
public func utakaze_flush_as_kana(_ ptr: UnsafeMutableRawPointer?)
    -> UnsafePointer<CChar>? {
    guard let box = boxFrom(ptr) else { return nil }
    box.beginMutatingCall()
    return box.vend(box.model.flushAsKana())
}

@_cdecl("utakaze_reload_model_resources")
public func utakaze_reload_model_resources(_ ptr: UnsafeMutableRawPointer?) {
    guard let box = boxFrom(ptr) else { return }
    box.beginMutatingCall()
    box.model.reloadModelResources()
}

@_cdecl("utakaze_marked_text")
public func utakaze_marked_text(_ ptr: UnsafeMutableRawPointer?)
    -> UnsafePointer<CChar>? {
    guard let box = boxFrom(ptr) else { return nil }
    return box.vend(box.model.markedText)
}

@_cdecl("utakaze_is_idle")
public func utakaze_is_idle(_ ptr: UnsafeMutableRawPointer?) -> Bool {
    guard let box = boxFrom(ptr) else { return true }
    return box.model.isIdle
}

@_cdecl("utakaze_get_face")
public func utakaze_get_face(_ ptr: UnsafeMutableRawPointer?,
                             _ which: Int32,
                             _ out: UnsafeMutablePointer<utakaze_face_t>?) -> Bool {
    guard let box = boxFrom(ptr) else { return false }
    guard let snap = box.face(which) else {
        out?.pointee.present = false
        return false
    }
    if let out {
        var f = utakaze_face_t()
        f.present = true
        f.title = box.vend(snap.title)
        f.face_index = snap.faceIndex
        f.total_faces = snap.totalFaces
        f.category = snap.category
        f.shows_close_button = snap.showsCloseButton
        f.special_kind = box.vend(snap.specialKind)
        f.cell_size = snap.cellSize
        f.cell_width = snap.cellWidth
        f.row_count = Int32(snap.rows.count)
        out.pointee = f
    }
    return true
}

@_cdecl("utakaze_face_row_cells")
public func utakaze_face_row_cells(_ ptr: UnsafeMutableRawPointer?,
                                   _ face: Int32, _ row: Int32) -> Int32 {
    guard let box = boxFrom(ptr) else { return 0 }
    return Int32(box.rowCells(face: face, row: row))
}

@_cdecl("utakaze_face_cell")
public func utakaze_face_cell(_ ptr: UnsafeMutableRawPointer?,
                              _ face: Int32, _ row: Int32, _ col: Int32)
    -> UnsafePointer<CChar>? {
    guard let box = boxFrom(ptr) else { return nil }
    return box.vend(box.cell(face: face, row: row, col: col))
}

@_cdecl("utakaze_face_key_order")
public func utakaze_face_key_order(_ ptr: UnsafeMutableRawPointer?,
                                   _ face: Int32, _ row: Int32)
    -> UnsafePointer<CChar>? {
    guard let box = boxFrom(ptr) else { return nil }
    return box.vend(box.keyOrder(face: face, row: row))
}

@_cdecl("utakaze_face_cell_style")
public func utakaze_face_cell_style(_ ptr: UnsafeMutableRawPointer?,
                                    _ face: Int32, _ row: Int32, _ col: Int32) -> Int32 {
    guard let box = boxFrom(ptr) else { return 0 }
    return box.cellStyle(face: face, row: row, col: col)
}
