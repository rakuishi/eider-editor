import Foundation

/// 複数カーソルの 1 つ。anchor は選択の起点、head はカーソル位置。
public struct Caret: Equatable, Sendable {
    public var anchor: Int
    public var head: Int

    public init(anchor: Int, head: Int) {
        self.anchor = anchor
        self.head = head
    }

    public init(location: Int) { self.init(anchor: location, head: location) }
    public init(range: NSRange) { self.init(anchor: range.location, head: NSMaxRange(range)) }

    public var range: NSRange { NSRange(location: min(anchor, head), length: abs(head - anchor)) }
    public var isEmpty: Bool { anchor == head }
}

public enum CaretOps {
    /// 並べ替え、重なったカーソルを統合する。primary は統合後の位置を返す。
    public static func normalize(_ carets: [Caret], primary: Int) -> (carets: [Caret], primary: Int) {
        guard !carets.isEmpty else { return ([], 0) }
        let indexed = carets.enumerated().sorted { l, r in
            let a = l.element.range, b = r.element.range
            return a.location != b.location ? a.location < b.location : a.length < b.length
        }
        var result: [Caret] = []
        var newPrimary = 0
        for (i, c) in indexed {
            if let last = result.last {
                let lr = last.range
                let cr = c.range
                let overlaps = cr.location < NSMaxRange(lr)
                    || cr.location == lr.location
                    || (cr.length == 0 && cr.location == NSMaxRange(lr))
                if overlaps {
                    let u = NSUnionRange(lr, cr)
                    result[result.count - 1] = u.length == 0 ? Caret(location: u.location) : Caret(range: u)
                    if i == primary { newPrimary = result.count - 1 }
                    continue
                }
            }
            result.append(c)
            if i == primary { newPrimary = result.count - 1 }
        }
        return (result, newPrimary)
    }

    /// 昇順で重ならない範囲を置換した後のカーソル位置（置換文字列の末尾）
    public static func caretsAfterReplacing(_ edits: [(NSRange, String)]) -> [Caret] {
        var shift = 0
        var result: [Caret] = []
        result.reserveCapacity(edits.count)
        for (range, text) in edits {
            let len = (text as NSString).length
            result.append(Caret(location: range.location + shift + len))
            shift += len - range.length
        }
        return result
    }

    /// 昇順の範囲のうち重なるものを結合する
    public static func mergeOverlapping(_ ranges: [NSRange]) -> [NSRange] {
        var result: [NSRange] = []
        for r in ranges.sorted(by: { $0.location < $1.location }) {
            if let last = result.last, r.location < NSMaxRange(last) || (r.location == last.location) {
                result[result.count - 1] = NSUnionRange(last, r)
            } else {
                result.append(r)
            }
        }
        return result
    }

    /// location 以降で needle の次の出現位置（末尾まで行ったら先頭から）。既存の範囲はスキップ。
    /// range の前後が同じ種類の文字に続いていない（単語として独立している）か
    public static func isWholeWord(_ range: NSRange, in text: NSString) -> Bool {
        guard range.length > 0 else { return false }
        let first = charClass(text.character(at: range.location))
        let last = charClass(text.character(at: NSMaxRange(range) - 1))
        if range.location > 0, first != 0, charClass(text.character(at: range.location - 1)) == first { return false }
        if NSMaxRange(range) < text.length, last != 0, charClass(text.character(at: NSMaxRange(range))) == last { return false }
        return true
    }

    public static func nextOccurrence(of needle: String, in text: NSString, from location: Int, excluding: [NSRange], wholeWord: Bool = false) -> NSRange? {
        let len = text.length
        let needleLength = (needle as NSString).length
        guard needleLength > 0, needleLength <= len else { return nil }
        let excluded = Set(excluding.map(\.location))
        func scan(_ range: NSRange) -> NSRange? {
            var r = range
            while r.length >= needleLength {
                let f = text.range(of: needle, options: .literal, range: r)
                if f.location == NSNotFound { return nil }
                if !excluded.contains(f.location) && (!wholeWord || isWholeWord(f, in: text)) { return f }
                let next = wholeWord ? f.location + 1 : NSMaxRange(f)
                r = NSRange(location: next, length: NSMaxRange(range) - next)
            }
            return nil
        }
        let loc = min(max(location, 0), len)
        return scan(NSRange(location: loc, length: len - loc))
            ?? scan(NSRange(location: 0, length: min(len, loc + needleLength)))
    }

    public static func allOccurrences(of needle: String, in text: NSString, wholeWord: Bool = false) -> [NSRange] {
        let needleLength = (needle as NSString).length
        guard needleLength > 0 else { return [] }
        var result: [NSRange] = []
        var r = NSRange(location: 0, length: text.length)
        while r.length >= needleLength {
            let f = text.range(of: needle, options: .literal, range: r)
            if f.location == NSNotFound { break }
            if !wholeWord || isWholeWord(f, in: text) { result.append(f) }
            let next = NSMaxRange(f)
            r = NSRange(location: next, length: text.length - next)
        }
        return result
    }

    /// カーソル位置の単語の範囲。日本語はひらがな・カタカナ・漢字の切れ目で区切る。
    public static func wordRange(at location: Int, in text: NSString) -> NSRange {
        let len = text.length
        func cls(_ i: Int) -> Int { charClass(text.character(at: i)) }
        var pivot = -1
        if location < len, cls(location) != 0 {
            pivot = location
        } else if location > 0, location - 1 < len, cls(location - 1) != 0 {
            pivot = location - 1
        }
        guard pivot >= 0 else { return NSRange(location: location, length: 0) }
        let c = cls(pivot)
        var s = pivot
        while s > 0 && cls(s - 1) == c { s -= 1 }
        var e = pivot + 1
        while e < len && cls(e) == c { e += 1 }
        return NSRange(location: s, length: e - s)
    }

    /// 0: 単語以外, 1: 英数字と _, 2: ひらがな, 3: カタカナ, 4: 漢字, 5: その他の文字
    static func charClass(_ c: unichar) -> Int {
        switch c {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x5F: return 1
        case 0x3041...0x309F: return 2
        case 0x30A0...0x30FF, 0xFF66...0xFF9F: return 3
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x3005: return 4
        case 0xD800...0xDFFF: return 5
        default:
            guard c > 0x7F, let scalar = Unicode.Scalar(c) else { return 0 }
            return CharacterSet.alphanumerics.contains(scalar) ? 5 : 0
        }
    }
}
