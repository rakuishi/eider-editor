import AppKit
import EiderCore

// 制御コード（ESC や NUL など、そのままでは何も表示されない文字）を略称で見せる。
// 1. 字形を作るときに「制御文字」の印を付け、2 文字分の幅の空白として配置する（改行もさせない）
// 2. 本文を描いたあと、その空白の位置に略称を枠付きで重ねて描く

extension EditorViewController {
    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes charIndexes: UnsafePointer<Int>,
                       font aFont: NSFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        let count = glyphRange.length
        guard count > 0, let text = layoutManager.textStorage?.mutableString else { return 0 }
        // 対象の文字をまとめて取り出してから調べる（1 文字ずつ問い合わせるより速い）
        let first = charIndexes[0]
        let last = charIndexes[count - 1]
        guard last >= first else { return 0 }
        let span = NSRange(location: first, length: last - first + 1)
        var chars = [unichar](repeating: 0, count: span.length)
        chars.withUnsafeMutableBufferPointer { text.getCharacters($0.baseAddress!, range: span) }

        var changed: [NSLayoutManager.GlyphProperty]?
        for i in 0..<count {
            let offset = charIndexes[i] - first
            guard offset >= 0, offset < chars.count, ControlCharacters.isTarget(chars[offset]) else { continue }
            if changed == nil { changed = Array(UnsafeBufferPointer(start: props, count: count)) }
            changed![i] = .controlCharacter
        }
        guard let changed else { return 0 }   // 対象がなければ標準の処理に任せる
        changed.withUnsafeBufferPointer {
            layoutManager.setGlyphs(glyphs, properties: $0.baseAddress!, characterIndexes: charIndexes,
                                    font: aFont, forGlyphRange: glyphRange)
        }
        return count
    }

    /// 略称で見せる文字は空白として扱う（FF や NEL などでも改行しない）
    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldUse action: NSLayoutManager.ControlCharacterAction,
                       forControlCharacterAt charIndex: Int) -> NSLayoutManager.ControlCharacterAction {
        guard let text = layoutManager.textStorage?.mutableString, charIndex < text.length,
              ControlCharacters.isTarget(text.character(at: charIndex)) else { return action }
        return .whitespace
    }

    /// その空白の幅を決める（等幅フォントの 2 文字分）
    func layoutManager(_ layoutManager: NSLayoutManager,
                       boundingBoxForControlGlyphAt glyphIndex: Int,
                       for textContainer: NSTextContainer,
                       proposedLineFragment proposedRect: NSRect,
                       glyphPosition: NSPoint,
                       characterIndex charIndex: Int) -> NSRect {
        NSRect(x: glyphPosition.x, y: 0, width: textView.columnWidth * CGFloat(ControlCharacters.columns),
               height: proposedRect.height)
    }
}

extension EditorTextView {
    /// 見えている範囲の制御コードの位置に、略称を枠付きで描く
    func drawControlSymbols(in dirty: NSRect) {
        guard let lm = layoutManager, let tc = textContainer, let ts = textStorage, ts.length > 0 else { return }
        let text = ts.mutableString
        let visible = visibleCharacterRange()
        guard visible.length > 0 else { return }
        let origin = textContainerOrigin
        let baseSize = max(7, (font?.pointSize ?? 13) * 0.55)

        let chunk = 4096
        var buffer = [unichar](repeating: 0, count: chunk)
        var start = visible.location
        let end = NSMaxRange(visible)
        while start < end {
            let length = min(chunk, end - start)
            buffer.withUnsafeMutableBufferPointer { text.getCharacters($0.baseAddress!, range: NSRange(location: start, length: length)) }
            for i in 0..<length where ControlCharacters.isTarget(buffer[i]) {
                guard let name = ControlCharacters.name(for: buffer[i]) else { continue }
                // 見た目の位置で取る（文字の向きが入れ替わる範囲でも正しい場所に描くため）
                let glyph = lm.glyphIndexForCharacter(at: start + i)
                let rect = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc)
                    .offsetBy(dx: origin.x, dy: origin.y)
                let box = rect.insetBy(dx: 1, dy: max(1, rect.height * 0.14))
                guard box.width > 2, box.intersects(dirty) else { continue }
                drawControlChip(name, in: box, baseSize: baseSize)
            }
            start += length
        }
    }

    private func drawControlChip(_ name: String, in box: NSRect, baseSize: CGFloat) {
        Palette.controlSymbolBackground.setFill()
        NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
        // 枠に収まらなければ文字を小さくする
        var font = NSFont.systemFont(ofSize: baseSize, weight: .semibold, width: .condensed)
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Palette.controlSymbol]
        let string = name as NSString
        var size = string.size(withAttributes: attrs)
        let room = box.width - 2
        if size.width > room {
            font = NSFont.systemFont(ofSize: baseSize * room / size.width, weight: .semibold, width: .condensed)
            attrs[.font] = font
            size = string.size(withAttributes: attrs)
        }
        string.draw(at: NSPoint(x: box.midX - size.width / 2, y: box.midY - size.height / 2), withAttributes: attrs)
    }
}
