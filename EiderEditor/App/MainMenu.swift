import AppKit
import EiderCore

enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu(appMenu()))
        main.addItem(submenu(fileMenu()))
        main.addItem(submenu(editMenu()))
        main.addItem(submenu(viewMenu()))
        let window = windowMenu()
        main.addItem(submenu(window))
        NSApp.windowsMenu = window
        return main
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    @discardableResult
    private static func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "",
                            _ modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.tag = tag
        menu.addItem(item)
        return item
    }

    private static func appMenu() -> NSMenu {
        let m = NSMenu(title: "EiderEditor")
        add(m, String(localized: "About EiderEditor"), #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        m.addItem(.separator())
        add(m, String(localized: "Hide EiderEditor"), #selector(NSApplication.hide(_:)), "h")
        add(m, String(localized: "Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(m, String(localized: "Show All"), #selector(NSApplication.unhideAllApplications(_:)))
        m.addItem(.separator())
        add(m, String(localized: "Quit EiderEditor"), #selector(NSApplication.terminate(_:)), "q")
        return m
    }

    private static func fileMenu() -> NSMenu {
        let m = NSMenu(title: String(localized: "File"))
        add(m, String(localized: "New Tab"), #selector(AppDelegate.newTab(_:)), "t")
        add(m, String(localized: "New"), #selector(AppDelegate.newTab(_:)), "n")
        add(m, String(localized: "Open…"), #selector(AppDelegate.openDocument(_:)), "o")
        add(m, String(localized: "Reopen Closed File"), #selector(AppDelegate.reopenClosedFile(_:)), "t", [.command, .shift])
        m.addItem(.separator())
        add(m, String(localized: "Close"), #selector(NSWindow.performClose(_:)), "w")
        add(m, String(localized: "Save"), #selector(EditorViewController.saveDocument(_:)), "s")
        add(m, String(localized: "Save As…"), #selector(EditorViewController.saveDocumentAs(_:)), "s", [.command, .shift])
        m.addItem(.separator())
        let lineEnding = NSMenu(title: String(localized: "Line Ending"))
        lineEndingItems().forEach(lineEnding.addItem)
        m.addItem(submenu(lineEnding))
        m.addItem(.separator())
        add(m, String(localized: "Show in Finder"), #selector(EditorViewController.revealInFinder(_:)), "r", [.command, .option])
        return m
    }

    /// 改行コードを選ぶ項目（メニューバーとステータスバーで共通）。今の改行コードには、選ぶ側でチェックを付ける
    static func lineEndingItems(target: AnyObject? = nil) -> [NSMenuItem] {
        LineEnding.choices.map { ending in
            let item = NSMenuItem(title: ending.menuTitle,
                                  action: #selector(EditorViewController.changeLineEnding(_:)), keyEquivalent: "")
            item.representedObject = ending.rawValue
            item.target = target
            return item
        }
    }

    private static func editMenu() -> NSMenu {
        let m = NSMenu(title: String(localized: "Edit"))
        add(m, String(localized: "Undo"), Selector(("undo:")), "z")
        add(m, String(localized: "Redo"), Selector(("redo:")), "z", [.command, .shift])
        m.addItem(.separator())
        add(m, String(localized: "Cut"), #selector(NSText.cut(_:)), "x")
        add(m, String(localized: "Copy"), #selector(NSText.copy(_:)), "c")
        add(m, String(localized: "Paste"), #selector(NSText.paste(_:)), "v")
        add(m, String(localized: "Select All"), #selector(NSText.selectAll(_:)), "a")
        m.addItem(.separator())
        add(m, String(localized: "Add Next Occurrence to Selection"), #selector(EditorTextView.selectNextOccurrence(_:)), "d")
        add(m, String(localized: "Select All Occurrences"), #selector(EditorTextView.selectAllOccurrences(_:)), "d", [.command, .shift])
        m.addItem(.separator())
        add(m, String(localized: "Find"), #selector(EditorViewController.showFindBar(_:)), "f")
        return m
    }

    private static func viewMenu() -> NSMenu {
        let m = NSMenu(title: String(localized: "View"))
        add(m, String(localized: "Zoom In"), #selector(AppDelegate.zoomIn(_:)), "+")
        add(m, String(localized: "Zoom Out"), #selector(AppDelegate.zoomOut(_:)), "-")
        add(m, String(localized: "Actual Size"), #selector(AppDelegate.resetZoom(_:)), "0")
        m.addItem(.separator())
        add(m, String(localized: "Wrap Lines"), #selector(AppDelegate.toggleWrap(_:)))
        m.addItem(.separator())
        let appearance = NSMenu(title: String(localized: "Appearance"))
        add(appearance, String(localized: "Match System"), #selector(AppDelegate.setAppearanceMode(_:)), tag: AppearanceMode.system.rawValue)
        add(appearance, String(localized: "Light"), #selector(AppDelegate.setAppearanceMode(_:)), tag: AppearanceMode.light.rawValue)
        add(appearance, String(localized: "Dark"), #selector(AppDelegate.setAppearanceMode(_:)), tag: AppearanceMode.dark.rawValue)
        m.addItem(submenu(appearance))
        m.addItem(.separator())
        add(m, String(localized: "Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        return m
    }

    private static func windowMenu() -> NSMenu {
        let m = NSMenu(title: String(localized: "Window"))
        add(m, String(localized: "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m")
        add(m, String(localized: "Zoom"), #selector(NSWindow.performZoom(_:)))
        m.addItem(.separator())
        add(m, String(localized: "Previous Tab"), #selector(NSWindow.selectPreviousTab(_:)), "[", [.command, .shift])
        add(m, String(localized: "Next Tab"), #selector(NSWindow.selectNextTab(_:)), "]", [.command, .shift])
        // ⌘1〜⌘9 でタブを切り替える（メニューには表示しない）
        for i in 1...9 {
            let item = add(m, String(localized: "Tab \(i)"), #selector(AppDelegate.selectTabByNumber(_:)), "\(i)", tag: i)
            item.isHidden = true
            item.allowsKeyEquivalentWhenHidden = true
        }
        m.addItem(.separator())
        add(m, String(localized: "Bring All to Front"), #selector(NSApplication.arrangeInFront(_:)))
        return m
    }
}

extension LineEnding {
    /// メニューに出す説明（どこで使われる改行コードか）
    var menuTitle: String {
        switch self {
        case .lf: return String(localized: "LF (macOS / Linux)")
        case .crlf: return String(localized: "CRLF (Windows)")
        case .cr: return String(localized: "CR (Classic Mac OS)")
        }
    }
}
