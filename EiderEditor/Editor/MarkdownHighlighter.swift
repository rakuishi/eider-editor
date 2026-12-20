import AppKit
import EiderCore

/// Markdown の色分け。本文（textStorage）には手を加えず、表示用の一時的な属性で色を付ける。
/// 大きなファイルでも軽いよう、色を付けるのは画面に見えている範囲（と前後少し）だけ。
final class MarkdownHighlighter {
    private unowned let textView: EditorTextView
    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled { invalidate() } else { clear() }
        }
    }

    /// 色を付けた範囲（次に消す範囲）
    private var highlighted = NSRange(location: 0, length: 0)
    /// コードブロックの位置。本文が変わったら作り直す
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
        guard isEnabled else { return }
        refresh()
    }

    /// 編集の途中でレイアウトを問い合わせないよう、次のループでまとめて付け直す
    private func scheduleRefresh() {
        guard isEnabled, !scheduled else { return }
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
        guard isEnabled, let lm = textView.layoutManager else { return }
        clear()
        let text = textView.storageString
        let lines = textView.lineIndex
        let length = text.length
        guard length > 0 else { return }
        if codeBlocks == nil { codeBlocks = Markdown.codeBlocks(in: text, lines: lines) }
        let blocks = codeBlocks ?? []

        // 見えている行の前後に、画面 1 枚分ずつ余白をとる
        let visible = textView.visibleLines()
        let extra = max(visible.count, 20)
        let first = max(0, visible.lowerBound - extra)
        let last = min(lines.lineCount - 1, visible.upperBound + extra)

        let areaStart = lines.start(ofLine: first)
        let areaEnd = last + 1 < lines.lineCount ? lines.start(ofLine: last + 1) : length
        let area = NSRange(location: areaStart, length: areaEnd - areaStart)
        // 編集で位置がずれた古い色も残らないよう、付ける範囲もいったん消す
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: area)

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
                lm.addTemporaryAttribute(.foregroundColor, value: Palette.markdown(span.style), forCharacterRange: span.range)
            }
        }
        highlighted = area
    }
}
