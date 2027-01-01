import AppKit
import EiderCore

enum AppearanceMode: Int {
    case system = 0, light = 1, dark = 2
}

/// アプリ全体の設定（UserDefaults に保存）
final class Settings {
    static let shared = Settings()
    static let defaultFontSize: CGFloat = 16
    static let fontSizeRange: ClosedRange<CGFloat> = 8...72

    private let defaults = UserDefaults.standard

    var fontSize: CGFloat {
        get {
            let v = defaults.double(forKey: "fontSize")
            return v > 0 ? CGFloat(v) : Self.defaultFontSize
        }
        set {
            let clamped = min(max(newValue, Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound)
            defaults.set(Double(clamped), forKey: "fontSize")
        }
    }

    var wrapLines: Bool {
        get { defaults.object(forKey: "wrapLines") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "wrapLines") }
    }

    var appearance: AppearanceMode {
        get { AppearanceMode(rawValue: defaults.integer(forKey: "appearance")) ?? .system }
        set { defaults.set(newValue.rawValue, forKey: "appearance") }
    }

    var font: NSFont { NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular) }

    func applyAppearance() {
        switch appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// ライト／ダークで自動的に切り替わる色
enum Palette {
    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    /// コンフリクトのチップ: HEAD 側（青）と取り込む側（緑）
    static let conflictOurs = dynamic(light: rgb(0.10, 0.45, 0.90), dark: rgb(0.40, 0.63, 1.00))
    static let conflictTheirs = dynamic(light: rgb(0.13, 0.60, 0.25), dark: rgb(0.34, 0.80, 0.45))

    /// 本文の文字色。真っ黒・真っ白は背景とのコントラストが強すぎて目が疲れるので、少しやわらげる
    static let text = dynamic(light: rgb(0.17, 0.18, 0.20), dark: rgb(0.85, 0.86, 0.88))

    /// 制御コードの略称（赤）と、その下に敷く薄い枠。見えない文字があることに気づけるよう目立たせる
    static let controlSymbol = dynamic(light: rgb(0.78, 0.18, 0.30), dark: rgb(0.98, 0.52, 0.58))
    static let controlSymbolBackground = dynamic(light: rgb(0.78, 0.18, 0.30, 0.12), dark: rgb(0.98, 0.52, 0.58, 0.18))

    static let findMatch = dynamic(light: rgb(1.0, 0.85, 0.0, 0.40), dark: rgb(1.0, 0.80, 0.0, 0.30))
    static let currentLine = dynamic(light: rgb(0, 0, 0, 0.035), dark: rgb(1, 1, 1, 0.045))

    private static func hex(_ light: Int, _ dark: Int) -> NSColor {
        func color(_ v: Int) -> NSColor {
            rgb(CGFloat(v >> 16 & 0xFF) / 255, CGFloat(v >> 8 & 0xFF) / 255, CGFloat(v & 0xFF) / 255)
        }
        return dynamic(light: color(light), dark: color(dark))
    }

    // Markdown とコードの色
    private static let tokenComment = hex(0x59636E, 0x8B949E)
    private static let tokenKeyword = hex(0xCF222E, 0xFF7B72)
    private static let tokenString = hex(0x0A3069, 0xA5D6FF)
    private static let tokenConstant = hex(0x0550AE, 0x79C0FF)
    private static let tokenFunction = hex(0x6639BA, 0xD2A8FF)
    private static let tokenParameter = hex(0x953800, 0xFFA657)
    private static let tokenLink = hex(0x0052CC, 0x8AB4F8)
    /// URL・引用用の灰色（本文より一段だけ控えめ）
    private static let mutedGray = dynamic(light: rgb(0.33, 0.35, 0.39), dark: rgb(0.74, 0.76, 0.80))

    static func markdown(_ style: MarkdownStyle) -> NSColor {
        switch style {
        case .heading, .listMarker: return tokenConstant
        case .strong, .emphasis: return tokenParameter
        case .code: return tokenKeyword
        case .linkText: return tokenLink
        case .url, .quote: return mutedGray
        case .syntax: return tokenComment
        }
    }

    /// コードの色。Markdown と同じ色を使い回す
    static func syntax(_ kind: Syntax.Kind) -> NSColor {
        switch kind {
        case .comment: return tokenComment
        case .keyword, .key: return tokenKeyword
        case .string, .tag: return tokenString
        case .constant: return tokenConstant
        case .function, .type: return tokenFunction
        }
    }
}
