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
        add(m, "EiderEditor について", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        m.addItem(.separator())
        add(m, "EiderEditor を隠す", #selector(NSApplication.hide(_:)), "h")
        add(m, "ほかを隠す", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(m, "すべてを表示", #selector(NSApplication.unhideAllApplications(_:)))
        m.addItem(.separator())
        add(m, "EiderEditor を終了", #selector(NSApplication.terminate(_:)), "q")
        return m
    }

    private static func fileMenu() -> NSMenu {
        let m = NSMenu(title: "ファイル")
        add(m, "新規タブ", #selector(AppDelegate.newTab(_:)), "t")
        add(m, "新規", #selector(AppDelegate.newTab(_:)), "n")
        add(m, "開く…", #selector(AppDelegate.openDocument(_:)), "o")
        m.addItem(.separator())
        add(m, "閉じる", #selector(NSWindow.performClose(_:)), "w")
        add(m, "保存", #selector(EditorViewController.saveDocument(_:)), "s")
        add(m, "別名で保存…", #selector(EditorViewController.saveDocumentAs(_:)), "s", [.command, .shift])
        m.addItem(.separator())
        let lineEnding = NSMenu(title: "改行コード")
        lineEndingItems().forEach(lineEnding.addItem)
        m.addItem(submenu(lineEnding))
        m.addItem(.separator())
        add(m, "Finder で表示", #selector(EditorViewController.revealInFinder(_:)), "r", [.command, .option])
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
        let m = NSMenu(title: "編集")
        add(m, "取り消す", Selector(("undo:")), "z")
        add(m, "やり直す", Selector(("redo:")), "z", [.command, .shift])
        m.addItem(.separator())
        add(m, "カット", #selector(NSText.cut(_:)), "x")
        add(m, "コピー", #selector(NSText.copy(_:)), "c")
        add(m, "ペースト", #selector(NSText.paste(_:)), "v")
        add(m, "すべてを選択", #selector(NSText.selectAll(_:)), "a")
        m.addItem(.separator())
        add(m, "次の一致を選択に追加", #selector(EditorTextView.selectNextOccurrence(_:)), "d")
        add(m, "すべての一致を選択", #selector(EditorTextView.selectAllOccurrences(_:)), "d", [.command, .shift])
        m.addItem(.separator())
        add(m, "検索", #selector(EditorViewController.showFindBar(_:)), "f")
        return m
    }

    private static func viewMenu() -> NSMenu {
        let m = NSMenu(title: "表示")
        add(m, "拡大", #selector(AppDelegate.zoomIn(_:)), "+")
        add(m, "縮小", #selector(AppDelegate.zoomOut(_:)), "-")
        add(m, "実際のサイズ", #selector(AppDelegate.resetZoom(_:)), "0")
        m.addItem(.separator())
        add(m, "行を折り返す", #selector(AppDelegate.toggleWrap(_:)))
        m.addItem(.separator())
        let appearance = NSMenu(title: "外観")
        add(appearance, "システムに合わせる", #selector(AppDelegate.setAppearanceMode(_:)), tag: AppearanceMode.system.rawValue)
        add(appearance, "ライト", #selector(AppDelegate.setAppearanceMode(_:)), tag: AppearanceMode.light.rawValue)
        add(appearance, "ダーク", #selector(AppDelegate.setAppearanceMode(_:)), tag: AppearanceMode.dark.rawValue)
        m.addItem(submenu(appearance))
        m.addItem(.separator())
        add(m, "フルスクリーンにする", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        return m
    }

    private static func windowMenu() -> NSMenu {
        let m = NSMenu(title: "ウインドウ")
        add(m, "しまう", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(m, "拡大／縮小", #selector(NSWindow.performZoom(_:)))
        m.addItem(.separator())
        add(m, "前のタブ", #selector(NSWindow.selectPreviousTab(_:)), "[", [.command, .shift])
        add(m, "次のタブ", #selector(NSWindow.selectNextTab(_:)), "]", [.command, .shift])
        // ⌘1〜⌘9 でタブを切り替える（メニューには表示しない）
        for i in 1...9 {
            let item = add(m, "タブ \(i)", #selector(AppDelegate.selectTabByNumber(_:)), "\(i)", tag: i)
            item.isHidden = true
            item.allowsKeyEquivalentWhenHidden = true
        }
        m.addItem(.separator())
        add(m, "すべてを手前に移動", #selector(NSApplication.arrangeInFront(_:)))
        return m
    }
}
