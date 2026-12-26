import Cocoa

// 仮想鍵盤ウィンドウ（第4段）。
// 面の内容を、キャレット近くのパネルに3段×10キーの鍵盤として表示する。
// 「覚えていなくても使える」という最優先原則の本体（SPEC 2.1／2.8）。
// 表示遅延は UserDefaults の faceShowDelayMs（ミリ秒、既定0）で設定できる。
//   例：defaults write com.juntera.inputmethod.gifu faceShowDelayMs -int 300
// 面送り（表示中の面の差し替え）には遅延を付けず、即時に更新する。
// v0.22：セルを 46pt から約80%の 37pt に縮小した（本人の指示）。
// 大・中・小のサイズ切り替えオプションは将来の課題。
// v0.23：顔文字（KF）のような長い文字列は、セル幅に収まるよう
// フォントを自動で縮小して表示する（makeCell）。
// v0.24：特殊鍵盤の表示中は、見出し行の右端に「閉じる」ボタンを出す
// （本人の案。コントローラが showsCloseButton と onCloseRequested を設定する）
// v0.30：調パネルの色付け（スタック4。cellStyles でセルごとの分類を受け、
// Space「かな配列『調』」の色分け＋清音＞濁音＞ぱ行の段階を塗る）と、
// 鍵盤の斜行配置（スタック5。オプション panelLayout="staggered" が既定、
// "square" で従来の正方配置。段ごとに実キーボード並みの段差を付ける）
final class FaceWindow: NSObject {
    static let shared = FaceWindow()

    private var panel: NSPanel?
    private var pendingShow: DispatchWorkItem?
    private var currentSignature = ""   // 表示中／表示予約中の面の識別子

    /// 「閉じる」ボタンを出すかどうか（特殊鍵盤の時だけ true にされる）
    var showsCloseButton = false
    /// 「閉じる」ボタンが押された時の処理（コントローラが設定する）
    var onCloseRequested: (() -> Void)?
    /// パネルが実際に見えているか（位置の凍結判定に使う）
    var isVisible: Bool { panel?.isVisible ?? false }

    private override init() { super.init() }

    @objc private func closeTapped() {
        onCloseRequested?()
    }

    /// 面を表示する。未表示なら遅延設定に従い、表示中なら即時に差し替える。
    /// cellStyles は調パネル専用の色分け分類（v0.30）。nil なら従来表示
    /// cellSize はセルの一辺（標準＝37）。cellWidth はセルの横幅
    /// （0＝cellSize と同じ）。儘風モデルの Abbrev 面が 46／69 で使う
    /// （第C段 C4。儘風の FaceWindow と同じ引数の形）
    func show(reading: String, faceIndex: Int, totalFaces: Int,
              cells: [String], keyOrder: [Character], variants: Set<UInt32>, caretRect: NSRect,
              cellStyles: [FaceCellStyle]? = nil,
              cellSize: CGFloat = 37, cellWidth: CGFloat = 0,
              rowCounts: [Int]? = nil) {
        let signature = "\(reading)|\(faceIndex)|\(cellSize)|\(cellWidth)|\(rowCounts?.map(String.init).joined(separator: ",") ?? "-")"
        currentSignature = signature
        if let panel = panel, panel.isVisible {
            update(panel: panel, reading: reading, faceIndex: faceIndex,
                   totalFaces: totalFaces, cells: cells, keyOrder: keyOrder, variants: variants,
                   cellStyles: cellStyles, cellSize: cellSize, cellWidth: cellWidth,
                   rowCounts: rowCounts)
            position(panel: panel, caretRect: caretRect)
            return
        }
        let delayMs = UserDefaults.standard.integer(forKey: "faceShowDelayMs")
        if delayMs <= 0 {
            present(reading: reading, faceIndex: faceIndex, totalFaces: totalFaces,
                    cells: cells, keyOrder: keyOrder, variants: variants, caretRect: caretRect,
                    cellStyles: cellStyles, cellSize: cellSize, cellWidth: cellWidth,
                    rowCounts: rowCounts)
            return
        }
        pendingShow?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.currentSignature == signature else { return }
            self.present(reading: reading, faceIndex: faceIndex, totalFaces: totalFaces,
                         cells: cells, keyOrder: keyOrder, variants: variants, caretRect: caretRect,
                         cellStyles: cellStyles, cellSize: cellSize, cellWidth: cellWidth,
                         rowCounts: rowCounts)
        }
        pendingShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delayMs), execute: work)
    }

    func hide() {
        currentSignature = ""
        pendingShow?.cancel()
        pendingShow = nil
        panel?.orderOut(nil)
    }

    private func present(reading: String, faceIndex: Int, totalFaces: Int,
                         cells: [String], keyOrder: [Character], variants: Set<UInt32>, caretRect: NSRect,
                         cellStyles: [FaceCellStyle]? = nil,
                         cellSize: CGFloat = 37, cellWidth: CGFloat = 0,
                         rowCounts: [Int]? = nil) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        update(panel: panel, reading: reading, faceIndex: faceIndex,
               totalFaces: totalFaces, cells: cells, keyOrder: keyOrder, variants: variants,
               cellStyles: cellStyles, cellSize: cellSize, cellWidth: cellWidth,
               rowCounts: rowCounts)
        position(panel: panel, caretRect: caretRect)
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 200),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    private func update(panel: NSPanel, reading: String, faceIndex: Int, totalFaces: Int,
                        cells: [String], keyOrder: [Character], variants: Set<UInt32>,
                        cellStyles: [FaceCellStyle]? = nil,
                        cellSize: CGFloat = 37, cellWidth: CGFloat = 0,
                        rowCounts: [Int]? = nil) {
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 6
        root.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)

        let header = NSTextField(labelWithString: "\(reading)　\(faceIndex + 1)面／\(totalFaces)面")
        header.font = NSFont.systemFont(ofSize: 12)
        header.textColor = .secondaryLabelColor
        if showsCloseButton {
            // 見出し行の右端に「閉じる」ボタン（v0.24、本人の案）
            let headerRow = NSStackView()
            headerRow.orientation = .horizontal
            headerRow.spacing = 8
            headerRow.addArrangedSubview(header)
            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            headerRow.addArrangedSubview(spacer)
            let button = NSButton(title: "閉じる（ESC）", target: self, action: #selector(closeTapped))
            button.font = NSFont.systemFont(ofSize: 11)
            button.bezelStyle = .roundRect
            button.setContentHuggingPriority(.required, for: .horizontal)
            headerRow.addArrangedSubview(button)
            root.addArrangedSubview(headerRow)
        } else {
            root.addArrangedSubview(header)
        }

        // 斜行配置（v0.30、スタック5）：オプション panelLayout が "square"
        // の時だけ正方配置にし、未設定・その他は斜行（擬風の既定）。
        // 段差は実キーボード並み（A段は Q段より約0.25キー、Z段は約0.75キー
        // 右へ。1キーはセル37＋間隔4＝41pt）。左右の手の間の空きは正方と同じ
        let staggered = UserDefaults.standard.string(forKey: "panelLayout") != "square"
        // 段差表はキー順の段構成に合わせる。30キー版は [Q段, A段, Z段, 予備]。
        // 40キー版（v0.34／詩風0.2）は [数字段, Q段, A段, Z段] になるため、
        // 数字段は Q段と同位置を初期値とする（相対段差の具体値は実機で調整）
        let rowOffsets: [CGFloat] = keyOrder.count > 30 ? [0, 0, 10, 31] : [0, 10, 31, 0]

        // キー順を段に分けて鍵盤を組む。段の切り方は、段ごとのキー数が
        // 指定された時（JSON 配列のガイド面。花は 1＋11＋11＋11 等）は
        // その数で、無ければ従来どおり10キーずつ。段差は実際の段番号で
        // 段差表を引く（表の選び方は従来どおりキー総数で決める）
        let rowRanges: [(start: Int, count: Int)]
        if let rowCounts = rowCounts, !rowCounts.isEmpty,
           rowCounts.reduce(0, +) == keyOrder.count {
            var ranges: [(start: Int, count: Int)] = []
            var start = 0
            for count in rowCounts {
                ranges.append((start: start, count: count))
                start += count
            }
            rowRanges = ranges
        } else {
            rowRanges = stride(from: 0, to: keyOrder.count, by: 10).map {
                (start: $0, count: min(10, keyOrder.count - $0))
            }
        }
        for (rowIndex, range) in rowRanges.enumerated() {
            let rowStart = range.start
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 4
            if staggered, rowIndex < rowOffsets.count, rowOffsets[rowIndex] > 0 {
                let lead = NSView()
                lead.translatesAutoresizingMaskIntoConstraints = false
                lead.widthAnchor.constraint(equalToConstant: rowOffsets[rowIndex]).isActive = true
                row.addArrangedSubview(lead)
            }
            for pos in rowStart..<(rowStart + range.count) {
                let kanji = cells.indices.contains(pos) ? cells[pos] : ""
                let style = cellStyles.flatMap { $0.indices.contains(pos) ? $0[pos] : nil }
                row.addArrangedSubview(makeCell(key: keyOrder[pos], kanji: kanji,
                                                isVariant: kanji.unicodeScalars.first.map { variants.contains($0.value) } ?? false,
                                                style: style, cellSize: cellSize, cellWidth: cellWidth))
                if pos - rowStart == 4 {
                    // 左右の手の間に空き間を空ける（中央が分からず打ち間違える対策、v0.17）
                    let spacer = NSView()
                    spacer.translatesAutoresizingMaskIntoConstraints = false
                    spacer.widthAnchor.constraint(equalToConstant: 16).isActive = true
                    row.addArrangedSubview(spacer)
                }
            }
            root.addArrangedSubview(row)
        }

        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        container.layer?.cornerRadius = 10
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor.separatorColor.cgColor
        container.addSubview(root)
        root.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            root.topAnchor.constraint(equalTo: container.topAnchor),
            root.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        panel.contentView = container
        let size = container.fittingSize
        panel.setContentSize(size)
    }

    /// セルの色一式（v0.30、スタック4）。色値の正本は Space「かな配列
    /// 『調』（しらべ）」の CSS 変数で、ライト／ダークの対で持つ
    private struct CellPalette {
        var background: NSColor?   // nil は透明（拡張キー）
        var border: NSColor
        var borderWidth: CGFloat
        var dashed: Bool
        var text: NSColor
        var subText: NSColor
    }

    private static func hexColor(_ hex: String) -> NSColor {
        var v: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&v)
        return NSColor(red: CGFloat((v >> 16) & 0xff) / 255,
                       green: CGFloat((v >> 8) & 0xff) / 255,
                       blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    private func palette(for style: FaceCellStyle, dark: Bool) -> CellPalette {
        let main = Self.hexColor(dark ? "f3ede1" : "211e1a")
        let sub = Self.hexColor(dark ? "a89f8f" : "7a7368")
        let frame = Self.hexColor(dark ? "4a4236" : "d6cbb6")
        switch style {
        case .plain:
            return CellPalette(background: .controlBackgroundColor, border: .separatorColor,
                               borderWidth: 1, dashed: false,
                               text: .labelColor, subText: .tertiaryLabelColor)
        case .vowel:
            return CellPalette(background: Self.hexColor(dark ? "451a03" : "fef3c7"),
                               border: Self.hexColor(dark ? "b45309" : "f59e0b"),
                               borderWidth: 1, dashed: false, text: main, subText: sub)
        case .shift:
            // シフトは濃い地に白ヌキ（ダークでは白黒反転。Space の指定どおり）
            let bg = Self.hexColor(dark ? "f3ede1" : "211e1a")
            let fg = Self.hexColor(dark ? "1c1917" : "fff7ed")
            return CellPalette(background: bg, border: bg, borderWidth: 1, dashed: false,
                               text: fg, subText: fg.withAlphaComponent(0.75))
        case .yoon:
            return CellPalette(background: Self.hexColor(dark ? "134e4a" : "ccfbf1"),
                               border: Self.hexColor(dark ? "2dd4bf" : "115e59"),
                               borderWidth: 2, dashed: false, text: main, subText: sub)
        case .independent:
            return CellPalette(background: Self.hexColor(dark ? "1a2e05" : "ecfccb"),
                               border: frame, borderWidth: 1, dashed: false,
                               text: main, subText: sub)
        case .seion:
            return CellPalette(background: Self.hexColor(dark ? "2a2620" : "fffdf7"),
                               border: frame, borderWidth: 1, dashed: false,
                               text: main, subText: sub)
        case .dakuon:
            // 清音より一段目立たなく（地を少し沈め、文字を少し落とす）
            return CellPalette(background: Self.hexColor(dark ? "332e26" : "f6efe0"),
                               border: frame, borderWidth: 1, dashed: false,
                               text: Self.hexColor(dark ? "cfc6b4" : "453f35"), subText: sub)
        case .paon:
            // 濁音よりさらに一段目立たなく
            return CellPalette(background: Self.hexColor(dark ? "3a352b" : "eee6d2"),
                               border: Self.hexColor(dark ? "554c3c" : "cfc4ab"),
                               borderWidth: 1, dashed: false,
                               text: Self.hexColor(dark ? "a89f8f" : "6b6459"), subText: sub)
        case .extKey:
            return CellPalette(background: nil, border: frame, borderWidth: 1, dashed: true,
                               text: sub, subText: sub)
        }
    }

    private func makeCell(key: Character, kanji: String, isVariant: Bool,
                          style: FaceCellStyle? = nil,
                          cellSize: CGFloat = 37, cellWidth: CGFloat = 0) -> NSView {
        let width = cellWidth > 0 ? cellWidth : cellSize
        let cell = NSView()
        cell.wantsLayer = true
        // 動的カラーの cgColor は IME プロセスでは正しく解決されないことが
        // あるため、現在の見た目から具体色を選んで直接塗る（v0.13）
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .vibrantDark]) != nil
        let pal = style.map { palette(for: $0, dark: dark) }
        if let pal = pal {
            cell.layer?.backgroundColor = (pal.background ?? .clear).cgColor
            cell.layer?.borderColor = pal.border.cgColor
            cell.layer?.borderWidth = pal.dashed ? 0 : pal.borderWidth
            if pal.dashed {
                // 拡張キーは破線の枠（Space の指定。CALayer の枠は破線に
                // できないので、図形レイヤを重ねる）
                let shape = CAShapeLayer()
                shape.path = CGPath(roundedRect: CGRect(x: 0.5, y: 0.5, width: width - 1, height: cellSize - 1),
                                    cornerWidth: 6, cornerHeight: 6, transform: nil)
                shape.fillColor = NSColor.clear.cgColor
                shape.strokeColor = pal.border.cgColor
                shape.lineWidth = 1
                shape.lineDashPattern = [4, 3]
                cell.layer?.addSublayer(shape)
            }
        } else if isVariant {
            // 旧字体・異体字は淡い暖色で色分けする（派手にしすぎて目が疲れない程度に）
            let tint = dark ? NSColor(red: 0.38, green: 0.32, blue: 0.20, alpha: 1)
                            : NSColor(red: 0.99, green: 0.93, blue: 0.78, alpha: 1)
            cell.layer?.backgroundColor = tint.cgColor
            cell.layer?.borderWidth = (key == "d" || key == "k") ? 3 : 1
            cell.layer?.borderColor = NSColor.separatorColor.cgColor
        } else {
            cell.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            // 中指ホームの D と K は枠を太くして見分けやすくする
            // （v0.17 で F／J に付けたが、本人の実感で D／K の方が分かりよいため v0.17c で変更）
            cell.layer?.borderWidth = (key == "d" || key == "k") ? 3 : 1
            cell.layer?.borderColor = NSColor.separatorColor.cgColor
        }
        cell.layer?.cornerRadius = 6
        cell.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            cell.widthAnchor.constraint(equalToConstant: width),
            cell.heightAnchor.constraint(equalToConstant: cellSize),
        ])

        let keyLabel = NSTextField(labelWithString: String(key).uppercased())
        keyLabel.font = NSFont.systemFont(ofSize: 9)
        keyLabel.textColor = pal?.subText ?? .tertiaryLabelColor
        keyLabel.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(keyLabel)
        NSLayoutConstraint.activate([
            keyLabel.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            keyLabel.topAnchor.constraint(equalTo: cell.topAnchor, constant: 3),
        ])

        if !kanji.isEmpty {
            // 五十音の行ラベル（「か行」等）の「行」の字は縦横50%相当に
            // 小さくする（スタック4）。詩風0.3e（スタック23）で、対象を
            // 「2文字目が『行』のラベル」へ広げた：「あ行」（母音色）や
            // 「な行・ん」（複数行にまたがるキー。TUT のアイドル面）でも
            // 「行」だけを小さくする。幅の計測も、縮小後の実幅（「行」を
            // 半分として数えた幅）で行う
            let chars = Array(kanji)
            let rowLabelIndex: Int? = {
                guard (style == .seion || style == .dakuon || style == .paon
                        || style == .vowel),
                      chars.count >= 2, chars[1] == "行" else { return nil }
                return 1
            }()
            // 顔文字など長い文字列は、16pt で測った幅がセル内幅
            // （セル幅−4pt）を超える分だけフォントを縮小する
            // （v0.23）。下限は 7pt
            var fontSize: CGFloat = 16
            let innerWidth = width - 4
            var measured = (kanji as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 16)]).width
            if rowLabelIndex != nil {
                let gyoWidth = ("行" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 16)]).width
                measured -= gyoWidth / 2
            }
            if measured > innerWidth {
                fontSize = max(7, 16 * innerWidth / measured)
            }
            let textColor = pal?.text ?? .labelColor
            let kanjiLabel: NSTextField
            if let rowLabelIndex = rowLabelIndex {
                let attr = NSMutableAttributedString(
                    string: kanji,
                    attributes: [.font: NSFont.systemFont(ofSize: fontSize),
                                 .foregroundColor: textColor])
                attr.addAttributes([.font: NSFont.systemFont(ofSize: fontSize * 0.5)],
                                   range: NSRange(location: rowLabelIndex, length: 1))
                kanjiLabel = NSTextField(labelWithAttributedString: attr)
            } else {
                kanjiLabel = NSTextField(labelWithString: kanji)
                kanjiLabel.font = NSFont.systemFont(ofSize: fontSize)
                kanjiLabel.textColor = textColor
            }
            kanjiLabel.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(kanjiLabel)
            NSLayoutConstraint.activate([
                kanjiLabel.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                kanjiLabel.centerYAnchor.constraint(equalTo: cell.centerYAnchor, constant: 4),
            ])
        }
        return cell
    }

    /// キャレットのすぐ下に置く。下に収まらなければ上に出す。画面端では内側へ寄せる。
    /// 余白は 8pt ＋矩形の高さの不足分：高さ14程度の小さい矩形を返すアプリ
    /// （テキストエディット等）では実際の字の下端が矩形より下に出るため、
    /// 高さ20を目安に不足分だけ余白を広げて、打っている行に被らないようにする。
    private func position(panel: NSPanel, caretRect: NSRect) {
        let frame = panel.frame
        let gap: CGFloat = 8 + max(0, 20 - caretRect.height)
        let screen = NSScreen.screens.first { $0.frame.contains(caretRect.origin) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            panel.setFrameOrigin(NSPoint(x: caretRect.minX, y: caretRect.minY - frame.height - gap))
            return
        }
        var origin = NSPoint(x: caretRect.minX, y: caretRect.minY - frame.height - gap)
        if origin.y < visible.minY {
            origin.y = caretRect.maxY + 8
        }
        origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - frame.width - 4)
        origin.y = min(origin.y, visible.maxY - frame.height - 4)
        panel.setFrameOrigin(origin)
    }
}
