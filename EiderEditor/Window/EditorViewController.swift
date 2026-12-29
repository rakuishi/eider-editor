import AppKit
import EiderCore

/// 1 つのタブ（1 ファイル）の画面と状態
final class EditorViewController: NSViewController, NSTextViewDelegate, NSLayoutManagerDelegate, NSMenuItemValidation {
    let id: UUID
    private(set) var fileURL: URL?
    private(set) var lineEnding: LineEnding
    private(set) var hasBOM: Bool
    private(set) var isDirty: Bool
    /// 読み込んだ（または保存した）ときのファイルの更新日時。外部での変更の検出に使う
    private(set) var fileModificationDate: Date?
    /// 外部での変更を知らせ済みの更新日時（同じ変更で何度も聞かないため）
    private var notifiedModificationDate: Date?
    /// 読み込んだファイルの改行コードが混ざっていた
    private var hasMixedLineEndings: Bool
    /// キャッシュに書き出し中の編集番号
    private var pendingCacheGeneration: Int?

    /// 編集のたびに増える番号。キャッシュ済みの番号と比べて書き出しの要否を判断する
    private(set) var editGeneration = 0
    var cachedGeneration = -1

    /// 表示したときに置くカーソル位置（新しく開いたファイルは先頭）
    var initialSelection: NSRange? = NSRange(location: 0, length: 0)
    var onStateChanged: (() -> Void)?
    var onEdited: (() -> Void)?

    private(set) var textView: EditorTextView!
    private var scrollView: NSScrollView!
    private var gutter: GutterView!
    private var findBar: FindBarView!
    private var findBarHeight: NSLayoutConstraint!
    private var statusBar: StatusBarView!
    private var finder: FindController!
    private var highlighter: SyntaxHighlighter!
    private var gutterWidthConstraint: NSLayoutConstraint!
    private var pendingText: String?

    private(set) var git: GitStatus?
    private var gitGeneration = 0

    /// knownModificationDate: 前回のセッションで覚えていた更新日時。省略すると今のファイルの日時を使う
    init(id: UUID = UUID(), fileURL: URL?, text: String, lineEnding: LineEnding = .lf, hasBOM: Bool = false,
         mixedLineEndings: Bool = false, dirty: Bool = false, knownModificationDate: Date? = nil) {
        self.id = id
        self.fileURL = fileURL
        self.lineEnding = lineEnding
        self.hasBOM = hasBOM
        self.hasMixedLineEndings = mixedLineEndings
        self.isDirty = dirty
        self.pendingText = text
        self.fileModificationDate = knownModificationDate ?? fileURL.flatMap { FileIO.modificationDate($0) }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    var displayName: String { fileURL?.lastPathComponent ?? String(localized: "Untitled") }
    var isEmptyUntitled: Bool { fileURL == nil && !isDirty && (textView?.textStorage?.length ?? 0) == 0 }
    var text: String { textView.textStorage?.string ?? "" }
    var windowSubtitle: String {
        guard let git else { return "" }
        return "⎇ \(git.branchDisplay)"
    }

    // MARK: - 画面の構築

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 740))

        // TextKit 1 を明示的に組み立てる（非連続レイアウトで大きなファイルを軽く扱うため）
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        layoutManager.delegate = self
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 4
        layoutManager.addTextContainer(container)

        let tv = EditorTextView(frame: NSRect(x: 0, y: 0, width: 960, height: 700), textContainer: container)
        tv.delegate = self
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = false
        tv.usesFontPanel = false
        tv.usesRuler = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.isAutomaticTextCompletionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.drawsBackground = true
        tv.backgroundColor = .textBackgroundColor
        tv.textContainerInset = NSSize(width: 4, height: 6)
        tv.isVerticallyResizable = true
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.autoresizingMask = [.width]
        tv.conflictChipText = { [weak self] kind, label in self?.conflictChipText(kind, label) }
        tv.onCaretsChanged = { [weak self] in
            self?.updateStatus()
            self?.gutter.needsDisplay = true
        }
        tv.onCancel = { [weak self] in
            guard let self, !self.findBar.isHidden else { return false }
            self.closeFindBar()
            return true
        }

        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true
        sv.borderType = .noBorder
        sv.drawsBackground = true
        sv.backgroundColor = .textBackgroundColor
        sv.documentView = tv
        sv.contentView.postsBoundsChangedNotifications = true

        let gutter = GutterView()
        gutter.textView = tv

        let findBar = FindBarView()
        findBar.isHidden = true
        let finder = FindController(textView: tv)
        findBar.onChange = { [weak finder] query in finder?.setQuery(query) }
        findBar.onNext = { [weak finder] in finder?.find(forward: true) }
        findBar.onPrevious = { [weak finder] in finder?.find(forward: false) }
        findBar.onClose = { [weak self] in self?.closeFindBar() }

        let status = StatusBarView()
        status.onLineEndingClick = { [weak self] view in self?.showLineEndingMenu(from: view) }

        for v in [findBar, gutter, sv, status] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        gutterWidthConstraint = gutter.widthAnchor.constraint(equalToConstant: 40)
        findBarHeight = findBar.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            findBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            findBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            findBar.topAnchor.constraint(equalTo: root.topAnchor),
            findBarHeight,
            gutter.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            gutter.topAnchor.constraint(equalTo: findBar.bottomAnchor),
            gutter.bottomAnchor.constraint(equalTo: status.topAnchor),
            gutterWidthConstraint,
            sv.leadingAnchor.constraint(equalTo: gutter.trailingAnchor),
            sv.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            sv.topAnchor.constraint(equalTo: findBar.bottomAnchor),
            sv.bottomAnchor.constraint(equalTo: status.topAnchor),
            status.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            status.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            status.heightAnchor.constraint(equalToConstant: StatusBarView.height),
        ])

        textView = tv
        scrollView = sv
        self.gutter = gutter
        self.findBar = findBar
        self.finder = finder
        highlighter = SyntaxHighlighter(textView: tv)
        statusBar = status
        view = root

        tv.startObservingStorage()
        applySettings()

        if let text = pendingText {
            storage.setAttributedString(NSAttributedString(string: text, attributes: tv.baseAttributes))
            pendingText = nil
        }
        if isDirty { cachedGeneration = editGeneration }
        updateLanguage()

        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollViewDidScroll(_:)),
            name: NSView.boundsDidChangeNotification, object: sv.contentView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollViewDidScroll(_:)),
            name: NSView.frameDidChangeNotification, object: tv)

        updateLineEndingLabel()
        updateGutterWidth()
        updateStatus()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if let sel = initialSelection, let length = textView.textStorage?.length {
            let loc = min(sel.location, length)
            let range = NSRange(location: loc, length: min(sel.length, length - loc))
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(range)
            initialSelection = nil
        }
        view.window?.makeFirstResponder(textView)
        refreshGit()
    }

    // MARK: - 設定の反映（フォント・折り返し）

    func applySettings() {
        let settings = Settings.shared
        let font = settings.font
        let natural = ceil(font.ascender - font.descender + font.leading)
        let lineHeight = round(natural * 1.3)
        let baseline = round((lineHeight - (font.ascender - font.descender)) / 2 + font.ascender)
        let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width

        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        paragraph.defaultTabInterval = spaceWidth * 4
        paragraph.tabStops = []

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font, .paragraphStyle: paragraph, .foregroundColor: Palette.text,
        ]
        textView.lineHeight = lineHeight
        textView.baselineOffset = baseline
        textView.columnWidth = spaceWidth
        textView.baseAttributes = attrs
        textView.font = font
        textView.defaultParagraphStyle = paragraph
        textView.typingAttributes = attrs
        if let storage = textView.textStorage, storage.length > 0 {
            storage.beginEditing()
            storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length))
            storage.endEditing()
        }
        applyWrap(settings.wrapLines)
        updateGutterWidth()
        gutter.needsDisplay = true
        textView.needsDisplay = true
    }

    private func applyWrap(_ wrap: Bool) {
        guard let container = textView.textContainer else { return }
        if wrap {
            scrollView.hasHorizontalScroller = false
            textView.isHorizontallyResizable = false
            container.widthTracksTextView = true
            container.containerSize = NSSize(width: scrollView.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
            textView.setFrameSize(NSSize(width: scrollView.contentSize.width, height: textView.frame.height))
        } else {
            scrollView.hasHorizontalScroller = true
            container.widthTracksTextView = false
            container.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = true
        }
    }

    /// 行の高さを固定し、日本語が混ざっても行間がそろうようにする
    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
                       baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer,
                       forGlyphRange glyphRange: NSRange) -> Bool {
        lineFragmentRect.pointee.size.height = textView.lineHeight
        lineFragmentUsedRect.pointee.size.height = textView.lineHeight
        baselineOffset.pointee = textView.baselineOffset
        return true
    }

    private func updateGutterWidth() {
        let width = gutter.requiredWidth(lineCount: textView.lineIndex.lineCount)
        if gutterWidthConstraint.constant != width { gutterWidthConstraint.constant = width }
    }

    // MARK: - 編集・選択の通知

    func textDidChange(_ notification: Notification) {
        markEdited()
        updateGutterWidth()
        gutter.needsDisplay = true
        updateStatus()
        finder.textDidChange()
        highlighter.invalidate()
        onEdited?()
    }

    /// 未保存の変更があることにする（編集番号を進めて、未保存の内容の書き出しの対象にする）
    private func markEdited() {
        editGeneration += 1
        if !isDirty {
            isDirty = true
            onStateChanged?()
        }
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        updateStatus()
        gutter.needsDisplay = true
    }

    @objc private func scrollViewDidScroll(_ note: Notification) {
        gutter.needsDisplay = true
        finder.visibleAreaDidChange()
        highlighter.visibleAreaDidChange()
    }

    /// 拡張子から、Markdown かコードの色分けを選ぶ。知らない拡張子には色を付けない。
    /// まだ保存していない新規タブは、メモとして書くことが多いので Markdown にする（保存した拡張子で決め直す）
    private func updateLanguage() {
        guard let url = fileURL, !Markdown.isMarkdownFile(extension: url.pathExtension) else {
            highlighter.language = .markdown
            return
        }
        highlighter.language = Syntax.of(path: url.path).map { .code($0) } ?? .plain
    }

    private func updateLineEndingLabel() {
        if hasMixedLineEndings {
            statusBar.setLineEnding(String(localized: "\(lineEnding.label) (Mixed)"),
                                    tooltip: String(localized: "Line endings are mixed. Saving converts them all to \(lineEnding.label)."))
        } else {
            statusBar.setLineEnding(lineEnding.label, tooltip: nil)
        }
    }

    private func updateStatus() {
        guard let tv = textView, let statusBar else { return }
        let caret = tv.primaryCaret
        let line = tv.lineIndex.line(containing: caret.head)
        let column = caret.head - tv.lineIndex.start(ofLine: line) + 1
        var text = String(localized: "Line \(line + 1), Column \(column)")
        if tv.isMultiCursor {
            text += "  ·  " + String(localized: "\(tv.carets.count) cursors")
        } else if caret.range.length > 0 {
            text += "  ·  " + String(localized: "\(caret.range.length) characters selected")
        }
        statusBar.setPosition(text)
    }

    // MARK: - Git

    func refreshGit() {
        guard let url = fileURL else { applyGit(nil); return }
        gitGeneration += 1
        let generation = gitGeneration
        GitService.queue.async { [weak self] in
            let status = GitService.status(for: url)
            DispatchQueue.main.async {
                guard let self, generation == self.gitGeneration else { return }
                self.applyGit(status)
            }
        }
    }

    private func applyGit(_ status: GitStatus?) {
        let changed = status != git
        git = status
        guard changed else { return }
        textView.needsDisplay = true
        if let status {
            var tip = [status.headDescription]
            if let up = status.upstream { tip.append(String(localized: "Upstream: \(up)")) }
            tip.append(String(localized: "Repository: \(status.repoRoot)"))
            statusBar.setBranch("⎇ \(status.branchDisplay)", tooltip: tip.joined(separator: "\n"))
        } else {
            statusBar.setBranch(nil, tooltip: nil)
        }
        onStateChanged?()
    }

    /// ブランチ名なら前に ⎇ をつける。コミットの番号や「Stashed changes」のような説明文（空白を含む）にはつけない
    private static func refLabel(_ name: String) -> String {
        GitService.isCommitID(name) || name.contains(" ") ? name : "⎇ \(name)"
    }

    /// コンフリクトマーカーの行に、どちら側の内容かとブランチ名を表示する。
    /// rebase 中は HEAD が自分のブランチではなく「取り込み先」になるので、「現在の内容」とは書かない。
    private func conflictChipText(_ kind: ConflictMarker, _ label: String) -> String? {
        guard let git else { return nil }
        switch kind {
        case .base:
            return String(localized: "Before changes")
        case .ours:
            guard label.hasPrefix("HEAD") else { return nil }
            if case .rebase(let onto, _) = git.operation {
                return onto == "?" ? String(localized: "Destination") : String(localized: "Destination (\(Self.refLabel(onto)))")
            }
            guard let name = git.branch.map({ "⎇ \($0)" }) ?? git.headShort else { return String(localized: "Current") }
            return String(localized: "Current (\(name))")
        case .theirs:
            switch git.operation {
            case .rebase(_, let branch):
                return branch.map { String(localized: "Incoming (\("⎇ " + $0))") } ?? String(localized: "Incoming")
            case .cherryPick:
                return String(localized: "Incoming")
            case .revert:
                return String(localized: "After revert")
            case .merge:
                return label.isEmpty ? String(localized: "Incoming") : String(localized: "Incoming (\(Self.refLabel(label)))")
            case nil:
                return label.isEmpty ? nil : String(localized: "Incoming (\(Self.refLabel(label)))")
            }
        }
    }

    /// タブにマウスを乗せたときの説明（ファイルの場所と、HEAD がどのブランチを指しているか）
    var tabToolTip: String? {
        var lines: [String] = []
        if let path = fileURL?.path { lines.append(path) }
        if let git {
            lines.append(git.headDescription)
            switch git.operation {
            case .merge: lines.append(String(localized: "Merging"))
            case .rebase(let onto, let branch): lines.append(String(localized: "Rebasing \(branch ?? "?") onto \(onto)"))
            case .cherryPick: lines.append(String(localized: "Cherry-picking"))
            case .revert: lines.append(String(localized: "Reverting"))
            case nil: break
            }
            if let up = git.upstream { lines.append(String(localized: "Upstream: \(up)")) }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    // MARK: - 検索

    @IBAction func showFindBar(_ sender: Any?) {
        if findBar.isHidden {
            findBar.isHidden = false
            findBarHeight.constant = FindBarView.height
        }
        // 1 行以内の選択があれば、それを検索語にする
        let sel = textView.selectedRange()
        if sel.length > 0, sel.length <= 200 {
            let selected = textView.storageString.substring(with: sel)
            if !selected.contains("\n") { findBar.field.stringValue = selected }
        }
        view.window?.makeFirstResponder(findBar.field)
        findBar.field.selectText(nil)
        finder.activate()
        finder.setQuery(findBar.query)
        finder.refreshNow()
    }

    #if DEBUG
    func showFindBarForDemo(query: String) {
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        showFindBar(nil)
        findBar.field.stringValue = query
        finder.setQuery(query)
        finder.find(forward: true)
    }
    #endif

    func closeFindBar() {
        guard !findBar.isHidden else { return }
        findBar.isHidden = true
        findBarHeight.constant = 0
        finder.deactivate()
        view.window?.makeFirstResponder(textView)
    }

    // MARK: - 保存

    @IBAction func saveDocument(_ sender: Any?) { save() }
    @IBAction func saveDocumentAs(_ sender: Any?) { saveAs() }

    /// ファイルの場所を Finder で開き、そのファイルを選択した状態にする
    @IBAction func revealInFinder(_ sender: Any?) {
        guard let url = fileURL else { NSSound.beep(); return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(revealInFinder(_:)) { return fileURL != nil }
        if item.action == #selector(changeLineEnding(_:)) {
            // 混ざっているときは、保存したときにそろう先に「-」を付ける
            let current = (item.representedObject as? String) == lineEnding.rawValue
            item.state = current ? (hasMixedLineEndings ? .mixed : .on) : .off
        }
        return true
    }

    // MARK: - 改行コード

    /// 保存するときの改行コードを変える。本文は内部で LF のままなので、画面は変わらない。
    /// 未保存の状態になり、保存したときに新しい改行コードで書き出す。⌘Z で元に戻せる
    @IBAction func changeLineEnding(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let ending = LineEnding(rawValue: raw) else { return }
        // 同じものを選んでも、混ざっているなら「そろえる」変更として扱う
        guard ending != lineEnding || hasMixedLineEndings else { return }
        setLineEnding(ending, mixed: false)
        textView.undoManager?.setActionName(String(localized: "Change Line Ending"))
    }

    private func setLineEnding(_ ending: LineEnding, mixed: Bool) {
        let previous = (lineEnding, hasMixedLineEndings)
        textView.undoManager?.registerUndo(withTarget: self) { target in
            target.setLineEnding(previous.0, mixed: previous.1)
        }
        lineEnding = ending
        hasMixedLineEndings = mixed
        updateLineEndingLabel()
        markEdited()
        onEdited?()
    }

    /// ステータスバーの改行コードをクリックしたとき
    private func showLineEndingMenu(from view: NSView) {
        let menu = NSMenu()
        MainMenu.lineEndingItems(target: self).forEach(menu.addItem)
        for item in menu.items { _ = validateMenuItem(item) }
        let current = menu.items.first { $0.state != .off }
        menu.popUp(positioning: current, at: NSPoint(x: 0, y: view.bounds.height), in: view)
    }

    /// 本文の右クリックメニューの先頭に「Finder で表示」を足す
    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        guard fileURL != nil else { return menu }
        let item = NSMenuItem(title: String(localized: "Show in Finder"), action: #selector(revealInFinder(_:)), keyEquivalent: "")
        item.target = self
        menu.insertItem(.separator(), at: 0)
        menu.insertItem(item, at: 0)
        return menu
    }

    @discardableResult
    func save() -> Bool {
        guard let url = fileURL else { return saveAs() }
        return write(to: url)
    }

    @discardableResult
    func saveAs() -> Bool {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileURL?.lastPathComponent ?? String(localized: "Untitled.txt")
        panel.canCreateDirectories = true
        if let dir = fileURL?.deletingLastPathComponent() { panel.directoryURL = dir }
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return write(to: url)
    }

    private func write(to url: URL) -> Bool {
        // 開いた後に他のアプリでファイルが変更されていたら、上書きしてよいか確かめる
        if let current = fileURL, FileIO.identityPath(current) == FileIO.identityPath(url),
           let diskDate = FileIO.modificationDate(url), diskDate != fileModificationDate {
            switch askAboutExternalChange(saving: true) {
            case .alertFirstButtonReturn: break                  // 上書き保存
            case .alertThirdButtonReturn: reloadFromDisk(); return false
            default: return false
            }
        }
        do {
            try FileIO.save(text: text, to: url, lineEnding: lineEnding, hasBOM: hasBOM)
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
        fileURL = url
        fileModificationDate = FileIO.modificationDate(url)
        notifiedModificationDate = nil
        updateLanguage()
        hasMixedLineEndings = false
        updateLineEndingLabel()
        isDirty = false
        cachedGeneration = editGeneration
        SessionStore.shared.removeCache(id: id)
        onStateChanged?()
        onEdited?()
        refreshGit()
        return true
    }

    /// 閉じるときに「保存しない」を選んだ場合
    func discardChanges() {
        isDirty = false
        SessionStore.shared.removeCache(id: id)
    }

    /// ファイルが外部で更新されていたら読み直す。
    /// 未保存の変更があるときは勝手に読み直さず、どちらを残すか聞く（同じ変更につき 1 回だけ）。
    func reloadFromDiskIfNeeded() {
        guard let url = fileURL, let date = FileIO.modificationDate(url), date != fileModificationDate,
              date != notifiedModificationDate, view.window != nil else { return }
        notifiedModificationDate = date   // 読み直しに失敗しても、同じ変更で何度もエラーを出さない
        guard isDirty else { reloadFromDisk(); return }
        if askAboutExternalChange(saving: false) == .alertFirstButtonReturn { reloadFromDisk() }
    }

    private func askAboutExternalChange(saving: Bool) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "“\(displayName)” was changed by another app.")
        if saving {
            alert.informativeText = String(localized: "If you overwrite it, the changes made in the other app will be lost.")
            alert.addButton(withTitle: String(localized: "Overwrite"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.addButton(withTitle: String(localized: "Reload File"))
        } else {
            alert.informativeText = String(localized: "If you reload it, the unsaved changes in this tab will be lost.")
            alert.addButton(withTitle: String(localized: "Reload"))
            alert.addButton(withTitle: String(localized: "Keep My Changes"))
        }
        return alert.runModal()
    }

    /// ディスクの内容で置き換える
    private func reloadFromDisk() {
        guard let url = fileURL, let storage = textView.textStorage else { return }
        let loaded: LoadedText
        do { loaded = try FileIO.load(url) } catch { NSAlert(error: error).runModal(); return }
        fileModificationDate = FileIO.modificationDate(url)
        notifiedModificationDate = nil
        // 本文が同じでも改行コードや BOM だけ変わっていることがあるので先に反映する
        lineEnding = loaded.lineEnding
        hasBOM = loaded.hasBOM
        hasMixedLineEndings = loaded.hasMixedLineEndings
        updateLineEndingLabel()
        if loaded.text != storage.string {
            let selection = textView.selectedRange()
            storage.setAttributedString(NSAttributedString(string: loaded.text, attributes: textView.baseAttributes))
            textView.undoManager?.removeAllActions()
            let loc = min(selection.location, storage.length)
            textView.setSelectedRange(NSRange(location: loc, length: 0))
            updateGutterWidth()
            gutter.needsDisplay = true
            highlighter.invalidate()
        }
        if isDirty {
            isDirty = false
            SessionStore.shared.removeCache(id: id)
            onStateChanged?()
            onEdited?()
        }
    }

    // MARK: - セッション

    func tabState() -> TabState {
        let sel = textView?.selectedRange() ?? initialSelection ?? NSRange(location: 0, length: 0)
        return TabState(id: id, path: fileURL?.path, dirty: isDirty,
                        selectionLocation: sel.location, selectionLength: sel.length,
                        lineEnding: lineEnding, hasBOM: hasBOM, modificationDate: fileModificationDate)
    }

    /// 未保存の内容をキャッシュに書き出す（変更があったときだけ）。
    /// 書き込みは裏のスレッドで行い、入力を止めない。失敗したら次の機会にやり直す。
    func writeCacheIfNeeded() {
        guard isDirty, let storage = textView?.textStorage else { return }
        let generation = editGeneration
        guard cachedGeneration != generation, pendingCacheGeneration != generation else { return }
        pendingCacheGeneration = generation
        // 本文の複製（メモリのコピーだけなので大きなファイルでも速い）を裏で UTF-8 にして書く。
        // 変更されない NSString を String として渡す（中身はコピーせず包むだけ）
        let snapshot = NSString(string: storage.mutableString) as String
        SessionStore.shared.writeCache(id: id, text: snapshot) { [weak self] ok in
            guard let self else { return }
            if self.pendingCacheGeneration == generation { self.pendingCacheGeneration = nil }
            if ok && self.isDirty && generation > self.cachedGeneration { self.cachedGeneration = generation }
        }
    }
}
