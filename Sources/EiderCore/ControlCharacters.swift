import Foundation

/// 画面に何も表示されない制御コードなどを、略称（ESC・NUL など）で見えるようにするための判定。
/// 対象の文字は決まった幅を取り、改行もしない（行番号は "\n" だけで数えるので、表示と行番号がずれないように）。
public enum ControlCharacters {
    /// 表示に使う幅（等幅フォントの何文字分か）。略称が 3 文字まで収まるように 2 文字分
    public static let columns = 2

    private static let c0Names = [
        "NUL", "SOH", "STX", "ETX", "EOT", "ENQ", "ACK", "BEL", "BS", "HT", "LF", "VT", "FF", "CR", "SO", "SI",
        "DLE", "DC1", "DC2", "DC3", "DC4", "NAK", "SYN", "ETB", "CAN", "EM", "SUB", "ESC", "FS", "GS", "RS", "US",
    ]

    /// 略称で表示する文字なら、その略称を返す。タブと改行（\n）は対象外
    public static func name(for c: unichar) -> String? {
        guard isTarget(c) else { return nil }
        switch c {
        case 0x00...0x1F: return c0Names[Int(c)]
        case 0x7F: return "DEL"
        case 0x85: return "NEL"         // 次の行
        case 0x80...0x9F: return String(format: "%02X", c)   // そのほかの C1 制御文字はコードで示す
        case 0x2028: return "LS"        // 行区切り
        case 0x2029: return "PS"        // 段落区切り
        case 0x200B: return "ZW"        // ゼロ幅スペース
        case 0x2060: return "WJ"        // 単語結合子
        case 0xFEFF: return "BOM"       // 行の途中の BOM
        // 文字の向きを変える制御文字。後ろの文字の並びが入れ替わって見えるので、あることを示す
        case 0x200E: return "LRM"
        case 0x200F: return "RLM"
        case 0x202A: return "LRE"
        case 0x202B: return "RLE"
        case 0x202C: return "PDF"
        case 0x202D: return "LRO"
        case 0x202E: return "RLO"
        case 0x2066: return "LRI"
        case 0x2067: return "RLI"
        case 0x2068: return "FSI"
        case 0x2069: return "PDI"
        default: return nil
        }
    }

    /// 略称で表示する文字かどうか。ほとんどの文字は最初の 2 行で素早く除外する。
    /// 絵文字の結合に使うゼロ幅接合子（U+200D）や異体字セレクタは、見た目を壊すので対象外
    @inline(__always)
    public static func isTarget(_ c: unichar) -> Bool {
        if c >= 0x20 && c < 0x7F { return false }
        if c >= 0xA0 && c < 0x200B { return false }
        switch c {
        case 0x09, 0x0A: return false
        case 0x00...0x1F, 0x7F...0x9F: return true
        case 0x200B, 0x2060, 0xFEFF, 0x2028, 0x2029: return true
        case 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: return true
        default: return false
        }
    }
}
