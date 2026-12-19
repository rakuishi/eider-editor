import AppKit
import EiderCore

/// 角丸のラベル（ブランチ名の表示に使う）
final class ChipView: NSView {
    var text = "" { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    var tint: NSColor = .systemIndigo { didSet { needsDisplay = true } }
    private let font = NSFont.systemFont(ofSize: 11, weight: .medium)

    override var intrinsicContentSize: NSSize {
        let size = (text as NSString).size(withAttributes: [.font: font])
        return NSSize(width: ceil(size.width) + 16, height: 17)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        tint.withAlphaComponent(0.14).setFill()
        path.fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: tint]
        let size = (text as NSString).size(withAttributes: attrs)
        (text as NSString).draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
                                withAttributes: attrs)
    }
}

/// ウインドウ下部のステータスバー（カーソル位置・ブランチ・文字コード・改行コード）
final class StatusBarView: NSView {
    static let height: CGFloat = 24

    private let positionField = StatusBarView.makeLabel()
    private let branchChip = ChipView()
    private let encodingField = StatusBarView.makeLabel("UTF-8")
    private let lineEndingField = StatusBarView.makeLabel("LF")
    /// 改行コードの表示をクリックしたとき（引数はメニューを出す位置の基準になるビュー）
    var onLineEndingClick: ((NSView) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let left = NSStackView(views: [positionField])
        let right = NSStackView(views: [branchChip, encodingField, lineEndingField])
        right.spacing = 12
        for stack in [left, right] {
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
        }
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            left.centerYAnchor.constraint(equalTo: centerYAnchor),
            right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            right.centerYAnchor.constraint(equalTo: centerYAnchor),
            right.leadingAnchor.constraint(greaterThanOrEqualTo: left.trailingAnchor, constant: 12),
        ])
        branchChip.isHidden = true
        lineEndingField.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(lineEndingClicked)))
    }

    @objc private func lineEndingClicked() { onLineEndingClick?(lineEndingField) }

    required init?(coder: NSCoder) { fatalError() }

    private static func makeLabel(_ text: String = "") -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = NSFont.systemFont(ofSize: 11)
        field.textColor = .secondaryLabelColor
        field.lineBreakMode = .byTruncatingTail
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()  // 枠の外にはみ出して塗らない（macOS 14+ はクリップされない）
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    func setPosition(_ text: String) { positionField.stringValue = text }

    func setBranch(_ text: String?, tooltip: String?) {
        branchChip.isHidden = text == nil
        branchChip.text = text ?? ""
        branchChip.toolTip = tooltip
    }

    func setLineEnding(_ text: String, tooltip: String?) {
        lineEndingField.stringValue = text
        lineEndingField.toolTip = [tooltip, String(localized: "Click to change the line ending used when saving.")]
            .compactMap { $0 }.joined(separator: "\n")
    }
}
