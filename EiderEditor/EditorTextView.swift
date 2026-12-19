import AppKit
import EiderCore

/// テキストビュー本体。複数カーソル（⌘D / ⇧⌘D）、コンフリクトマーカーのチップ、制御コードの略称の描画を担当する。
final class EditorTextView: NSTextView {
    // MARK: - 行インデックス・行の高さ

    private(set) var lineIndex = LineIndex()
    var lineHeight: CGFloat = 17
    var baselineOffset: CGFloat = 13
    /// 1 文字分の幅（等幅フォント）。制御コードの略称の幅に使う
    var columnWidth: CGFloat = 8
    var baseAttributes: [NSAttributedString.Key: Any] = [:]

    // MARK: - 複数カーソル

    /// 空なら通常の単一選択モード。2 つ以上で複数カーソルモード。
    private(set) var carets: [Caret] = []
    private(set) var primaryIndex = 0
    private var internalSelectionDepth = 0
    private var applyingMultiEdit = false
    var onCaretsChanged: (() -> Void)?
    /// Esc（複数カーソルでないとき）。true を返したら処理済み
    var onCancel: (() -> Bool)?

    var isMultiCursor: Bool { carets.count > 1 }

    /// 空のカーソルから ⌘D で単語を選んだときは、以降も単語単位で一致させる（VS Code と同じ）
    private var wordSelection: NSRange?
    private var wholeWordSearch = false

    // MARK: - コンフリクトマーカー

    /// マーカーの種類と、マーカーの後ろに書かれた名前（例: "HEAD", "feature/x"）から、チップの文言を返す
    var conflictChipText: ((ConflictMarker, String) -> String?)? { didSet { needsDisplay = true } }

    private var highlightedLineRect: NSRect = .zero
    private var currentLineUpdateScheduled = false

    var storageString: NSString { textStorage?.mutableString ?? NSString() }

    func startObservingStorage() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(storageDidProcessEditing(_:)),
            name: NSTextStorage.didProcessEditingNotification, object: textStorage)
        lineIndex.rebuild(storageString)
    }

    @objc private func storageDidProcessEditing(_ note: Notification) {
        guard let ts = textStorage, ts.editedMask.contains(.editedCharacters) else { return }
        let edited = ts.editedRange
        let delta = ts.changeInLength
        lineIndex.update(editedRange: edited, changeInLength: delta, in: ts.mutableString)
        if !carets.isEmpty && !applyingMultiEdit {
            shiftCarets(editedRange: edited, delta: delta)
        }
    }

    /// IME の変換中などテキストビュー自身が行った編集に合わせて他のカーソルをずらす
    private func shiftCarets(editedRange: NSRange, delta: Int) {
        let oldStart = editedRange.location
        let oldEnd = editedRange.location + editedRange.length - delta
        let newEnd = NSMaxRange(editedRange)
        func shift(_ p: Int) -> Int {
            if p >= oldEnd { return p + delta }
            if p > oldStart { return min(p, newEnd) }
            return p
        }
        carets = carets.map { Caret(anchor: shift($0.anchor), head: shift($0.head)) }
        needsDisplay = true
    }

    // MARK: - 選択の管理

    private func withInternalSelection(_ body: () -> Void) {
        internalSelectionDepth += 1
        body()
        internalSelectionDepth -= 1
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting flag: Bool) {
        // クリックや取り消しなど、外部から選択が変わったら複数カーソルを解除する
        if !carets.isEmpty && internalSelectionDepth == 0 && !hasMarkedText() {
            carets = []
            primaryIndex = 0
            needsDisplay = true
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: flag)
            onCaretsChanged?()
        } else {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: flag)
        }
        scheduleCurrentLineUpdate()
    }

    private func setCarets(_ newCarets: [Caret], primary: Int, scroll: Bool = true) {
        let (normalized, p) = CaretOps.normalize(newCarets, primary: primary)
        if normalized.count <= 1 {
            let caret = normalized.first ?? Caret(range: selectedRange())
            carets = []
            primaryIndex = 0
            withInternalSelection { setSelectedRange(caret.range) }
            if scroll { scrollRangeToVisible(NSRange(location: caret.head, length: 0)) }
        } else {
            carets = normalized
            primaryIndex = p
            withInternalSelection { setSelectedRange(normalized[p].range) }
            if scroll { scrollRangeToVisible(NSRange(location: normalized[p].head, length: 0)) }
        }
        needsDisplay = true
        onCaretsChanged?()
    }

    func exitMultiCursor() {
        guard !carets.isEmpty else { return }
        setCarets([carets[primaryIndex]], primary: 0)
    }

    /// カーソル（主カーソル）のある行
    var currentLine: Int {
        let pos = carets.isEmpty ? selectedRange().location : carets[primaryIndex].head
        return lineIndex.line(containing: pos)
    }

    var primaryCaret: Caret {
        carets.isEmpty ? Caret(range: selectedRange()) : carets[primaryIndex]
    }

    // MARK: - ⌘D / ⇧⌘D

    @objc func selectNextOccurrence(_ sender: Any?) {
        let text = storageString
        if carets.isEmpty {
            let sel = selectedRange()
            if sel.length == 0 {
                let word = CaretOps.wordRange(at: sel.location, in: text)
                if word.length > 0 { setSelectedRange(word); wordSelection = word } else { NSSound.beep() }
                return
            }
            wholeWordSearch = sel == wordSelection
            carets = [Caret(anchor: sel.location, head: NSMaxRange(sel))]
            primaryIndex = 0
        }
        let primary = carets[primaryIndex]
        guard !primary.isEmpty else { NSSound.beep(); return }
        let needle = text.substring(with: primary.range)
        let found = CaretOps.nextOccurrence(
            of: needle, in: text, from: NSMaxRange(primary.range), excluding: carets.map(\.range),
            wholeWord: wholeWordSearch)
        guard let found else {
            NSSound.beep()
            if carets.count == 1 { carets = [] }
            return
        }
        var list = carets
        list.append(Caret(anchor: found.location, head: NSMaxRange(found)))
        setCarets(list, primary: list.count - 1)
    }

    @objc func selectAllOccurrences(_ sender: Any?) {
        let text = storageString
        var range = primaryCaret.range
        var wholeWord = isMultiCursor ? wholeWordSearch : range == wordSelection
        if range.length == 0 {
            range = CaretOps.wordRange(at: range.location, in: text)
            guard range.length > 0 else { NSSound.beep(); return }
            wholeWord = true
        }
        wholeWordSearch = wholeWord
        let needle = text.substring(with: range)
        let all = CaretOps.allOccurrences(of: needle, in: text, wholeWord: wholeWord)
        guard !all.isEmpty else { return }
        let primary = all.firstIndex(where: { $0.location == range.location }) ?? 0
        setCarets(all.map { Caret(range: $0) }, primary: primary)
    }

    // MARK: - 複数カーソルでの編集

    /// 昇順で重ならない範囲をまとめて置換する（1 回の取り消し操作になる）
    private func replaceAll(ranges: [NSRange], with strings: [String]) {
        guard performEdits(ranges: ranges, strings: strings) else { return }
        let newCarets = CaretOps.caretsAfterReplacing(Array(zip(ranges, strings)))
        setCarets(newCarets, primary: min(primaryIndex, newCarets.count - 1))
    }

    /// 昇順で重ならない範囲をまとめて置換する。カーソルは呼び出し側で設定する
    private func performEdits(ranges: [NSRange], strings: [String]) -> Bool {
        guard let ts = textStorage, !ranges.isEmpty else { return false }
        var changed = false
        withInternalSelection {
            guard shouldChangeText(inRanges: ranges.map { NSValue(range: $0) }, replacementStrings: strings) else { return }
            applyingMultiEdit = true
            ts.beginEditing()
            for i in stride(from: ranges.count - 1, through: 0, by: -1) {
                ts.replaceCharacters(in: ranges[i], with: NSAttributedString(string: strings[i], attributes: baseAttributes))
            }
            ts.endEditing()
            applyingMultiEdit = false
            didChangeText()
            changed = true
        }
        return changed
    }

    private func insertAtCarets(_ text: String) {
        replaceAll(ranges: carets.map(\.range), with: Array(repeating: text, count: carets.count))
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        // 外から入ってくる \r / \r\n を \n にそろえる（行番号や保存時の改行コードがずれないように）
        var string = string
        if let s = string as? String, s.utf8.contains(0x0D) {
            string = Newlines.normalize(s)
        } else if let a = string as? NSAttributedString, a.string.utf8.contains(0x0D) {
            string = Newlines.normalize(a.string)
        }
        guard isMultiCursor else {
            super.insertText(string, replacementRange: replacementRange)
            return
        }
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        guard hasMarkedText() else {
            insertAtCarets(text)
            return
        }
        // IME の確定: 主カーソルは標準の処理で確定させる（IME の状態を正しく終わらせるため）。
        // 自前で unmarkText を呼ぶと IME が確定をやり直し、文字が二重に入ることがある。
        withInternalSelection { super.insertText(string, replacementRange: replacementRange) }
        guard isMultiCursor else { return }
        // 主カーソル以外に同じ文字列を入れる（他のカーソル位置は storage の編集通知でずらし済み）
        let primaryEnd = NSMaxRange(selectedRange())
        carets[primaryIndex] = Caret(location: primaryEnd)
        var ranges = carets.map(\.range)
        var strings = Array(repeating: text, count: carets.count)
        ranges[primaryIndex] = NSRange(location: primaryEnd, length: 0)
        strings[primaryIndex] = ""
        replaceAll(ranges: ranges, with: strings)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if isMultiCursor {
            withInternalSelection { super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange) }
        } else {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        }
    }

    override func unmarkText() {
        if isMultiCursor {
            withInternalSelection { super.unmarkText() }
        } else {
            super.unmarkText()
        }
    }

    private typealias Motion = TextMotion.Motion

    private var motion: TextMotion {
        let ts = textStorage
        return TextMotion(text: storageString, lines: lineIndex) { p, forward in
            ts?.nextWord(from: p, forward: forward) ?? p
        }
    }

    private func deleteAtCarets(_ kind: TextMotion.Deletion) {
        let m = motion
        let ranges = carets.map { $0.isEmpty ? m.deletionRange(at: $0.head, kind) : $0.range }
        let merged = CaretOps.mergeOverlapping(ranges)
        replaceAll(ranges: merged, with: Array(repeating: "", count: merged.count))
    }

    private static let motionSelectors: [String: (Motion, Bool)] = [
        "moveLeft:": (.left, false), "moveBackward:": (.left, false),
        "moveRight:": (.right, false), "moveForward:": (.right, false),
        "moveUp:": (.up, false), "moveDown:": (.down, false),
        "moveWordLeft:": (.wordLeft, false), "moveWordBackward:": (.wordLeft, false),
        "moveWordRight:": (.wordRight, false), "moveWordForward:": (.wordRight, false),
        "moveToBeginningOfLine:": (.lineStart, false), "moveToLeftEndOfLine:": (.lineStart, false),
        "moveToBeginningOfParagraph:": (.lineStart, false),
        "moveToEndOfLine:": (.lineEnd, false), "moveToRightEndOfLine:": (.lineEnd, false),
        "moveToEndOfParagraph:": (.lineEnd, false),
        "moveToBeginningOfDocument:": (.docStart, false), "moveToEndOfDocument:": (.docEnd, false),
        "moveLeftAndModifySelection:": (.left, true), "moveBackwardAndModifySelection:": (.left, true),
        "moveRightAndModifySelection:": (.right, true), "moveForwardAndModifySelection:": (.right, true),
        "moveUpAndModifySelection:": (.up, true), "moveDownAndModifySelection:": (.down, true),
        "moveWordLeftAndModifySelection:": (.wordLeft, true), "moveWordBackwardAndModifySelection:": (.wordLeft, true),
        "moveWordRightAndModifySelection:": (.wordRight, true), "moveWordForwardAndModifySelection:": (.wordRight, true),
        "moveToBeginningOfLineAndModifySelection:": (.lineStart, true),
        "moveToLeftEndOfLineAndModifySelection:": (.lineStart, true),
        "moveToBeginningOfParagraphAndModifySelection:": (.lineStart, true),
        "moveToEndOfLineAndModifySelection:": (.lineEnd, true),
        "moveToRightEndOfLineAndModifySelection:": (.lineEnd, true),
        "moveToEndOfParagraphAndModifySelection:": (.lineEnd, true),
        "moveToBeginningOfDocumentAndModifySelection:": (.docStart, true),
        "moveToEndOfDocumentAndModifySelection:": (.docEnd, true),
    ]

    private func moveCarets(_ motion: Motion, extend: Bool) {
        let m = self.motion
        let moved: [Caret] = carets.map { c in
            if !extend && !c.isEmpty && (motion == .left || motion == .right) {
                return Caret(location: motion == .left ? c.range.location : NSMaxRange(c.range))
            }
            let p = m.target(from: c.head, motion)
            return extend ? Caret(anchor: c.anchor, head: p) : Caret(location: p)
        }
        setCarets(moved, primary: primaryIndex)
    }

    override func doCommand(by selector: Selector) {
        guard isMultiCursor else {
            if selector == #selector(cancelOperation(_:)), onCancel?() == true { return }
            super.doCommand(by: selector)
            return
        }
        let name = NSStringFromSelector(selector)
        if let (motion, extend) = Self.motionSelectors[name] {
            moveCarets(motion, extend: extend)
            return
        }
        switch name {
        case "insertNewline:", "insertLineBreak:", "insertParagraphSeparator:", "insertNewlineIgnoringFieldEditor:":
            let m = motion
            let strings = carets.map { "\n" + m.indentation(atLineOf: $0.range.location) }
            replaceAll(ranges: carets.map(\.range), with: strings)
        case "insertTab:", "insertTabIgnoringFieldEditor:":
            indent(outdent: false)
        case "insertBacktab:":
            indent(outdent: true)
        case "deleteBackward:", "deleteBackwardByDecomposingPreviousCharacter:":
            deleteAtCarets(.backward)
        case "deleteForward:":
            deleteAtCarets(.forward)
        case "deleteWordBackward:":
            deleteAtCarets(.wordBackward)
        case "deleteWordForward:":
            deleteAtCarets(.wordForward)
        case "deleteToBeginningOfLine:", "deleteToBeginningOfParagraph:":
            deleteAtCarets(.toLineStart)
        case "noop:":
            // 割り当てのないキー（⌃⇧D など）。複数カーソルは解除せず、警告音だけ鳴らす
            super.doCommand(by: selector)
        case "cancelOperation:":
            exitMultiCursor()
        default:
            exitMultiCursor()
            super.doCommand(by: selector)
        }
    }

    // MARK: - 日本語入力中の ⌃⇧ キー

    /// ⌃⇧ + 文字キーで選択を広げる操作（macOS 標準のキー割り当てと同じ）。キー配列によらないようキーコードで判定する
    private static let controlShiftSelectors: [UInt16: Selector] = [
        0: #selector(moveToBeginningOfParagraphAndModifySelection(_:)),   // A
        14: #selector(moveToEndOfParagraphAndModifySelection(_:)),        // E
        3: #selector(moveForwardAndModifySelection(_:)),                  // F
        11: #selector(moveBackwardAndModifySelection(_:)),                // B
        45: #selector(moveDownAndModifySelection(_:)),                    // N
        35: #selector(moveUpAndModifySelection(_:)),                      // P
    ]

    /// 日本語入力が有効だと、⌃⇧A などが入力メソッドに吸われてテキストビューまで届かないことがある。
    /// 変換中の文字がないときに限り、入力メソッドを通さずに選択の操作として実行する。
    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if flags == [.control, .shift], !hasMarkedText(), let selector = Self.controlShiftSelectors[event.keyCode] {
            doCommand(by: selector)
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - 字下げ（Tab / Shift+Tab）

    override func insertTab(_ sender: Any?) {
        guard !hasMarkedText() else { super.insertTab(sender); return }
        indent(outdent: false)
    }

    override func insertBacktab(_ sender: Any?) {
        guard !hasMarkedText() else { super.insertBacktab(sender); return }
        indent(outdent: true)
    }

    /// 1 段の幅はファイルの中の字下げから判断する。
    /// Tab: 選択範囲があれば、かかっている行をまとめて 1 段下げる。選択がなければカーソル位置に字下げを入れる
    ///      （リストの行では、カーソルの位置によらず行ごと下げる）
    /// Shift+Tab: カーソルや選択範囲のある行を 1 段上げる
    private func indent(outdent: Bool) {
        let text = storageString
        let lines = lineIndex
        let current = carets.isEmpty ? [primaryCaret] : carets
        let unit = Indentation.detect(in: text, lines: lines)

        var edits: [(NSRange, String)]
        if outdent || current.contains(where: { !$0.isEmpty }) {
            let targets = Indentation.targetLines(for: current.map(\.range), lines: lines)
            edits = outdent
                ? Indentation.outdentEdits(lines: targets, unit: unit, text: text, lines: lines)
                : Indentation.indentEdits(lines: targets, unit: unit, text: text, lines: lines)
        } else {
            var seen = Set<Int>()
            edits = []
            for caret in current.sorted(by: { $0.head < $1.head }) {
                let line = lines.line(containing: caret.head)
                let edit: (NSRange, String)
                if Indentation.isListItem(line: line, text: text, lines: lines) {
                    edit = (NSRange(location: lines.start(ofLine: line), length: 0), unit.string)
                } else {
                    edit = (NSRange(location: caret.head, length: 0),
                            Indentation.insertion(at: caret.head, unit: unit, text: text, lines: lines))
                }
                if seen.insert(edit.0.location).inserted { edits.append(edit) }
            }
            edits.sort { $0.0.location < $1.0.location }
        }
        guard !edits.isEmpty else { return }
        let primary = carets.isEmpty ? 0 : primaryIndex
        let moved = current.map { Indentation.map($0, through: edits) }
        guard performEdits(ranges: edits.map(\.0), strings: edits.map(\.1)) else { return }
        setCarets(moved, primary: primary)
    }

    // MARK: - 自動インデント

    override func insertNewline(_ sender: Any?) {
        guard !isMultiCursor else { doCommand(by: #selector(insertNewline(_:))); return }
        let sel = selectedRange()
        insertText("\n" + motion.indentation(atLineOf: sel.location), replacementRange: sel)
    }

    /// 単一カーソルの ⌃Enter などは標準では U+2028（行区切り文字）が入るので、普通の改行にする
    override func insertLineBreak(_ sender: Any?) { insertNewline(sender) }
    override func insertParagraphSeparator(_ sender: Any?) { insertNewline(sender) }

    // MARK: - コピー・ペースト

    override func copy(_ sender: Any?) {
        guard isMultiCursor else { super.copy(sender); return }
        let s = storageString
        let text = carets.map { s.substring(with: $0.range) }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    override func cut(_ sender: Any?) {
        guard isMultiCursor else { super.cut(sender); return }
        copy(sender)
        replaceAll(ranges: carets.map(\.range), with: Array(repeating: "", count: carets.count))
    }

    override func paste(_ sender: Any?) {
        guard var text = NSPasteboard.general.string(forType: .string) else { super.paste(sender); return }
        text = Newlines.normalize(text)
        if isMultiCursor {
            // 行数がカーソル数と同じなら 1 行ずつ配る
            let lines = text.components(separatedBy: "\n")
            let parts = lines.count == carets.count ? lines : Array(repeating: text, count: carets.count)
            replaceAll(ranges: carets.map(\.range), with: parts)
        } else {
            let sel = selectedRange()
            insertText(text, replacementRange: sel)
        }
    }

    // MARK: - ファイルのドロップで開く

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
           !urls.isEmpty, let app = NSApp.delegate as? AppDelegate {
            app.open(urls)
            return true
        }
        return super.performDragOperation(sender)
    }

    /// 他のアプリからドラッグした文字列なども改行を \n にそろえて入れる
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard let string = pboard.string(forType: .string), string.utf8.contains(0x0D) else {
            return super.readSelection(from: pboard, type: type)
        }
        insertText(Newlines.normalize(string), replacementRange: selectedRange())
        return true
    }

    // MARK: - レイアウトの補助

    func visibleCharacterRange() -> NSRange {
        guard let lm = layoutManager, let tc = textContainer else { return NSRange(location: 0, length: 0) }
        var rect = visibleRect
        rect.origin.y -= textContainerOrigin.y
        rect.origin.x = 0
        rect.size.width = max(bounds.width, 1)
        let glyphs = lm.glyphRange(forBoundingRect: rect, in: tc)
        return lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    }

    func visibleLines() -> ClosedRange<Int> {
        let chars = visibleCharacterRange()
        let first = lineIndex.line(containing: chars.location)
        let last = min(lineIndex.line(containing: NSMaxRange(chars)) + 1, lineIndex.lineCount - 1)
        return first...max(first, last)
    }

    /// 論理行の矩形（ビュー座標、横幅いっぱい）。折り返している場合は全体を含む。
    func lineRect(_ line: Int, firstFragmentOnly: Bool = false) -> NSRect? {
        guard let lm = layoutManager, let ts = textStorage,
              line >= 0, line < lineIndex.lineCount else { return nil }
        let len = ts.length
        let start = lineIndex.start(ofLine: line)
        var rect: NSRect
        if start >= len {
            rect = lm.extraLineFragmentRect
            if rect.isEmpty {
                if len == 0 { rect = NSRect(x: 0, y: 0, width: 1, height: lineHeight) } else { return nil }
            }
        } else {
            let end = lineIndex.contentEnd(ofLine: line, totalLength: len)
            let firstGlyph = lm.glyphIndexForCharacter(at: start)
            rect = lm.lineFragmentRect(forGlyphAt: firstGlyph, effectiveRange: nil)
            if !firstFragmentOnly && end > start {
                let lastGlyph = lm.glyphIndexForCharacter(at: end - 1)
                if lastGlyph != firstGlyph {
                    rect = rect.union(lm.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil))
                }
            }
        }
        rect.origin.x = 0
        rect.size.width = bounds.width
        rect.origin.y += textContainerOrigin.y
        return rect
    }

    private func caretRect(at location: Int) -> NSRect? {
        guard let lm = layoutManager, let tc = textContainer, let ts = textStorage else { return nil }
        let len = ts.length
        var rect: NSRect
        if location >= len {
            let extra = lm.extraLineFragmentRect
            if !extra.isEmpty {
                rect = NSRect(x: extra.minX + tc.lineFragmentPadding, y: extra.minY, width: 1, height: extra.height)
            } else if len > 0 {
                let g = lm.glyphIndexForCharacter(at: len - 1)
                let frag = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
                let bounding = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc)
                rect = NSRect(x: bounding.maxX, y: frag.minY, width: 1, height: frag.height)
            } else {
                rect = NSRect(x: tc.lineFragmentPadding, y: 0, width: 1, height: lineHeight)
            }
        } else {
            let g = lm.glyphIndexForCharacter(at: location)
            let frag = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
            let p = lm.location(forGlyphAt: g)
            rect = NSRect(x: frag.minX + p.x, y: frag.minY, width: 1, height: frag.height)
        }
        return rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    // MARK: - 現在行のハイライト

    private func scheduleCurrentLineUpdate() {
        guard !currentLineUpdateScheduled else { return }
        currentLineUpdateScheduled = true
        // テキストの編集中にレイアウトを問い合わせないよう次のループで処理する
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.currentLineUpdateScheduled = false
            let rect = (!self.isMultiCursor && self.selectedRange().length == 0)
                ? (self.lineRect(self.currentLine) ?? .zero) : .zero
            if rect != self.highlightedLineRect {
                self.setNeedsDisplay(self.highlightedLineRect)
                self.setNeedsDisplay(rect)
                self.highlightedLineRect = rect
            }
        }
    }

    // MARK: - 描画

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if !highlightedLineRect.isEmpty && highlightedLineRect.intersects(rect) {
            Palette.currentLine.setFill()
            highlightedLineRect.intersection(rect).fill(using: .sourceOver)
        }
        drawExtraSelections(in: rect)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawExtraCarets(in: dirtyRect)
        drawConflictChips(in: dirtyRect)
        drawControlSymbols(in: dirtyRect)
    }

    private func drawExtraSelections(in dirty: NSRect) {
        guard isMultiCursor, let lm = layoutManager, let tc = textContainer else { return }
        let active = window?.isKeyWindow == true && window?.firstResponder === self
        (active ? NSColor.selectedTextBackgroundColor : NSColor.unemphasizedSelectedTextBackgroundColor).setFill()
        let visible = visibleCharacterRange()
        let origin = textContainerOrigin
        for (i, c) in carets.enumerated() where i != primaryIndex && !c.isEmpty {
            guard NSIntersectionRange(c.range, visible).length > 0 else { continue }
            let glyphs = lm.glyphRange(forCharacterRange: c.range, actualCharacterRange: nil)
            lm.enumerateEnclosingRects(
                forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: tc
            ) { rect, _ in
                rect.offsetBy(dx: origin.x, dy: origin.y).fill()
            }
        }
    }

    private func drawExtraCarets(in dirty: NSRect) {
        guard isMultiCursor else { return }
        insertionPointColor.setFill()
        let visible = visibleCharacterRange()
        for (i, c) in carets.enumerated() where i != primaryIndex {
            guard c.head >= visible.location, c.head <= NSMaxRange(visible) + 1,
                  let r = caretRect(at: c.head) else { continue }
            NSRect(x: r.minX, y: r.minY, width: 1.5, height: r.height).fill()
        }
    }

    private func conflictMarker(atLine line: Int, in text: NSString) -> (ConflictMarker, String)? {
        ConflictMarker.parse(text, lineStart: lineIndex.start(ofLine: line),
                             lineEnd: lineIndex.contentEnd(ofLine: line, totalLength: text.length))
    }

    /// コンフリクトマーカー行の末尾に「HEAD = ⎇ main（現在のブランチ）」などのチップを描く
    private func drawConflictChips(in dirty: NSRect) {
        guard let provider = conflictChipText, let lm = layoutManager, let ts = textStorage else { return }
        let text = ts.mutableString as NSString
        let fontSize = max(9, (font?.pointSize ?? 13) * 0.8)
        let chipFont = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        for line in visibleLines() {
            guard let (kind, label) = conflictMarker(atLine: line, in: text),
                  let chipText = provider(kind, label) else { continue }
            let end = lineIndex.contentEnd(ofLine: line, totalLength: text.length)
            let g = lm.glyphIndexForCharacter(at: end - 1)
            let used = lm.lineFragmentUsedRect(forGlyphAt: g, effectiveRange: nil)
            let fragment = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
                .offsetBy(dx: 0, dy: textContainerOrigin.y)
            let x = used.maxX + textContainerOrigin.x

            let color: NSColor
            switch kind {
            case .ours: color = Palette.conflictOurs
            case .theirs: color = Palette.conflictTheirs
            case .base: color = .secondaryLabelColor
            }
            let string = chipText as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: chipFont, .foregroundColor: color]
            let size = string.size(withAttributes: attrs)
            let height = min(fragment.height - 2, ceil(size.height) + 4)
            let width = ceil(size.width) + 16
            let chip = NSRect(x: x + 14, y: fragment.midY - height / 2, width: width, height: height)
            guard chip.intersects(dirty) else { continue }
            let path = NSBezierPath(roundedRect: chip, xRadius: height / 2, yRadius: height / 2)
            color.withAlphaComponent(0.14).setFill()
            path.fill()
            color.withAlphaComponent(0.45).setStroke()
            path.lineWidth = 0.5
            path.stroke()
            string.draw(at: NSPoint(x: chip.minX + 8, y: chip.midY - size.height / 2), withAttributes: attrs)
        }
    }
}
