import Foundation

/// Markdown の色分けの種類
public enum MarkdownStyle: Sendable, Equatable {
    case heading        // 見出しの本文
    case strong         // **太字**
    case emphasis       // *斜体*
    case code           // `コード` とコードブロックの中身
    case linkText       // [リンクの文字]
    case url            // (https://...) や <https://...>
    case quote          // > 引用
    case listMarker     // - * + 1. と [ ] [x]
    case syntax         // # ** ` [ ] ( ) ``` --- などの記号（薄く表示する）
}

public struct MarkdownSpan: Sendable, Equatable {
    public var range: NSRange
    public var style: MarkdownStyle

    public init(_ location: Int, _ length: Int, _ style: MarkdownStyle) {
        range = NSRange(location: location, length: length)
        self.style = style
    }
}

/// 行単位の簡易な Markdown 解析。色分けのためだけなので完全な仕様には従わず、軽さを優先する。
/// 行をまたぐ状態はコードブロック（``` / ~~~）だけを扱う。
public enum Markdown {
    /// コードブロックの範囲（行番号）。close が nil なら文書の最後まで続く
    public struct CodeBlock: Sendable, Equatable {
        public var open: Int
        public var close: Int?
    }

    /// 文書全体からコードブロックを探す（各行の先頭の数文字だけを見るので、大きなファイルでも速い）
    public static func codeBlocks(in text: NSString, lines: LineIndex) -> [CodeBlock] {
        var blocks: [CodeBlock] = []
        var openChar: unichar?
        let len = text.length
        for line in 0..<lines.lineCount {
            let start = lines.start(ofLine: line)
            let end = lines.contentEnd(ofLine: line, totalLength: len)
            guard let c = fenceChar(text, start, end) else { continue }
            if let open = openChar {
                if c == open {
                    blocks[blocks.count - 1].close = line
                    openChar = nil
                }
            } else {
                blocks.append(CodeBlock(open: line, close: nil))
                openChar = c
            }
        }
        return blocks
    }

    /// 行がコードブロックの中（区切りの行を含む）か。blocks は codeBlocks の結果
    public static func block(containing line: Int, in blocks: [CodeBlock]) -> CodeBlock? {
        var lo = 0, hi = blocks.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let b = blocks[mid]
            if line < b.open {
                hi = mid - 1
            } else if let close = b.close, line > close {
                lo = mid + 1
            } else {
                return b
            }
        }
        return nil
    }

    /// 行頭（3 文字までの空白のあと）が ``` か ~~~ なら、その文字
    static func fenceChar(_ text: NSString, _ start: Int, _ end: Int) -> unichar? {
        var i = start
        while i < end, i - start < 3, text.character(at: i) == 0x20 { i += 1 }
        guard end - i >= 3 else { return nil }
        let c = text.character(at: i)
        guard c == 0x60 || c == 0x7E else { return nil }   // ` ~
        return text.character(at: i + 1) == c && text.character(at: i + 2) == c ? c : nil
    }

    /// 1 行（start..<end、改行を含まない）の色分け。後ろの要素ほど優先して重ねる
    public static func spans(in text: NSString, lineStart start: Int, lineEnd end: Int,
                             codeBlockLine: Bool = false, fenceLine: Bool = false) -> [MarkdownSpan] {
        let length = end - start
        guard length > 0 else { return [] }
        if fenceLine { return [MarkdownSpan(start, length, .syntax)] }
        if codeBlockLine { return [MarkdownSpan(start, length, .code)] }

        func ch(_ i: Int) -> unichar { text.character(at: i) }
        var i = start
        var indent = 0
        while i < end, ch(i) == 0x20 || ch(i) == 0x09 { i += 1; indent += 1 }
        guard i < end else { return [] }

        // 見出し: # 〜 ######
        if indent <= 3, ch(i) == 0x23 {   // #
            var j = i
            while j < end, ch(j) == 0x23 { j += 1 }
            if j - i <= 6, j == end || ch(j) == 0x20 {
                var spans = [MarkdownSpan(i, j - i, .syntax)]
                if j < end { spans.append(MarkdownSpan(j, end - j, .heading)) }
                return spans + inline(text, from: j, to: end, codeOnly: true)
            }
        }

        // 区切り線: --- *** ___（空白を挟んでもよい）
        if indent <= 3, let first = Optional(ch(i)), first == 0x2D || first == 0x2A || first == 0x5F {
            var count = 0
            var onlyRule = true
            for k in i..<end {
                let c = ch(k)
                if c == first { count += 1 } else if c != 0x20 && c != 0x09 { onlyRule = false; break }
            }
            if onlyRule && count >= 3 { return [MarkdownSpan(start, length, .syntax)] }
        }

        var spans: [MarkdownSpan] = []
        var bodyStart = i

        // 引用: >
        if ch(i) == 0x3E {   // >
            spans.append(MarkdownSpan(start, length, .quote))
            spans.append(MarkdownSpan(i, 1, .syntax))
            bodyStart = i + 1
            while bodyStart < end, ch(bodyStart) == 0x20 { bodyStart += 1 }
        }

        // 箇条書き: - * + または 1. 1)
        var k = bodyStart
        if k < end {
            let c = ch(k)
            var markerEnd: Int?
            if (c == 0x2D || c == 0x2A || c == 0x2B), k + 1 == end || ch(k + 1) == 0x20 {
                markerEnd = k + 1
            } else if c >= 0x30 && c <= 0x39 {
                var d = k
                while d < end, d - k < 9, ch(d) >= 0x30 && ch(d) <= 0x39 { d += 1 }
                if d < end, ch(d) == 0x2E || ch(d) == 0x29, d + 1 == end || ch(d + 1) == 0x20 { markerEnd = d + 1 }
            }
            if let m = markerEnd {
                spans.append(MarkdownSpan(k, m - k, .listMarker))
                k = m
                while k < end, ch(k) == 0x20 { k += 1 }
                // タスクリスト: [ ] [x]
                if k + 2 < end, ch(k) == 0x5B, ch(k + 2) == 0x5D,
                   [0x20, 0x78, 0x58].contains(ch(k + 1)) {
                    spans.append(MarkdownSpan(k, 3, .listMarker))
                    k += 3
                }
                bodyStart = k
            }
        }

        return spans + inline(text, from: bodyStart, to: end, codeOnly: false)
    }

    /// 行の中の `コード`、**太字**、*斜体*、[リンク](url)、<url>
    static func inline(_ text: NSString, from: Int, to end: Int, codeOnly: Bool) -> [MarkdownSpan] {
        func ch(_ i: Int) -> unichar { text.character(at: i) }
        func isWordChar(_ c: unichar) -> Bool {
            (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c > 0x7F
        }
        func run(_ i: Int, _ c: unichar) -> Int {
            var j = i
            while j < end, ch(j) == c { j += 1 }
            return j - i
        }
        /// i 以降で c が n 個並ぶ箇所（ちょうど n 個）を探す
        func findRun(_ c: unichar, _ n: Int, from i: Int) -> Int? {
            var j = i
            while j < end {
                if ch(j) == c {
                    let r = run(j, c)
                    if r == n { return j }
                    j += r
                } else {
                    j += 1
                }
            }
            return nil
        }
        func find(_ c: unichar, from i: Int) -> Int? {
            var j = i
            while j < end { if ch(j) == c { return j }; j += 1 }
            return nil
        }

        var spans: [MarkdownSpan] = []
        var i = from
        while i < end {
            let c = ch(i)
            switch c {
            case 0x60:   // ` コード（同じ数の ` で閉じる）
                let n = run(i, c)
                if let close = findRun(c, n, from: i + n) {
                    spans.append(MarkdownSpan(i, close + n - i, .code))
                    spans.append(MarkdownSpan(i, n, .syntax))
                    spans.append(MarkdownSpan(close, n, .syntax))
                    i = close + n
                } else {
                    i += n
                }
                continue
            case 0x5C:   // \ エスケープ
                i += 2
                continue
            default:
                break
            }
            if codeOnly { i += 1; continue }

            switch c {
            case 0x2A, 0x5F:   // * _
                let n = min(run(i, c), 3)
                let fullRun = run(i, c)
                // _ は単語の途中（snake_case など）では強調にしない
                let leftOK = c == 0x2A || i == from || !isWordChar(ch(i - 1))
                let next = i + fullRun
                if leftOK, n <= 2, next < end, ch(next) != 0x20,
                   let close = findRun(c, n, from: next), close > next,
                   ch(close - 1) != 0x20,
                   c == 0x2A || close + n >= end || !isWordChar(ch(close + n)) {
                    spans.append(MarkdownSpan(i, close + n - i, n == 2 ? .strong : .emphasis))
                    spans.append(MarkdownSpan(i, n, .syntax))
                    spans.append(MarkdownSpan(close, n, .syntax))
                    // 中のコードやリンクも色分けする
                    spans += inline(text, from: i + n, to: close, codeOnly: false)
                    i = close + n
                } else {
                    i += fullRun
                }
            case 0x5B:   // [文字](url) / ![画像](url)
                let bang = i > from && ch(i - 1) == 0x21
                if let closeBracket = find(0x5D, from: i + 1), closeBracket + 1 < end, ch(closeBracket + 1) == 0x28,
                   let closeParen = find(0x29, from: closeBracket + 2) {
                    let open = bang ? i - 1 : i
                    spans.append(MarkdownSpan(open, i + 1 - open, .syntax))
                    if closeBracket > i + 1 { spans.append(MarkdownSpan(i + 1, closeBracket - i - 1, .linkText)) }
                    spans.append(MarkdownSpan(closeBracket, 2, .syntax))
                    if closeParen > closeBracket + 2 {
                        spans.append(MarkdownSpan(closeBracket + 2, closeParen - closeBracket - 2, .url))
                    }
                    spans.append(MarkdownSpan(closeParen, 1, .syntax))
                    i = closeParen + 1
                } else {
                    i += 1
                }
            case 0x3C:   // <https://...>
                if let close = find(0x3E, from: i + 1),
                   text.substring(with: NSRange(location: i + 1, length: close - i - 1)).contains("://") {
                    spans.append(MarkdownSpan(i, close + 1 - i, .url))
                    i = close + 1
                } else {
                    i += 1
                }
            default:
                i += 1
            }
        }
        return spans
    }

    /// Markdown として色分けするファイルか
    public static func isMarkdownFile(extension ext: String) -> Bool {
        ["md", "markdown", "mdown", "mkd", "mkdn", "mdx"].contains(ext.lowercased())
    }
}
