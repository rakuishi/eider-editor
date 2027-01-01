import AppKit
import EiderCore

/// Markdown とコードの色分け。本文（textStorage）には手を加えず、表示用の一時的な属性で色を付ける。
/// 大きなファイルでも軽いよう、色を付けるのは画面に見えている範囲（と前後少し）だけ。
final class SyntaxHighlighter {
    enum Language: Equatable {
        case plain
        case markdown
        case code(Syntax)
    }

    /// 余白の文字数の上限（片側）
    private static let maxMargin = 5000

    private unowned let textView: EditorTextView
    var language = Language.plain {
        didSet {
            guard language != oldValue else { return }
            if language == .plain { clear() } else { invalidate() }
        }
    }

    /// 色を付けた範囲（次に消す範囲）
    private var highlighted = NSRange(location: 0, length: 0)
    /// Markdown のコードブロックの位置。本文が変わったら作り直す
    private var codeBlocks: [Markdown.CodeBlock]?
    private var scheduled = false

    init(textView: EditorTextView) {
        self.textView = textView
    }

    /// 本文が変わった（コードブロックの位置も変わりうる）
    func invalidate() {
        codeBlocks = nil
        scheduleRefresh()
    }

    /// スクロールなどで見えている範囲が変わった
    func visibleAreaDidChange() {
        guard language != .plain else { return }
        refresh()
    }

    /// 編集の途中でレイアウトを問い合わせないよう、次のループでまとめて付け直す
    private func scheduleRefresh() {
        guard language != .plain, !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.refresh()
        }
    }

    private func clear() {
        guard let lm = textView.layoutManager, let length = textView.textStorage?.length else { return }
        let range = NSIntersectionRange(highlighted, NSRange(location: 0, length: length))
        if range.length > 0 { lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range) }
        highlighted = NSRange(location: 0, length: 0)
    }

    private func refresh() {
        guard language != .plain, let lm = textView.layoutManager else { return }
        clear()
        let text = textView.storageString
        let lines = textView.lineIndex
        let length = text.length
        guard length > 0 else { return }

        // 見えている行の前後に、画面 1 枚分ずつ余白をとる。長い行が並ぶときは文字数で抑える
        let visible = textView.visibleLines()
        let target = lines.expand(visible, byLines: max(visible.count, 20), maxLength: Self.maxMargin, totalLength: length)
        let first = target.lowerBound
        let last = target.upperBound

        let areaStart = lines.start(ofLine: first)
        let areaEnd = last + 1 < lines.lineCount ? lines.start(ofLine: last + 1) : length
        let area = NSRange(location: areaStart, length: areaEnd - areaStart)
        // 編集で位置がずれた古い色も残らないよう、付ける範囲もいったん消す
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: area)

        func color(_ range: NSRange, _ color: NSColor) {
            lm.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: range)
        }
        switch language {
        case .plain:
            break
        case .markdown:
            let blocks = codeBlocks ?? Markdown.codeBlocks(in: text, lines: lines)
            codeBlocks = blocks
            for line in first...last {
                let start = lines.start(ofLine: line)
                let end = lines.contentEnd(ofLine: line, totalLength: length)
                guard end > start else { continue }
                var inBlock = false
                var isFence = false
                if let block = Markdown.block(containing: line, in: blocks) {
                    isFence = line == block.open || line == block.close
                    inBlock = !isFence
                }
                for span in Markdown.spans(in: text, lineStart: start, lineEnd: end,
                                           codeBlockLine: inBlock, fenceLine: isFence) {
                    color(span.range, Palette.markdown(span.style))
                }
            }
        case .code(let syntax):
            for line in first...last {
                let end = lines.contentEnd(ofLine: line, totalLength: length)
                for token in syntax.tokens(in: text, lineStart: lines.start(ofLine: line), lineEnd: end) {
                    color(token.range, Palette.syntax(token.kind))
                }
            }
        }
        highlighted = area
    }
}
