import Foundation

/// 行頭オフセット（UTF-16）の索引。改行は "\n" のみを扱う。
/// 編集時は変更範囲だけを再走査するので、大きなファイルでも軽い。
public struct LineIndex: Sendable {
    public private(set) var starts: [Int] = [0]

    public init() {}
    public init(string: NSString) { rebuild(string) }

    public var lineCount: Int { starts.count }

    public mutating func rebuild(_ string: NSString) {
        var result: [Int] = [0]
        result.reserveCapacity(max(16, string.length / 32))
        LineIndex.forEachNewline(in: string, range: NSRange(location: 0, length: string.length)) {
            result.append($0 + 1)
        }
        starts = result
    }

    /// - Parameters:
    ///   - editedRange: 編集後の文字列における変更範囲
    ///   - delta: 文字数の増減
    public mutating func update(editedRange: NSRange, changeInLength delta: Int, in string: NSString) {
        let oldStart = editedRange.location
        let oldEnd = editedRange.location + editedRange.length - delta
        let lower = firstIndex(greaterThan: oldStart)
        let upper = max(lower, firstIndex(greaterThan: oldEnd))
        var inserted: [Int] = []
        LineIndex.forEachNewline(in: string, range: editedRange) { inserted.append($0 + 1) }
        starts.replaceSubrange(lower..<upper, with: inserted)
        guard delta != 0 else { return }
        let from = lower + inserted.count
        starts.withUnsafeMutableBufferPointer { buf in
            var i = from
            while i < buf.count {
                buf[i] += delta
                i += 1
            }
        }
    }

    /// offset を含む行（0 始まり）
    public func line(containing offset: Int) -> Int {
        max(0, firstIndex(greaterThan: offset) - 1)
    }

    public func start(ofLine line: Int) -> Int {
        starts[min(max(line, 0), starts.count - 1)]
    }

    /// 行末（改行文字の手前）のオフセット
    public func contentEnd(ofLine line: Int, totalLength: Int) -> Int {
        line + 1 < starts.count ? starts[line + 1] - 1 : totalLength
    }

    /// 行の範囲を前後に広げる。片側ごとに count 行まで、かつ maxLength 文字まで（渡した範囲の行は必ず含む）
    public func expand(_ range: ClosedRange<Int>, byLines count: Int, maxLength: Int, totalLength: Int) -> ClosedRange<Int> {
        let first = firstIndex(greaterThan: start(ofLine: range.lowerBound) - maxLength - 1)
        let end = range.upperBound + 1 < lineCount ? starts[range.upperBound + 1] : totalLength
        let limit = end + maxLength
        // 途中までしか入らない行は含めない
        let last = totalLength <= limit ? lineCount - 1 : firstIndex(greaterThan: limit) - 2
        return max(first, range.lowerBound - count, 0)...min(last, range.upperBound + count, lineCount - 1)
    }

    func firstIndex(greaterThan value: Int) -> Int {
        var lo = 0
        var hi = starts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if starts[mid] > value { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }

    static func forEachNewline(in string: NSString, range: NSRange, _ body: (Int) -> Void) {
        guard range.length > 0 else { return }
        let chunk = 1 << 14
        let buffer = UnsafeMutablePointer<unichar>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        var loc = range.location
        let end = NSMaxRange(range)
        while loc < end {
            let len = min(chunk, end - loc)
            string.getCharacters(buffer, range: NSRange(location: loc, length: len))
            for i in 0..<len where buffer[i] == 0x0A {
                body(loc + i)
            }
            loc += len
        }
    }
}
