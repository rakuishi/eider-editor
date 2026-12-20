import AppKit

/// 行番号を描く左側の帯
final class GutterView: NSView {
    weak var textView: EditorTextView?

    override var isFlipped: Bool { true }

    var numberFont: NSFont {
        let size = max(8, (textView?.font?.pointSize ?? 13) * 0.85)
        return NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }

    func requiredWidth(lineCount: Int) -> CGFloat {
        let digits = max(3, String(lineCount).count)
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: numberFont]).width
        return ceil(CGFloat(digits) * digitWidth) + 18
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()  // 枠の外にはみ出して塗らない（macOS 14+ はクリップされない）
        guard let tv = textView else { return }

        let font = numberFont
        let current = tv.currentLine
        let normal: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.tertiaryLabelColor]
        let highlighted: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
        let right = bounds.width - 8

        for line in tv.visibleLines() {
            guard let r0 = tv.lineRect(line, firstFragmentOnly: true) else { continue }
            let r = convert(r0, from: tv)
            if r.maxY < dirtyRect.minY || r.minY > dirtyRect.maxY { continue }
            let number = String(line + 1) as NSString
            let attrs = line == current ? highlighted : normal
            let width = number.size(withAttributes: attrs).width
            let y = r.minY + tv.baselineOffset - font.ascender
            number.draw(at: NSPoint(x: right - width, y: y), withAttributes: attrs)
        }
    }
}
