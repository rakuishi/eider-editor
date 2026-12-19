import Foundation

/// ファイルの改行コード
public enum LineEnding: String, Codable, Sendable {
    case lf, crlf, cr

    public var label: String {
        switch self {
        case .lf: return "LF"
        case .crlf: return "CRLF"
        case .cr: return "CR"
        }
    }

    /// メニューで選べる改行コード。CR（Mac OS 9 以前）は今ではまず使われないので選べなくする。
    /// CR のファイルを開いたときは、読み込みと CR のままの保存はできる
    public static let choices: [LineEnding] = [.lf, .crlf]

    /// メニューに出す説明（どこで使われる改行コードか）
    public var menuTitle: String {
        switch self {
        case .lf: return "LF（macOS / Linux）"
        case .crlf: return "CRLF（Windows）"
        case .cr: return "CR（古い Mac）"
        }
    }

    public var string: String {
        switch self {
        case .lf: return "\n"
        case .crlf: return "\r\n"
        case .cr: return "\r"
        }
    }
}

/// 改行コードの判定と統一。エディタの内部では改行をすべて LF（\n）で扱う。
public enum Newlines {
    /// ファイル全体の改行を数え、いちばん多い種類を返す。
    /// 最初の 1 つだけで決めると、LF のファイルに紛れた \r 1 つで全体が CR 扱いになってしまうため。
    /// 同数のときは LF → CRLF → CR の順に優先する。改行がなければ LF。
    public static func detect(_ data: Data) -> (ending: LineEnding, isMixed: Bool) {
        var lf = 0, crlf = 0, cr = 0
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            let bytes = buffer.bindMemory(to: UInt8.self)
            let count = bytes.count
            var i = 0
            while i < count {
                let b = bytes[i]
                if b == 0x0A {
                    lf += 1
                } else if b == 0x0D {
                    if i + 1 < count && bytes[i + 1] == 0x0A {
                        crlf += 1
                        i += 1
                    } else {
                        cr += 1
                    }
                }
                i += 1
            }
        }
        let kinds = [lf, crlf, cr].filter { $0 > 0 }.count
        let ending: LineEnding
        if crlf > lf && crlf >= cr {
            ending = .crlf
        } else if cr > lf && cr > crlf {
            ending = .cr
        } else {
            ending = .lf
        }
        return (ending, kinds > 1)
    }

    /// \r\n と \r を \n にそろえる
    public static func normalize(_ text: String) -> String {
        guard text.utf8.contains(0x0D) else { return text }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// 内部の \n を、保存する改行コードに戻す
    public static func denormalize(_ text: String, to ending: LineEnding) -> String {
        ending == .lf ? text : text.replacingOccurrences(of: "\n", with: ending.string)
    }
}
