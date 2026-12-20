import AppKit

/// 1 タブ = 1 ウインドウ。macOS 標準のウインドウタブでまとめて表示する。
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    let editor: EditorViewController
    weak var appDelegate: AppDelegate?

    init(editor: EditorViewController) {
        self.editor = editor
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "EiderEditorTab"
        window.isRestorable = false
        window.minSize = NSSize(width: 360, height: 240)
        window.contentViewController = editor
        super.init(window: window)
        window.delegate = self
        editor.onStateChanged = { [weak self] in self?.updateTitle() }
        editor.onEdited = { [weak self] in self?.appDelegate?.scheduleSessionSave() }
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError() }

    func updateTitle() {
        guard let window else { return }
        window.title = editor.displayName
        window.subtitle = editor.windowSubtitle
        window.representedURL = editor.fileURL
        window.isDocumentEdited = editor.isDirty
        window.tab.toolTip = editor.tabToolTip
    }

    /// タブのまとまりの中で、いま表示されているタブか
    var isFrontTab: Bool {
        guard let window, window.isVisible else { return false }
        return window.tabGroup?.selectedWindow.map { $0 === window } ?? true
    }

    @IBAction override func newWindowForTab(_ sender: Any?) {
        appDelegate?.newTab(sender)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        editor.refreshGit()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard editor.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = String(localized: "Do you want to save the changes made to “\(editor.displayName)”?")
        alert.informativeText = String(localized: "Your changes will be lost if you don’t save them.")
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Don’t Save"))
        alert.beginSheetModal(for: sender) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                if self.editor.save() { sender.close() }
            case .alertThirdButtonReturn:
                self.editor.discardChanges()
                sender.close()
            default:
                break
            }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        appDelegate?.controllerWillClose(self)
    }
}
