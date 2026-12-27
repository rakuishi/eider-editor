import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private(set) var controllers: [EditorWindowController] = []
    private var didFinishLaunching = false
    private var pendingURLs: [URL] = []
    private var isTerminating = false
    private var sessionSaveWork: DispatchWorkItem?
    private var keyMonitor: Any?
    /// 前回のセッションが読めなかったとき、残っているキャッシュを消さないようにする
    private var keepOrphanCaches = false
    /// 閉じたファイル（最後の要素が直前に閉じたもの）。⇧⌘T で開き直す。終了すると忘れる
    private var closedFiles: [(url: URL, selection: NSRange)] = []
    private static let maxClosedFiles = 50

    // MARK: - 起動・終了

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
        Settings.shared.applyAppearance()
        installKeyMonitor()
        restoreSession()
        didFinishLaunching = true
        // コマンドラインで渡されたファイル（ターミナルから直接起動した場合）
        let fm = FileManager.default
        pendingURLs += CommandLine.arguments.dropFirst()
            .filter { !$0.hasPrefix("-") && fm.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
        if !pendingURLs.isEmpty {
            open(pendingURLs)
            pendingURLs = []
        }
        if controllers.isEmpty { newTab(nil) }
        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidBecomeActive(_:)),
            name: NSApplication.didBecomeActiveNotification, object: nil)
        NSApp.activate(ignoringOtherApps: true)
        #if DEBUG
        DebugSnapshot.runIfRequested()
        #endif
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if didFinishLaunching { open(urls) } else { pendingURLs += urls }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // 未保存のタブも確認せずにキャッシュへ保存し、次回起動時に復元する
        isTerminating = true
        saveSession()
        SessionStore.shared.flush()
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { newTab(nil) }
        return true
    }

    @objc private func appDidBecomeActive(_ note: Notification) {
        for c in controllers {
            c.editor.reloadFromDiskIfNeeded()
        }
        // Git の状態は見えているタブだけ更新する（ほかのタブは選んだときに windowDidBecomeKey で更新）
        for c in controllers where c.isFrontTab && c.window !== NSApp.keyWindow {
            c.editor.refreshGit()
        }
    }

    // MARK: - タブ

    private var frontController: EditorWindowController? {
        (NSApp.keyWindow?.windowController as? EditorWindowController)
            ?? (NSApp.mainWindow?.windowController as? EditorWindowController)
            ?? controllers.last
    }

    private func show(_ controller: EditorWindowController, tabbedWith host: NSWindow?, frame: NSRect? = nil) {
        controller.appDelegate = self
        controllers.append(controller)
        guard let window = controller.window else { return }
        if let host, host !== window {
            host.addTabbedWindow(window, ordered: .above)
        } else if let frame {
            window.setFrame(frame, display: false)
        } else {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
    }

    @IBAction func newTab(_ sender: Any?) {
        let editor = EditorViewController(fileURL: nil, text: "")
        show(EditorWindowController(editor: editor), tabbedWith: frontController?.window)
        scheduleSessionSave()
    }

    @IBAction func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if let dir = frontController?.editor.fileURL?.deletingLastPathComponent() { panel.directoryURL = dir }
        guard panel.runModal() == .OK else { return }
        open(panel.urls)
    }

    /// 直前に閉じたファイルを、閉じたときのカーソル位置で開き直す。続けて呼ぶと、さらに前に閉じたものを開く
    @IBAction func reopenClosedFile(_ sender: Any?) {
        guard let closed = closedFiles.popLast() else { return }
        open([closed.url], selection: closed.selection)
    }

    private func forgetClosedFile(_ url: URL) {
        let path = FileIO.identityPath(url)
        closedFiles.removeAll { FileIO.identityPath($0.url) == path }
    }

    /// selection: 開いたときに置くカーソル位置。省略すると先頭
    func open(_ urls: [URL], selection: NSRange? = nil) {
        // ファイルだけを開く（http などの URL を渡されても、ネットワークから読み込まない）
        for url in urls where url.isFileURL {
            // シンボリックリンク経由でも同じファイルなら、既存のタブを前に出す
            let path = FileIO.identityPath(url)
            if let existing = controllers.first(where: { $0.editor.fileURL.map(FileIO.identityPath) == path }) {
                existing.window?.makeKeyAndOrderFront(nil)
                continue
            }
            let loaded: LoadedText
            do {
                loaded = try FileIO.load(url)
            } catch {
                NSAlert(error: error).runModal()
                continue
            }
            let editor = EditorViewController(fileURL: url, text: loaded.text, lineEnding: loaded.lineEnding,
                                              hasBOM: loaded.hasBOM, mixedLineEndings: loaded.hasMixedLineEndings)
            if let selection { editor.initialSelection = selection }
            forgetClosedFile(url)
            let host = frontController
            show(EditorWindowController(editor: editor), tabbedWith: host?.window)
            // 空の「名称未設定」タブは置き換える
            if let host, host.editor.isEmptyUntitled {
                host.window?.close()
            }
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        }
        scheduleSessionSave()
    }

    func controllerWillClose(_ controller: EditorWindowController) {
        guard !isTerminating else { return }
        controllers.removeAll { $0 === controller }
        if let url = controller.editor.fileURL {
            forgetClosedFile(url)
            // 一度も表示していないタブは、まだカーソルを置いていないので initialSelection を使う
            closedFiles.append((url, controller.editor.initialSelection ?? controller.editor.textView.selectedRange()))
            if closedFiles.count > Self.maxClosedFiles { closedFiles.removeFirst() }
        }
        if !controller.editor.isDirty { SessionStore.shared.removeCache(id: controller.editor.id) }
        scheduleSessionSave()
    }

    @IBAction func selectTabByNumber(_ sender: NSMenuItem) {
        guard let window = NSApp.keyWindow else { return }
        let windows = window.tabbedWindows ?? [window]
        let index = sender.tag == 9 ? windows.count - 1 : sender.tag - 1
        guard index >= 0, index < windows.count else { return }
        windows[index].makeKeyAndOrderFront(nil)
    }

    // MARK: - セッション（タブと未保存内容のキャッシュ）

    func scheduleSessionSave() {
        sessionSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveSession() }
        sessionSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    func saveSession() {
        sessionSaveWork?.cancel()
        var windows: [WindowState] = []
        var seen = Set<ObjectIdentifier>()
        var keepIDs = Set<UUID>()
        let ordered = NSApp.orderedWindows.compactMap { $0.windowController as? EditorWindowController }
        let all = ordered + controllers.filter { c in !ordered.contains { $0 === c } }
        for controller in all.reversed() {
            guard let window = controller.window else { continue }
            let group = window.tabbedWindows ?? [window]
            let key = ObjectIdentifier(group.first ?? window)
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            var tabs: [TabState] = []
            var selected = 0
            for w in group {
                guard let c = w.windowController as? EditorWindowController,
                      controllers.contains(where: { $0 === c }) else { continue }
                if c.editor.isEmptyUntitled { continue }
                c.editor.writeCacheIfNeeded()
                if c.editor.isDirty { keepIDs.insert(c.editor.id) }
                if w === window.tabGroup?.selectedWindow { selected = tabs.count }
                tabs.append(c.editor.tabState())
            }
            if !tabs.isEmpty {
                windows.append(WindowState(tabs: tabs, selectedIndex: selected, frame: NSStringFromRect(window.frame)))
            }
        }
        SessionStore.shared.save(SessionState(windows: windows))
        if !keepOrphanCaches { SessionStore.shared.pruneCaches(keeping: keepIDs) }
    }

    private func restoreSession() {
        let state: SessionState
        switch SessionStore.shared.load() {
        case .none:
            return
        case .loaded(let loaded):
            state = loaded
        case .failed(let movedTo):
            keepOrphanCaches = true
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Couldn’t restore the tabs from last time.")
            alert.informativeText = String(localized: "Unsaved changes have been kept here:\n\(SessionStore.shared.cacheURL.path)")
                + (movedTo.map { "\n" + String(localized: "Unreadable file: \($0.lastPathComponent)") } ?? "")
            alert.addButton(withTitle: String(localized: "OK"))
            alert.addButton(withTitle: String(localized: "Show in Finder"))
            if alert.runModal() == .alertSecondButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([SessionStore.shared.cacheURL])
            }
            return
        }
        var lost: [String] = []
        for windowState in state.windows {
            var host: NSWindow?
            var made: [EditorWindowController] = []
            for tab in windowState.tabs {
                guard let controller = makeController(from: tab, lost: &lost) else { continue }
                let frame = windowState.frame.map { NSRectFromString($0) }
                show(controller, tabbedWith: host, frame: frame)
                host = host ?? controller.window
                made.append(controller)
            }
            if !made.isEmpty {
                made[min(windowState.selectedIndex, made.count - 1)].window?.makeKeyAndOrderFront(nil)
            }
        }
        if !lost.isEmpty {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Unsaved changes in some tabs couldn’t be restored.")
            alert.informativeText = lost.joined(separator: "\n")
            alert.runModal()
        }
    }

    private func makeController(from tab: TabState, lost: inout [String]) -> EditorWindowController? {
        let url = tab.path.map { URL(fileURLWithPath: $0) }
        let editor: EditorViewController
        if tab.dirty, let cached = SessionStore.shared.readCache(id: tab.id) {
            editor = EditorViewController(id: tab.id, fileURL: url, text: cached,
                                          lineEnding: tab.lineEnding, hasBOM: tab.hasBOM, dirty: true,
                                          knownModificationDate: tab.modificationDate)
        } else {
            if tab.dirty {
                lost.append(url.map { String(localized: "\($0.lastPathComponent) (opened with the saved contents)") }
                            ?? String(localized: "Untitled tab"))
            }
            guard let url, let loaded = try? FileIO.load(url) else { return nil }
            editor = EditorViewController(id: tab.id, fileURL: url, text: loaded.text, lineEnding: loaded.lineEnding,
                                          hasBOM: loaded.hasBOM, mixedLineEndings: loaded.hasMixedLineEndings)
        }
        editor.initialSelection = NSRange(location: tab.selectionLocation, length: tab.selectionLength)
        return EditorWindowController(editor: editor)
    }

    // MARK: - 表示設定

    /// ⌘+ / ⌘- / ⌘0 はキー配列（JIS / US）によって文字が変わるので直接判定する
    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, NSApp.keyWindow?.windowController is EditorWindowController else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.shift, .capsLock, .numericPad, .function])
            // ⌃Tab / ⌃⇧Tab でタブを移動（⌘Tab は macOS がアプリ切り替えに使うため受け取れない）
            if flags == .control, event.keyCode == 48, let window = NSApp.keyWindow {
                if event.modifierFlags.contains(.shift) {
                    window.selectPreviousTab(nil)
                } else {
                    window.selectNextTab(nil)
                }
                return nil
            }
            guard flags == .command else { return event }
            let chars = Set([event.characters, event.charactersIgnoringModifiers].compactMap { $0 })
            if !chars.isDisjoint(with: ["+", "=", ";"]) { self.zoomIn(nil); return nil }
            if !chars.isDisjoint(with: ["-", "_"]) { self.zoomOut(nil); return nil }
            if chars.contains("0") { self.resetZoom(nil); return nil }
            return event
        }
    }

    private func applySettingsToAll() {
        controllers.forEach { $0.editor.applySettings() }
    }

    @IBAction func zoomIn(_ sender: Any?) {
        Settings.shared.fontSize += 1
        applySettingsToAll()
    }

    @IBAction func zoomOut(_ sender: Any?) {
        Settings.shared.fontSize -= 1
        applySettingsToAll()
    }

    @IBAction func resetZoom(_ sender: Any?) {
        Settings.shared.fontSize = Settings.defaultFontSize
        applySettingsToAll()
    }

    @IBAction func toggleWrap(_ sender: Any?) {
        Settings.shared.wrapLines.toggle()
        applySettingsToAll()
    }

    @IBAction func setAppearanceMode(_ sender: NSMenuItem) {
        Settings.shared.appearance = AppearanceMode(rawValue: sender.tag) ?? .system
        Settings.shared.applyAppearance()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(reopenClosedFile(_:)):
            return !closedFiles.isEmpty
        case #selector(toggleWrap(_:)):
            item.state = Settings.shared.wrapLines ? .on : .off
        case #selector(setAppearanceMode(_:)):
            item.state = Settings.shared.appearance.rawValue == item.tag ? .on : .off
        default:
            break
        }
        return true
    }
}
