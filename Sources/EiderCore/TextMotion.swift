import Foundation

/// 複数カーソルでの移動・削除の行き先を計算する（画面に依存しない部分）。
/// 単語の境目は AppKit（NSAttributedString.nextWord）に任せるため、関数として受け取る。
public struct TextMotion {
    public enum Motion: Sendable { case left, right, up, down, wordLeft, wordRight, lineStart, lineEnd, docStart, docEnd }
    public enum Deletion: Sendable { case backward, forward, wordBackward, wordForward, toLineStart }

    public let text: NSString
    public let lines: LineIndex
    /// (位置, 前方向か) → 次の単語の境目
    public let nextWord: (Int, Bool) -> Int

    public init(text: NSString, lines: LineIndex, nextWord: @escaping (Int, Bool) -> Int) {
        self.text = text
        self.lines = lines
        self.nextWord = nextWord
    }

    /// p から motion で移動した先
    public func target(from p: Int, _ motion: Motion) -> Int {
        let len = text.length
        switch motion {
        case .left:
            return p > 0 ? text.rangeOfComposedCharacterSequence(at: p - 1).location : 0
        case .right:
            return p < len ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: p)) : len
        case .up, .down:
            let line = lines.line(containing: p)
            let col = p - lines.start(ofLine: line)
            let t = motion == .up ? line - 1 : line + 1
            if t < 0 { return 0 }
            if t >= lines.lineCount { return len }
            let pos = min(lines.start(ofLine: t) + col, lines.contentEnd(ofLine: t, totalLength: len))
            return pos < len ? text.rangeOfComposedCharacterSequence(at: pos).location : pos
        case .wordLeft:
            return p > 0 ? nextWord(p, false) : 0
        case .wordRight:
            return p < len ? nextWord(p, true) : len
        case .lineStart:
            return lines.start(ofLine: lines.line(containing: p))
        case .lineEnd:
            return lines.contentEnd(ofLine: lines.line(containing: p), totalLength: len)
        case .docStart:
            return 0
        case .docEnd:
            return len
        }
    }

    /// 選択のないカーソル p で deletion を行うときに消す範囲
    public func deletionRange(at p: Int, _ deletion: Deletion) -> NSRange {
        let len = text.length
        let none = NSRange(location: p, length: 0)
        switch deletion {
        case .backward:
            guard p > 0 else { return none }
            let r = text.rangeOfComposedCharacterSequence(at: p - 1)
            return NSRange(location: r.location, length: p - r.location)
        case .forward:
            guard p < len else { return none }
            let r = text.rangeOfComposedCharacterSequence(at: p)
            return NSRange(location: p, length: NSMaxRange(r) - p)
        case .wordBackward:
            guard p > 0 else { return none }
            let w = nextWord(p, false)
            return NSRange(location: w, length: p - w)
        case .wordForward:
            guard p < len else { return none }
            let w = nextWord(p, true)
            return NSRange(location: p, length: max(0, w - p))
        case .toLineStart:
            let ls = lines.start(ofLine: lines.line(containing: p))
            if ls == p && p > 0 { return NSRange(location: p - 1, length: 1) }
            return NSRange(location: ls, length: p - ls)
        }
    }

    /// p のある行の先頭から p までの空白（スペースとタブ）。改行時の自動インデントに使う。
    public func indentation(atLineOf p: Int) -> String {
        let start = lines.start(ofLine: lines.line(containing: p))
        var end = start
        while end < p {
            let c = text.character(at: end)
            guard c == 0x20 || c == 0x09 else { break }
            end += 1
        }
        return text.substring(with: NSRange(location: start, length: end - start))
    }
}

/// Git のコンフリクトマーカー（<<<<<<< / ||||||| / >>>>>>>）
public enum ConflictMarker: Sendable, Equatable {
    case ours, base, theirs

    /// 行の内容（start..<end、改行を含まない）がマーカーなら、その種類とマーカーの後ろの名前を返す
    public static func parse(_ text: NSString, lineStart start: Int, lineEnd end: Int) -> (ConflictMarker, String)? {
        guard end - start >= 7 else { return nil }
        let first = text.character(at: start)
        let kind: ConflictMarker
        switch first {
        case 0x3C: kind = .ours     // <
        case 0x7C: kind = .base     // |
        case 0x3E: kind = .theirs   // >
        default: return nil
        }
        for i in 1..<7 where text.character(at: start + i) != first { return nil }
        if end - start > 7 && text.character(at: start + 7) != 0x20 { return nil }
        let labelStart = min(start + 8, end)
        let label = text.substring(with: NSRange(location: labelStart, length: min(end - labelStart, 200)))
        return (kind, label.trimmingCharacters(in: .whitespaces))
    }
}
