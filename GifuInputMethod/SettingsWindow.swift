import Cocoa

// 設定画面（スタック20）のウィンドウ側。
// 設計は ime/SETTINGS-WINDOW-DESIGN.md。読み書きの実体は
// SettingsModel（Foundation のみ、単体テスト対象）に寄せ、
// ここは Cocoa の部品の組み立てと配線だけを行う。
//
// ウィンドウは入力メソッドのプロセス内に1つだけ持つ
// （未決事項5への既定：AquaSKK と同じアプリ内蔵方式）。
// IMK はクライアントごと（アプリごと）にコントローラを作るので、
// 開いたコントローラからの反映コールバックは static な共有
// インスタンスが保持し、表示のたびに差し替える。

final class SettingsWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {

    static let shared = SettingsWindowController()

    private let settings = SettingsModel()
    private var onSettingsChanged: (() -> Void)?
    private var reloadRules: (() -> Void)?
    private var dictionaryInfo: (() -> String)?

    private var choices: [LayoutChoice] = []

    // タブ1「入力」
    private var junpuRadio: NSButton!
    private var mamakazeRadio: NSButton!
    private var layoutTable: NSTableView!
    private var keyLayoutSegment: NSSegmentedControl!
    private var keyboardKindSegment: NSSegmentedControl!
    // タブ2「辞書とルール」
    private var userDictPathLabel: NSTextField!
    private var rulePathLabel: NSTextField!
    private var azikCheckbox: NSButton!
    private var reloadButton: NSButton!
    // タブ3「表示」
    private var guidePanelCheckbox: NSButton!
    private var kanjiPanelCheckbox: NSButton!
    private var panelLayoutSegment: NSSegmentedControl!
    // タブ4「情報」
    private var versionLabel: NSTextField!
    private var dictionaryLabel: NSTextField!

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
                              styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = "詩風の設定"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        settings.codeTableAvailable = { CodeTable.dataAvailable(name: $0) }
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// 入力メニューの「設定」から開く。反映コールバックは開いた
    /// コントローラのものを保持する
    func show(onSettingsChanged: @escaping () -> Void,
              reloadRules: @escaping () -> Void,
              dictionaryInfo: @escaping () -> String) {
        self.onSettingsChanged = onSettingsChanged
        self.reloadRules = reloadRules
        self.dictionaryInfo = dictionaryInfo
        refresh()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - 組み立て

    private func buildUI() {
        guard let content = window?.contentView else { return }
        let tabs = NSTabView()
        tabs.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(tabs)
        NSLayoutConstraint.activate([
            tabs.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            tabs.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            tabs.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            tabs.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
        ])
        tabs.addTabViewItem(tabItem(title: "入力", view: buildInputTab()))
        tabs.addTabViewItem(tabItem(title: "辞書とルール", view: buildDictTab()))
        tabs.addTabViewItem(tabItem(title: "表示", view: buildDisplayTab()))
        tabs.addTabViewItem(tabItem(title: "情報", view: buildInfoTab()))
    }

    private func tabItem(title: String, view: NSView) -> NSTabViewItem {
        let item = NSTabViewItem()
        item.label = title
        item.view = view
        return item
    }

    /// 縦積みの土台（各タブ共通）
    private func stackView() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func place(_ stack: NSStackView, in view: NSView) {
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
        ])
    }

    private func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        return label
    }

    private func buildInputTab() -> NSView {
        let view = NSView()
        let stack = stackView()
        place(stack, in: view)

        stack.addArrangedSubview(heading("確定モデル"))
        junpuRadio = NSButton(radioButtonWithTitle: "純風（読みを抱えて、面で選んで確定する）",
                              target: self, action: #selector(modelKindChanged(_:)))
        mamakazeRadio = NSButton(radioButtonWithTitle: "儘風（かなは即確定、変換のときだけ面を使う）",
                                 target: self, action: #selector(modelKindChanged(_:)))
        let radios = NSStackView(views: [junpuRadio, mamakazeRadio])
        radios.orientation = .vertical
        radios.alignment = .leading
        radios.spacing = 4
        stack.addArrangedSubview(radios)

        stack.addArrangedSubview(heading("配列"))
        layoutTable = NSTableView()
        let nameColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameColumn.title = "名前"
        nameColumn.width = 220
        layoutTable.addTableColumn(nameColumn)
        let detailColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("detail"))
        detailColumn.title = "備考"
        detailColumn.width = 260
        layoutTable.addTableColumn(detailColumn)
        layoutTable.dataSource = self
        layoutTable.delegate = self
        layoutTable.allowsEmptySelection = false
        let scroll = NSScrollView()
        scroll.documentView = layoutTable
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 170).isActive = true
        scroll.widthAnchor.constraint(equalToConstant: 500).isActive = true
        stack.addArrangedSubview(scroll)

        stack.addArrangedSubview(heading("キー配置"))
        keyLayoutSegment = NSSegmentedControl(labels: ["30キー", "40キー"],
                                              trackingMode: .selectOne,
                                              target: self,
                                              action: #selector(keyLayoutChanged(_:)))
        stack.addArrangedSubview(keyLayoutSegment)

        // キーボード種別の手動上書き（スタック25、J2 決定）。
        // 記号キーの位置の判定に使う。通常は自動判別でよい
        stack.addArrangedSubview(heading("キーボード種別"))
        keyboardKindSegment = NSSegmentedControl(labels: ["自動判別", "ANSI", "JIS", "ISO"],
                                                 trackingMode: .selectOne,
                                                 target: self,
                                                 action: #selector(keyboardKindChanged(_:)))
        stack.addArrangedSubview(keyboardKindSegment)
        let kindNote = NSTextField(wrappingLabelWithString:
            "記号キーの位置の判定に使います。通常は自動判別で構いません。ISO は規格に準拠した扱いで、実機での確認はしていません。")
        kindNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        kindNote.textColor = .secondaryLabelColor
        stack.addArrangedSubview(kindNote)
        return view
    }

    private func pathRow(title: String, label: inout NSTextField?,
                         action: Selector) -> NSView {
        let row = NSStackView()
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 4
        row.addArrangedSubview(heading(title))
        let pathLabel = NSTextField(labelWithString: "")
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.widthAnchor.constraint(equalToConstant: 500).isActive = true
        label = pathLabel
        row.addArrangedSubview(pathLabel)
        let button = NSButton(title: "選択…", target: self, action: action)
        button.bezelStyle = .rounded
        row.addArrangedSubview(button)
        return row
    }

    private func buildDictTab() -> NSView {
        let view = NSView()
        let stack = stackView()
        place(stack, in: view)
        var ud: NSTextField?
        stack.addArrangedSubview(pathRow(title: "ユーザー辞書の置き場所", label: &ud,
                                         action: #selector(chooseUserDictionary(_:))))
        userDictPathLabel = ud
        var rp: NSTextField?
        stack.addArrangedSubview(pathRow(title: "my.rule の置き場所", label: &rp,
                                         action: #selector(chooseRuleFile(_:))))
        rulePathLabel = rp
        azikCheckbox = NSButton(checkboxWithTitle: "AZIK ルールを使う（儘風モデルの時だけ）",
                                target: self, action: #selector(azikChanged(_:)))
        stack.addArrangedSubview(azikCheckbox)
        reloadButton = NSButton(title: "my.rule を再読み込み", target: self,
                                action: #selector(reloadRulesTapped(_:)))
        reloadButton.bezelStyle = .rounded
        stack.addArrangedSubview(reloadButton)
        let note = NSTextField(wrappingLabelWithString:
            "置き場所を変えると、その場で読み直します。読み直しに失敗した時は前の置き場所に戻して知らせます。")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        stack.addArrangedSubview(note)
        return view
    }

    private func buildDisplayTab() -> NSView {
        let view = NSView()
        let stack = stackView()
        place(stack, in: view)
        // パネルの表示の2分類（詩風0.3b。入力メニューと同じ項目）
        guidePanelCheckbox = NSButton(checkboxWithTitle: "ガイド面を表示",
                                      target: self, action: #selector(guidePanelChanged(_:)))
        stack.addArrangedSubview(guidePanelCheckbox)
        kanjiPanelCheckbox = NSButton(checkboxWithTitle: "漢字面を表示",
                                      target: self, action: #selector(kanjiPanelChanged(_:)))
        stack.addArrangedSubview(kanjiPanelCheckbox)
        stack.addArrangedSubview(heading("パネル配置"))
        panelLayoutSegment = NSSegmentedControl(labels: ["正方形", "ずらし"],
                                                trackingMode: .selectOne,
                                                target: self,
                                                action: #selector(panelLayoutChanged(_:)))
        stack.addArrangedSubview(panelLayoutSegment)
        return view
    }

    private func buildInfoTab() -> NSView {
        let view = NSView()
        let stack = stackView()
        place(stack, in: view)
        versionLabel = NSTextField(labelWithString: "")
        versionLabel.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        stack.addArrangedSubview(versionLabel)
        dictionaryLabel = NSTextField(labelWithString: "")
        stack.addArrangedSubview(dictionaryLabel)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 240).isActive = true
        scroll.widthAnchor.constraint(equalToConstant: 500).isActive = true
        let textView = NSTextView()
        textView.isEditable = false
        textView.string = Self.licenseText
        textView.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        scroll.documentView = textView
        stack.addArrangedSubview(scroll)
        return view
    }

    private static let licenseText = """
        ライセンスと出典

        * 詩風のプログラム：MIT License（著作権者 juntera）
        * 辞書：CC BY-SA 4.0。出典は KANJIDIC（EDRDG）に拠る部分を含む
        * AZIK ルール（azik.rule）：AquaSKK の azik_us.rule を転記。
          AZIK は木村清氏の考案で、総合解説書に「改変、配布についての
          制限はしていません」と明記されている
        * 基本表（ローマ字かな対応）：GPL のファイルの取り込みではなく、
          対応関係を自前で書き起こしたもの
        * T-Code／TUT のコード表データ：tc2（GPL v2 以降）由来。
          GPL のライセンス文と一緒の場所に置かれる
        * 花配列：冨樫雅文氏の考案（風2.30 公式マニュアル付属の
          『花.wnd』由来）。著作権は冨樫雅文氏に帰属する
        """

    // MARK: - 現在値の反映

    private func refresh() {
        junpuRadio.state = settings.isMamakaze ? .off : .on
        mamakazeRadio.state = settings.isMamakaze ? .on : .off
        choices = settings.layoutChoices()
        layoutTable.reloadData()
        selectCurrentRow()
        keyLayoutSegment.selectedSegment = settings.keyLayout == "40" ? 1 : 0
        keyboardKindSegment.selectedSegment =
            ["ansi": 1, "jis": 2, "iso": 3][settings.keyboardKindOverride ?? ""] ?? 0
        userDictPathLabel.stringValue =
            settings.userDictionaryPath ?? Self.defaultUserDictionaryPath
        rulePathLabel.stringValue =
            settings.ruleFilePath ?? Self.defaultRuleFilePath
        azikCheckbox.state = settings.azikEnabled ? .on : .off
        azikCheckbox.isEnabled = settings.isMamakaze
        reloadButton.isEnabled = settings.isMamakaze
        guidePanelCheckbox.state = settings.guidePanelVisible ? .on : .off
        kanjiPanelCheckbox.state = settings.kanjiPanelVisible ? .on : .off
        panelLayoutSegment.selectedSegment = settings.panelIsSquare ? 0 : 1
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "詩風"
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        versionLabel.stringValue = "\(name) \(version)"
        dictionaryLabel.stringValue = "辞書：\(dictionaryInfo?() ?? "")"
    }

    private static let defaultUserDictionaryPath =
        NSHomeDirectory() + "/Library/Application Support/Utakaze/user-dictionary.txt"
    private static let defaultRuleFilePath =
        NSHomeDirectory() + "/Library/Application Support/Utakaze/my.rule"

    private func selectCurrentRow() {
        let id = settings.selectedChoiceID()
        if let row = choices.firstIndex(where: { $0.id == id }) {
            layoutTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    // MARK: - 操作

    @objc private func modelKindChanged(_ sender: NSButton) {
        settings.setMamakaze(sender === mamakazeRadio)
        onSettingsChanged?()
        refresh()
    }

    @objc private func keyLayoutChanged(_ sender: NSSegmentedControl) {
        settings.keyLayout = sender.selectedSegment == 1 ? "40" : "30"
        onSettingsChanged?()
    }

    @objc private func keyboardKindChanged(_ sender: NSSegmentedControl) {
        let values: [String?] = [nil, "ansi", "jis", "iso"]
        settings.keyboardKindOverride = values[sender.selectedSegment]
        onSettingsChanged?()
    }

    @objc private func azikChanged(_ sender: NSButton) {
        settings.azikEnabled = sender.state == .on
        // AZIK の切り替えはモデルの activate 同期で反映される
        // （入力メニューの toggleAzik と同じ流儀）
        if settings.isMamakaze {
            onSettingsChanged?()
        }
    }

    @objc private func reloadRulesTapped(_ sender: NSButton) {
        reloadRules?()
    }

    @objc private func guidePanelChanged(_ sender: NSButton) {
        settings.guidePanelVisible = sender.state == .on
        onSettingsChanged?()
    }

    @objc private func kanjiPanelChanged(_ sender: NSButton) {
        settings.kanjiPanelVisible = sender.state == .on
        onSettingsChanged?()
    }

    @objc private func panelLayoutChanged(_ sender: NSSegmentedControl) {
        settings.panelIsSquare = sender.selectedSegment == 0
        onSettingsChanged?()
    }

    @objc private func chooseUserDictionary(_ sender: NSButton) {
        choosePath(current: settings.userDictionaryPath ?? Self.defaultUserDictionaryPath) { [weak self] path in
            guard let self else { return }
            let old = self.settings.userDictionaryPath
            self.settings.userDictionaryPath = path
            self.onSettingsChanged?()
            // 読み直しの成否はモデル側の読み込みで決まる。存在しない
            // ファイルを選んだ場合は前の値に戻して知らせる
            // （未決事項4への既定：確認は出さず、失敗時だけ知らせる）
            if !FileManager.default.fileExists(atPath: path) {
                self.settings.userDictionaryPath = old
                self.onSettingsChanged?()
                self.showPathError("ユーザー辞書")
            }
            self.refresh()
        }
    }

    @objc private func chooseRuleFile(_ sender: NSButton) {
        choosePath(current: settings.ruleFilePath ?? Self.defaultRuleFilePath) { [weak self] path in
            guard let self else { return }
            let old = self.settings.ruleFilePath
            self.settings.ruleFilePath = path
            self.onSettingsChanged?()
            if !FileManager.default.fileExists(atPath: path) {
                self.settings.ruleFilePath = old
                self.onSettingsChanged?()
                self.showPathError("my.rule")
            }
            self.refresh()
        }
    }

    private func choosePath(current: String, completion: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: (current as NSString).deletingLastPathComponent)
        panel.nameFieldStringValue = (current as NSString).lastPathComponent
        guard let window else { return }
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url {
                completion(url.path)
            }
        }
    }

    private func showPathError(_ what: String) {
        let alert = NSAlert()
        alert.messageText = "\(what) のファイルが見つかりませんでした"
        alert.informativeText = "置き場所は前の値に戻しました。"
        alert.alertStyle = .warning
        if let window {
            alert.beginSheetModal(for: window)
        }
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int { choices.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard choices.indices.contains(row), let column = tableColumn else { return nil }
        let choice = choices[row]
        let cell = NSTableCellView()
        let text = NSTextField(labelWithString:
            column.identifier.rawValue == "name" ? choice.title : (choice.detail ?? ""))
        text.textColor = choice.enabled ? .labelColor : .disabledControlTextColor
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        cell.textField = text
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = layoutTable.selectedRow
        guard choices.indices.contains(row) else { return }
        let choice = choices[row]
        guard choice.enabled else {
            selectCurrentRow()   // 選べない行は選択を戻す
            return
        }
        guard choice.id != settings.selectedChoiceID() else { return }
        settings.select(choiceID: choice.id)
        onSettingsChanged?()
    }
}
