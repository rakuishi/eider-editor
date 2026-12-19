#if DEBUG
import AppKit

/// 開発用: 環境変数 EIDER_SNAPSHOT=出力先ディレクトリ を指定すると、
/// 前面タブの画面を PNG に書き出す（画面収録の権限なしで見た目を確認するため）。
/// EIDER_DEMO=1 なら ⌘D による複数カーソル編集も実演して撮影する。
enum DebugSnapshot {
    static func runIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["EIDER_SNAPSHOT"] else { return }
        let demo = env["EIDER_DEMO"] == "1"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            guard let controller = NSApp.keyWindow?.windowController as? EditorWindowController
                    ?? NSApp.windows.compactMap({ $0.windowController as? EditorWindowController }).first
            else { print("snapshot: no window"); exit(1) }
            let tv = controller.editor.textView!
            NSApp.appearance = NSAppearance(named: .aqua)
            capture(controller, to: "\(dir)/1-light.png")
            if env["EIDER_SCROLL_END"] == "1" {
                // 大きなファイルの末尾へのジャンプと、末尾での入力にかかる時間を測る
                var t = Date()
                tv.scrollToEndOfDocument(nil)
                tv.setSelectedRange(NSRange(location: tv.textStorage!.length, length: 0))
                tv.displayIfNeeded()
                print(String(format: "snapshot: jump to end %.1f ms", Date().timeIntervalSince(t) * 1000))
                t = Date()
                for ch in "typing test" { tv.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)); tv.displayIfNeeded() }
                print(String(format: "snapshot: 11 keystrokes %.1f ms", Date().timeIntervalSince(t) * 1000))
            }
            if demo {
                // "trail" の 1 つ目にカーソルを置き、⌘D を 3 回 → "route" と入力
                let text = tv.textStorage!.mutableString
                let first = text.range(of: "trail"); guard first.location != NSNotFound else { print("snapshot: trail not found"); exit(2) }
                tv.setSelectedRange(NSRange(location: first.location + 1, length: 0))
                for _ in 0..<4 { tv.selectNextOccurrence(nil) }
                print("snapshot: carets after ⌘D x4 = \(tv.carets.map(\.range))")
                capture(controller, to: "\(dir)/2-multicursor.png")
                // 日本語入力（変換中 → 確定）を再現する
                let none = NSRange(location: NSNotFound, length: 0)
                tv.setMarkedText("や", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
                tv.setMarkedText("やま", selectedRange: NSRange(location: 2, length: 0), replacementRange: none)
                tv.setMarkedText("山", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
                tv.insertText("山", replacementRange: none)
                print("snapshot: carets after IME = \(tv.carets.map(\.range))")
                tv.insertText("道", replacementRange: none)
                print("snapshot: lines =\n" + (tv.textStorage!.string.components(separatedBy: "\n").filter { $0.contains("山道") }.joined(separator: "\n")))
                // 検索バー
                controller.editor.showFindBarForDemo(query: "trail")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                capture(controller, to: "\(dir)/3-after-edit.png")
                NSApp.appearance = NSAppearance(named: .darkAqua)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    capture(controller, to: "\(dir)/4-dark.png")
                    print("snapshot: done")
                    exit(0)
                }
            }
        }
    }

    static func capture(_ controller: EditorWindowController, to path: String) {
        guard let view = controller.window?.contentView else { return }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
