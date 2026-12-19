import Foundation

/// 字下げ 1 段の単位
public enum IndentUnit: Equatable, Sendable {
    case tab
    case spaces(Int)

    public var string: String {
        switch self {
        case .tab: return "\t"
        case .spaces(let n): return String(repeating: " ", count: n)
        }
    }

    /// 1 段の幅（タブは表示上の幅）
    public var width: Int {
        switch self {
        case .tab: return Indentation.tabWidth
        case .spaces(let n): return n
        }
    }
}

/// Tab / Shift+Tab による字下げ。どれだけ字下げするかは、ファイルの中の字下げから判断する。
public enum Indentation {
    /// タブの表示上の幅（スペース何個分か）
    public static let tabWidth = 4
    /// 字下げされた行がないときの単位
    public static let fallback = IndentUnit.spaces(2)

    // MARK: - 単位の判定

    /// ファイルの字下げの単位を判断する。
    /// タブで始まる行が多ければタブ。スペースなら、前の行との字下げの差でいちばん多いもの（2〜8）を 1 段とする。
    /// 大きなファイルでも速いよう、先頭の maxLines 行だけを見る
    public static func detect(in text: NSString, lines: LineIndex, maxLines: Int = 5000) -> IndentUnit {
        var tabLines = 0
        var spaceLines = 0
        var deltas: [Int: Int] = [:]
        var previous = 0
        let length = text.length
        for line in 0..<min(lines.lineCount, maxLines) {
            let start = lines.start(ofLine: line)
            let end = lines.contentEnd(ofLine: line, totalLength: length)
            if start < end && text.character(at: start) == 0x09 {
                tabLines += 1
                continue
            }
            var i = start
            while i < end && text.character(at: i) == 0x20 { i += 1 }
            // 空行と、スペースのあとにタブが続く行は数えない
            if i == end || text.character(at: i) == 0x09 { continue }
            let spaces = i - start
            if spaces > 0 { spaceLines += 1 }
            // 1 の差（ブロックコメントの " * " など）は字下げの単位とみなさない
            let delta = abs(spaces - previous)
            if delta >= 2 && delta <= 8 { deltas[delta, default: 0] += 1 }
            previous = spaces
        }
        if tabLines > 0 && tabLines >= spaceLines { return .tab }
        // 同数なら小さいほうを選ぶ
        guard let best = deltas.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })
        else { return fallback }
        return .spaces(best.key)
    }

    // MARK: - 対象の行

    /// 選択範囲がかかっている行（昇順・重複なし）。
    /// 選択の終わりが行頭ちょうどなら、その行は含めない（行を丸ごと選んだときに次の行まで動かないように）
    public static func targetLines(for selections: [NSRange], lines: LineIndex) -> [Int] {
        var result = Set<Int>()
        for r in selections {
            let first = lines.line(containing: r.location)
            var end = NSMaxRange(r)
            if r.length > 0 && end == lines.start(ofLine: lines.line(containing: end)) { end -= 1 }
            let last = max(first, lines.line(containing: end))
            for line in first...last { result.insert(line) }
        }
        return result.sorted()
    }

    /// Markdown や YAML のリストの行（"- ", "* ", "+ ", "1. " で始まる）か
    public static func isListItem(line: Int, text: NSString, lines: LineIndex) -> Bool {
        let length = text.length
        var i = lines.start(ofLine: line)
        let end = lines.contentEnd(ofLine: line, totalLength: length)
        while i < end, [0x20, 0x09].contains(text.character(at: i)) { i += 1 }
        guard i < end else { return false }
        let c = text.character(at: i)
        if c == 0x2D || c == 0x2A || c == 0x2B {   // - * +
            return i + 1 == end || text.character(at: i + 1) == 0x20
        }
        var j = i
        while j < end, (0x30...0x39).contains(text.character(at: j)) { j += 1 }
        guard j > i, j < end, [0x2E, 0x29].contains(text.character(at: j)) else { return false }   // 1. / 1)
        return j + 1 == end || text.character(at: j + 1) == 0x20
    }

    // MARK: - 編集

    /// 行頭に 1 段足す編集。複数行のときは空行を飛ばす
    public static func indentEdits(lines targets: [Int], unit: IndentUnit, text: NSString, lines: LineIndex) -> [(NSRange, String)] {
        let length = text.length
        return targets.compactMap { line in
            let start = lines.start(ofLine: line)
            if targets.count > 1 && start == lines.contentEnd(ofLine: line, totalLength: length) { return nil }
            return (NSRange(location: start, length: 0), unit.string)
        }
    }

    /// 行頭から 1 段減らす編集。タブなら 1 つ、スペースなら単位の幅まで（足りなければあるだけ）消す
    public static func outdentEdits(lines targets: [Int], unit: IndentUnit, text: NSString, lines: LineIndex) -> [(NSRange, String)] {
        let length = text.length
        return targets.compactMap { line in
            let start = lines.start(ofLine: line)
            let end = lines.contentEnd(ofLine: line, totalLength: length)
            guard start < end else { return nil }
            if text.character(at: start) == 0x09 { return (NSRange(location: start, length: 1), "") }
            var i = start
            while i < end && i - start < unit.width && text.character(at: i) == 0x20 { i += 1 }
            return i > start ? (NSRange(location: start, length: i - start), "") : nil
        }
    }

    /// カーソルの位置で Tab を押したときに入れる文字列。スペースなら次の字下げ位置までそろえる
    public static func insertion(at p: Int, unit: IndentUnit, text: NSString, lines: LineIndex) -> String {
        guard case .spaces(let width) = unit else { return "\t" }
        var column = 0
        for i in lines.start(ofLine: lines.line(containing: p))..<p {
            column = text.character(at: i) == 0x09 ? (column / tabWidth + 1) * tabWidth : column + 1
        }
        return String(repeating: " ", count: width - column % width)
    }

    // MARK: - カーソルの移動

    /// 編集（昇順で重ならない挿入または削除）のあと、カーソルがどこへ移るか。
    /// 選択範囲の始まりは行頭に挿入されても動かさない（行を丸ごと選んだ状態を保つ）
    public static func map(_ caret: Caret, through edits: [(NSRange, String)]) -> Caret {
        let range = caret.range
        let lower = map(range.location, through: edits, inclusive: range.length == 0)
        let upper = map(NSMaxRange(range), through: edits, inclusive: true)
        return caret.anchor <= caret.head ? Caret(anchor: lower, head: upper) : Caret(anchor: upper, head: lower)
    }

    /// inclusive: 位置ちょうどに挿入されたとき、挿入した文字の後ろへ動かすか
    static func map(_ p: Int, through edits: [(NSRange, String)], inclusive: Bool) -> Int {
        var delta = 0
        for (range, string) in edits {
            let inserted = (string as NSString).length
            if p > NSMaxRange(range) || (p == NSMaxRange(range) && (range.length > 0 || inclusive)) {
                delta += inserted - range.length
            } else if p > range.location {
                return range.location + delta   // 消した範囲の中にあった
            } else {
                break
            }
        }
        return p + delta
    }
}
