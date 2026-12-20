import AppKit

/// ⌘F の検索。大きなファイルでも軽いように、
/// - ハイライトは画面に見えている範囲（と少しの余白）だけに付け、スクロールしたら付け直す
/// - 次／前への移動はその都度、今の位置から検索する（全文の一致をため込まない）
final class FindController {
    private unowned let textView: EditorTextView
    private(set) var query = ""
    private var isActive = false
    /// ハイライトを付けた範囲（次に消す範囲）
    private var highlighted = NSRange(location: 0, length: 0)
    private var work: DispatchWorkItem?

    private static let options: NSString.CompareOptions = [.caseInsensitive, .literal]

    init(textView: EditorTextView) {
        self.textView = textView
    }

    func activate() { isActive = true }

    func deactivate() {
        isActive = false
        work?.cancel()
        clearHighlights()
    }

    /// 検索語が変わった。入力が続くあいだは待ち、止まったら検索する
    func setQuery(_ newQuery: String) {
        query = newQuery
        schedule(after: 0.12) { [weak self] in
            self?.refreshHighlights()
            self?.selectNearest()
        }
    }

    /// 本文が編集された
    func textDidChange() {
        guard isActive else { return }
        schedule(after: 0.2) { [weak self] in self?.refreshHighlights() }
    }

    /// スクロールや大きさの変更で見えている範囲が変わった
    func visibleAreaDidChange() {
        guard isActive, !query.isEmpty else { return }
        refreshHighlights()
    }

    /// 検索語を確定させてすぐ検索する（検索バーを開いたときなど）
    func refreshNow() {
        work?.cancel()
        refreshHighlights()
    }

    /// 次（forward）／前の一致を選ぶ。末尾まで行ったら先頭に戻る
    func find(forward: Bool) {
        work?.cancel()
        refreshHighlights()
        guard let match = search(forward: forward, from: textView.selectedRange()) else { NSSound.beep(); return }
        select(match)
    }

    // MARK: -

    private func schedule(after delay: TimeInterval, _ body: @escaping () -> Void) {
        work?.cancel()
        let item = DispatchWorkItem(block: body)
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// 入力中は、今の選択の先頭から後ろへ向かっていちばん近い一致を選ぶ
    private func selectNearest() {
        guard !query.isEmpty else { return }
        let start = textView.selectedRange().location
        if let match = search(forward: true, from: NSRange(location: start, length: 0), inclusive: true) {
            select(match)
        }
    }

    private func search(forward: Bool, from selection: NSRange, inclusive: Bool = false) -> NSRange? {
        guard !query.isEmpty else { return nil }
        let text = textView.storageString
        let len = text.length
        func find(_ range: NSRange, backwards: Bool) -> NSRange? {
            guard range.length > 0 else { return nil }
            var options = Self.options
            if backwards { options.insert(.backwards) }
            let r = text.range(of: query, options: options, range: range)
            return r.location == NSNotFound || r.length == 0 ? nil : r
        }
        if forward {
            let start = min(inclusive ? selection.location : selection.location + 1, len)
            return find(NSRange(location: start, length: len - start), backwards: false)
                ?? find(NSRange(location: 0, length: min(len, start + (query as NSString).length)), backwards: false)
        } else {
            // 今の位置より前で始まる一致（今の位置をまたぐものも含む）。なければ末尾から探し直す
            let end = min(len, selection.location + (query as NSString).length - 1)
            if let r = find(NSRange(location: 0, length: end), backwards: true), r.location < selection.location { return r }
            return find(NSRange(location: 0, length: len), backwards: true)
        }
    }

    private func select(_ match: NSRange) {
        textView.setSelectedRange(match)
        textView.scrollRangeToVisible(match)
        textView.showFindIndicator(for: match)
    }

    private func clearHighlights() {
        guard let lm = textView.layoutManager, let length = textView.textStorage?.length else { return }
        let range = NSIntersectionRange(highlighted, NSRange(location: 0, length: length))
        if range.length > 0 { lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range) }
        highlighted = NSRange(location: 0, length: 0)
    }

    /// 見えている範囲（前後に少し余白をとる）の一致を黄色で表示する
    private func refreshHighlights() {
        clearHighlights()
        guard isActive, !query.isEmpty, let lm = textView.layoutManager else { return }
        let text = textView.storageString
        let len = text.length
        let visible = textView.visibleCharacterRange()
        let margin = max(visible.length, 2000)
        let start = max(0, visible.location - margin)
        let end = min(len, NSMaxRange(visible) + margin)
        let area = NSRange(location: start, length: end - start)
        var range = area
        while range.length > 0 {
            let found = text.range(of: query, options: Self.options, range: range)
            guard found.location != NSNotFound, found.length > 0 else { break }
            lm.addTemporaryAttribute(.backgroundColor, value: Palette.findMatch, forCharacterRange: found)
            let next = NSMaxRange(found)
            range = NSRange(location: next, length: NSMaxRange(area) - next)
        }
        highlighted = area
    }
}
