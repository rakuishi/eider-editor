import XCTest
@testable import EiderCore

final class LineIndexTests: XCTestCase {
    func testBuild() {
        let idx = LineIndex(string: "a\nbb\n\nc" as NSString)
        XCTAssertEqual(idx.starts, [0, 2, 5, 6])
        XCTAssertEqual(idx.line(containing: 0), 0)
        XCTAssertEqual(idx.line(containing: 2), 1)
        XCTAssertEqual(idx.line(containing: 5), 2)
        XCTAssertEqual(idx.line(containing: 7), 3)
        XCTAssertEqual(idx.contentEnd(ofLine: 1, totalLength: 7), 4)
        XCTAssertEqual(idx.contentEnd(ofLine: 3, totalLength: 7), 7)
    }

    func testExpand() {
        // 各行 10 文字（改行を含む）が 10 行。最後の行は 9 文字で終わる
        let idx = LineIndex(string: Array(repeating: "123456789", count: 10).joined(separator: "\n") as NSString)
        func expand(_ range: ClosedRange<Int>, _ count: Int, _ max: Int) -> ClosedRange<Int> {
            idx.expand(range, byLines: count, maxLength: max, totalLength: 99)
        }
        XCTAssertEqual(expand(4...5, 2, 1000), 2...7)   // 行数で止まる
        XCTAssertEqual(expand(4...5, 20, 1000), 0...9)  // 文書の端で止まる
        XCTAssertEqual(expand(4...5, 20, 20), 2...7)    // 文字数で止まる
        XCTAssertEqual(expand(4...5, 20, 19), 3...6)    // 途中までの行は含めない
        XCTAssertEqual(expand(4...5, 20, 5), 4...5)     // 渡した範囲は必ず含む
        XCTAssertEqual(expand(9...9, 1, 5), 9...9)
        XCTAssertEqual(LineIndex().expand(0...0, byLines: 20, maxLength: 5, totalLength: 0), 0...0)
    }

    /// ランダムな編集を繰り返しても、全体を作り直した結果と一致すること
    func testIncrementalUpdateMatchesRebuild() {
        var rng = SystemRandomNumberGenerator()
        let s = NSMutableString(string: "hello\nworld\n\nfoo bar\nあいう\n")
        var idx = LineIndex(string: s)
        let pieces = ["", "x", "\n", "ab\ncd", "\n\n", "日本\n語"]
        for _ in 0..<2000 {
            let loc = Int.random(in: 0...s.length, using: &rng)
            let len = Int.random(in: 0...min(6, s.length - loc), using: &rng)
            let rep = pieces.randomElement(using: &rng)!
            s.replaceCharacters(in: NSRange(location: loc, length: len), with: rep)
            let newLen = (rep as NSString).length
            idx.update(editedRange: NSRange(location: loc, length: newLen), changeInLength: newLen - len, in: s)
            XCTAssertEqual(idx.starts, LineIndex(string: s).starts)
        }
    }
}

final class CaretTests: XCTestCase {
    func testNextOccurrenceWraps() {
        let text = "foo bar foo baz foo" as NSString
        let first = NSRange(location: 8, length: 3)
        let next = CaretOps.nextOccurrence(of: "foo", in: text, from: NSMaxRange(first), excluding: [first])
        XCTAssertEqual(next, NSRange(location: 16, length: 3))
        let wrapped = CaretOps.nextOccurrence(of: "foo", in: text, from: 19, excluding: [first, NSRange(location: 16, length: 3)])
        XCTAssertEqual(wrapped, NSRange(location: 0, length: 3))
        let none = CaretOps.nextOccurrence(of: "foo", in: text, from: 3, excluding: [NSRange(location: 0, length: 3), first, NSRange(location: 16, length: 3)])
        XCTAssertNil(none)
    }

    func testWholeWord() {
        let text = "trail trails trail_x Trail trail" as NSString
        XCTAssertEqual(CaretOps.allOccurrences(of: "trail", in: text, wholeWord: true),
                       [NSRange(location: 0, length: 5), NSRange(location: 27, length: 5)])
        XCTAssertEqual(CaretOps.nextOccurrence(of: "trail", in: text, from: 5, excluding: [NSRange(location: 0, length: 5)], wholeWord: true),
                       NSRange(location: 27, length: 5))
        XCTAssertEqual(CaretOps.allOccurrences(of: "trail", in: text).count, 4)
    }

    func testAllOccurrences() {
        XCTAssertEqual(CaretOps.allOccurrences(of: "aa", in: "aaaaa" as NSString).count, 2)
    }

    func testWordRange() {
        let text = "let fooBar = 日本語のテキスト" as NSString
        XCTAssertEqual(CaretOps.wordRange(at: 5, in: text), NSRange(location: 4, length: 6))
        XCTAssertEqual(CaretOps.wordRange(at: 10, in: text), NSRange(location: 4, length: 6)) // 単語の直後
        XCTAssertEqual(CaretOps.wordRange(at: 13, in: text), NSRange(location: 13, length: 3)) // 日本語（漢字）
        XCTAssertEqual(CaretOps.wordRange(at: 17, in: text), NSRange(location: 17, length: 4)) // テキスト
        XCTAssertEqual(CaretOps.wordRange(at: 11, in: text).length, 0)
    }

    func testNormalizeMergesAndTracksPrimary() {
        let carets = [Caret(location: 10), Caret(location: 2), Caret(anchor: 4, head: 8), Caret(location: 6), Caret(location: 10)]
        let (n, p) = CaretOps.normalize(carets, primary: 3)
        XCTAssertEqual(n, [Caret(location: 2), Caret(anchor: 4, head: 8), Caret(location: 10)])
        XCTAssertEqual(p, 1)
    }

    func testCaretsAfterReplacing() {
        let edits = [(NSRange(location: 0, length: 3), "x"), (NSRange(location: 8, length: 3), "yy")]
        XCTAssertEqual(CaretOps.caretsAfterReplacing(edits), [Caret(location: 1), Caret(location: 8)])
    }
}

final class NewlinesTests: XCTestCase {
    private func detect(_ s: String) -> (LineEnding, Bool) {
        let r = Newlines.detect(Data(s.utf8))
        return (r.ending, r.isMixed)
    }

    func testDetectByMajority() {
        XCTAssertTrue(detect("a\nb\nc") == (.lf, false))
        XCTAssertTrue(detect("a\r\nb\r\n") == (.crlf, false))
        XCTAssertTrue(detect("a\rb\r") == (.cr, false))
        XCTAssertTrue(detect("no newline") == (.lf, false))
        // LF のファイルに \r が 1 つ紛れていても LF のまま
        XCTAssertTrue(detect("50%\r100%\nnext\nline\n") == (.lf, true))
        // CRLF のファイルに LF が 1 行だけ混ざっていても CRLF
        XCTAssertTrue(detect("a\r\nb\r\nc\nd\r\n") == (.crlf, true))
        // 同数なら LF を優先
        XCTAssertTrue(detect("a\r\nb\n") == (.lf, true))
    }

    func testNormalizeRoundTrip() {
        XCTAssertEqual(Newlines.normalize("a\r\nb\rc\n"), "a\nb\nc\n")
        XCTAssertEqual(Newlines.denormalize("a\nb\n", to: .crlf), "a\r\nb\r\n")
        XCTAssertEqual(Newlines.denormalize("a\nb", to: .lf), "a\nb")
    }
}

final class TextMotionTests: XCTestCase {
    private func motion(_ s: String) -> TextMotion {
        let text = s as NSString
        return TextMotion(text: text, lines: LineIndex(string: text)) { p, forward in forward ? p + 1 : p - 1 }
    }

    func testUpDownKeepsColumnAndClamps() {
        let m = motion("abcdef\nxy\nlonger line")
        XCTAssertEqual(m.target(from: 5, .down), 9)          // 2 行目は短いので行末
        XCTAssertEqual(m.target(from: 8, .down), 11)         // 列 1 → 3 行目の列 1
        XCTAssertEqual(m.target(from: 8, .up), 1)
        XCTAssertEqual(m.target(from: 2, .up), 0)            // 1 行目から上は文書の先頭
        XCTAssertEqual(m.target(from: 12, .down), 21)        // 最終行から下は文書の末尾
    }

    func testComposedCharacters() {
        let m = motion("a👍🏽b")                                // 絵文字（肌の色つき）は 4 UTF-16 単位
        XCTAssertEqual(m.target(from: 1, .right), 5)
        XCTAssertEqual(m.target(from: 5, .left), 1)
        XCTAssertEqual(m.deletionRange(at: 5, .backward), NSRange(location: 1, length: 4))
    }

    func testLineStartEndAndDeleteToLineStart() {
        let m = motion("  foo\nbar")
        XCTAssertEqual(m.target(from: 4, .lineStart), 0)
        XCTAssertEqual(m.target(from: 1, .lineEnd), 5)
        XCTAssertEqual(m.deletionRange(at: 4, .toLineStart), NSRange(location: 0, length: 4))
        XCTAssertEqual(m.deletionRange(at: 6, .toLineStart), NSRange(location: 5, length: 1)) // 行頭なら前の改行を消す
        XCTAssertEqual(m.indentation(atLineOf: 4), "  ")
    }
}

final class ConflictMarkerTests: XCTestCase {
    private func parse(_ line: String) -> (ConflictMarker, String)? {
        let text = line as NSString
        return ConflictMarker.parse(text, lineStart: 0, lineEnd: text.length)
    }

    func testParse() {
        XCTAssertTrue(parse("<<<<<<< HEAD")! == (.ours, "HEAD"))
        XCTAssertTrue(parse(">>>>>>> feature/x")! == (.theirs, "feature/x"))
        XCTAssertTrue(parse("||||||| merged common ancestors")! == (.base, "merged common ancestors"))
        XCTAssertTrue(parse("<<<<<<<")! == (.ours, ""))
        XCTAssertNil(parse("<<<<<<<<"))          // 8 個はマーカーではない
        XCTAssertNil(parse("<<<<<< HEAD"))       // 6 個
        XCTAssertNil(parse("<<<<<<>"))
        XCTAssertNil(parse("======="))
    }
}

final class MarkdownTests: XCTestCase {
    /// 行を解析し、(色分けされた文字列, 種類) の一覧にする（syntax は除く）
    private func styled(_ line: String) -> [(String, MarkdownStyle)] {
        let text = line as NSString
        return Markdown.spans(in: text, lineStart: 0, lineEnd: text.length)
            .filter { $0.style != .syntax }
            .map { (text.substring(with: $0.range), $0.style) }
    }

    private func assertStyled(_ line: String, _ expected: [(String, MarkdownStyle)], file: StaticString = #filePath, line l: UInt = #line) {
        let got = styled(line)
        XCTAssertEqual(got.map(\.0), expected.map(\.0), file: file, line: l)
        XCTAssertEqual(got.map(\.1), expected.map(\.1), file: file, line: l)
    }

    func testHeading() {
        assertStyled("## 見出し `code`", [(" 見出し `code`", .heading), ("`code`", .code)])
        assertStyled("#hashtag", [])                     // # の後に空白がなければ見出しではない
        assertStyled("####### seven", [])
    }

    func testInline() {
        assertStyled("a **bold** and *it* `x`", [("**bold**", .strong), ("*it*", .emphasis), ("`x`", .code)])
        assertStyled("snake_case_name", [])              // 単語中の _ は強調にしない
        assertStyled("2 * 3 * 4", [])
        assertStyled("``a ` b``", [("``a ` b``", .code)])
        assertStyled("`**not bold**`", [("`**not bold**`", .code)])
        assertStyled("see [docs](https://x.y) <https://a.b>", [("docs", .linkText), ("https://x.y", .url), ("<https://a.b>", .url)])
        assertStyled("\\*not em\\*", [])
    }

    func testBlocks() {
        assertStyled("- item **b**", [("-", .listMarker), ("**b**", .strong)])
        assertStyled("12. item", [("12.", .listMarker)])
        assertStyled("- [x] done", [("-", .listMarker), ("[x]", .listMarker)])
        assertStyled("> quote", [("> quote", .quote)])
        XCTAssertEqual(Markdown.spans(in: "---" as NSString, lineStart: 0, lineEnd: 3).map(\.style), [.syntax])
        XCTAssertEqual(Markdown.spans(in: "* * *" as NSString, lineStart: 0, lineEnd: 5).map(\.style), [.syntax])
    }

    func testCodeBlocks() {
        let text = "a\n```swift\nlet x = 1\n~~~\n```\nb\n~~~\nopen" as NSString
        let blocks = Markdown.codeBlocks(in: text, lines: LineIndex(string: text))
        XCTAssertEqual(blocks, [Markdown.CodeBlock(open: 1, close: 4), Markdown.CodeBlock(open: 6, close: nil)])
        XCTAssertNil(Markdown.block(containing: 0, in: blocks))
        XCTAssertEqual(Markdown.block(containing: 3, in: blocks)?.open, 1)   // ``` の中の ~~~ は閉じない
        XCTAssertNil(Markdown.block(containing: 5, in: blocks))
        XCTAssertEqual(Markdown.block(containing: 7, in: blocks)?.open, 6)
    }
}

final class ControlCharactersTests: XCTestCase {
    func testNames() {
        XCTAssertEqual(ControlCharacters.name(for: 0x00), "NUL")
        XCTAssertEqual(ControlCharacters.name(for: 0x1B), "ESC")
        XCTAssertEqual(ControlCharacters.name(for: 0x0D), "CR")
        XCTAssertEqual(ControlCharacters.name(for: 0x1F), "US")
        XCTAssertEqual(ControlCharacters.name(for: 0x7F), "DEL")
        XCTAssertEqual(ControlCharacters.name(for: 0x85), "NEL")
        XCTAssertEqual(ControlCharacters.name(for: 0x9B), "9B")
        XCTAssertEqual(ControlCharacters.name(for: 0x2028), "LS")
        XCTAssertEqual(ControlCharacters.name(for: 0x202E), "RLO")
        XCTAssertEqual(ControlCharacters.name(for: 0xFEFF), "BOM")
    }

    /// タブ・改行・普通の文字・絵文字の結合に使う文字は対象外
    func testNotTargets() {
        for c: unichar in [0x09, 0x0A, 0x20, 0x41, 0x7E, 0xA0, 0x3042, 0x200C, 0x200D, 0xFE0F, 0xD83D] {
            XCTAssertFalse(ControlCharacters.isTarget(c), String(format: "U+%04X", c))
            XCTAssertNil(ControlCharacters.name(for: c))
        }
    }

    /// isTarget と name(for:) の判定がそろっていること
    func testTargetMatchesName() {
        for c in 0...0xFFFF {
            let u = unichar(c)
            XCTAssertEqual(ControlCharacters.isTarget(u), ControlCharacters.name(for: u) != nil, String(format: "U+%04X", c))
        }
    }
}

final class IndentationTests: XCTestCase {
    private func detect(_ s: String) -> IndentUnit {
        let text = s as NSString
        return Indentation.detect(in: text, lines: LineIndex(string: text))
    }

    func testDetect() {
        XCTAssertEqual(detect("function a() {\n  if (x) {\n    y()\n  }\n}\n"), .spaces(2))
        XCTAssertEqual(detect("func a() {\n    if x {\n        y()\n    }\n}\n"), .spaces(4))
        XCTAssertEqual(detect("func a() {\n\tif x {\n\t\ty()\n\t}\n}\n"), .tab)
        XCTAssertEqual(detect("- a\n  - b\n    - c\n"), .spaces(2))
        // 字下げがなければ 2 スペース。ブロックコメントの 1 スペースは単位にしない
        XCTAssertEqual(detect("aaa\nbbb\n"), .spaces(2))
        XCTAssertEqual(detect("/**\n * doc\n */\nfoo\n"), .spaces(2))
    }

    /// 例: "- aaa" と "function aaa() {" を Tab で 1 段下げる（2 スペースのファイル）
    func testIndentAndOutdentLines() {
        let text = "- aaa\nfunction aaa() {\n\n  x\n" as NSString
        let lines = LineIndex(string: text)
        let targets = Indentation.targetLines(for: [NSRange(location: 0, length: text.length)], lines: lines)
        XCTAssertEqual(targets, [0, 1, 2, 3])   // 最後の改行のあとの空の行は含めない
        let edits = Indentation.indentEdits(lines: targets, unit: .spaces(2), text: text, lines: lines)
        XCTAssertEqual(apply(edits, to: text), "  - aaa\n  function aaa() {\n\n    x\n")

        let back = Indentation.outdentEdits(lines: targets, unit: .spaces(2), text: text, lines: lines)
        XCTAssertEqual(apply(back, to: text), "- aaa\nfunction aaa() {\n\nx\n")
    }

    func testOutdentPartialAndTab() {
        let text = " a\n\tb\n      c\n" as NSString
        let lines = LineIndex(string: text)
        let edits = Indentation.outdentEdits(lines: [0, 1, 2], unit: .spaces(4), text: text, lines: lines)
        XCTAssertEqual(apply(edits, to: text), "a\nb\n  c\n")
    }

    func testListItem() {
        let text = "- a\n  * b\n1. c\n10) d\n---\nplain\n-\n" as NSString
        let lines = LineIndex(string: text)
        XCTAssertEqual((0..<7).map { Indentation.isListItem(line: $0, text: text, lines: lines) },
                       [true, true, true, true, false, false, true])
    }

    func testInsertionAlignsToStop() {
        let text = "abc" as NSString
        let lines = LineIndex(string: text)
        XCTAssertEqual(Indentation.insertion(at: 3, unit: .spaces(4), text: text, lines: lines), " ")
        XCTAssertEqual(Indentation.insertion(at: 0, unit: .spaces(2), text: text, lines: lines), "  ")
        XCTAssertEqual(Indentation.insertion(at: 1, unit: .tab, text: text, lines: lines), "\t")
    }

    func testCaretMapping() {
        let edits: [(NSRange, String)] = [(NSRange(location: 0, length: 0), "  "), (NSRange(location: 6, length: 2), "")]
        // 空のカーソルは行頭でも挿入の後ろへ、選択の始まりは行頭にとどまる
        XCTAssertEqual(Indentation.map(Caret(location: 0), through: edits), Caret(location: 2))
        XCTAssertEqual(Indentation.map(Caret(anchor: 0, head: 5), through: edits), Caret(anchor: 0, head: 7))
        XCTAssertEqual(Indentation.map(Caret(location: 7), through: edits), Caret(location: 8))   // 消した範囲の中
        XCTAssertEqual(Indentation.map(Caret(location: 10), through: edits), Caret(location: 10))
    }

    private func apply(_ edits: [(NSRange, String)], to text: NSString) -> String {
        let s = NSMutableString(string: text)
        for (range, string) in edits.reversed() { s.replaceCharacters(in: range, with: string) }
        return s as String
    }
}
