import Foundation

/// コードの簡単な色分け。1 行ずつ、正規表現 1 つで分ける。
/// 前の行は見ないので、複数行のコメントや文字列は、2 行目から普通のコードとして扱う（`*` で始まる行だけは救う）
public struct Syntax: Sendable, Equatable {
    public enum Kind: String, CaseIterable, Sendable { case comment, string, key, constant, keyword, type, function, tag }

    private let regex: NSRegularExpression
    /// 縮めた JavaScript など、とても長い行は読むためのものではないので、色を付けない
    private static let maxLength = 2000

    /// 拡張子で言語を決める。知らないものは nil
    public static func of(path: String) -> Syntax? {
        let name = (path as NSString).lastPathComponent
        return all[(name as NSString).pathExtension.lowercased()] ?? all[name]
    }

    /// 1 行（start..<end、改行を含まない）の色分け。重ならず、前から順に並ぶ
    public func tokens(in text: NSString, lineStart start: Int, lineEnd end: Int) -> [(range: NSRange, kind: Kind)] {
        let length = end - start
        guard length > 0, length <= Self.maxLength else { return [] }
        // 本文全体を String に変換しないよう、1 行だけを取り出す
        let line = text.substring(with: NSRange(location: start, length: length))
        return regex.matches(in: line, range: NSRange(location: 0, length: length)).compactMap { match in
            for kind in Kind.allCases {
                let range = match.range(withName: kind.rawValue)
                if range.length > 0 { return (NSRange(location: start + range.location, length: range.length), kind) }
            }
            return nil
        }
    }

    // MARK: 言語の表

    private static let slashComment = #"//.*|/\*.*?(?:\*/|$)|^\s*\*(?=[\s/]|$).*"#
    /// シェルの $# や ${#name} はコメントではない
    private static let hashComment = #"(?<!\S)#.*"#

    private static func string(_ quotes: String) -> String {
        quotes.map { #"\#($0)(?:[^\#($0)\\]|\\.)*+\#($0)"# }.joined(separator: "|")
    }

    private init(comment: String?, quotes: String, key: String? = nil, keywords: String = "") {
        let words = keywords.split(separator: " ").joined(separator: "|")
        // 先に書いたものが勝つ。文字列の中の // や、コメントの中の " を取り違えないため、この 2 つを先にする
        let parts: [(Kind, String?)] = [
            (.comment, comment),
            (.key, key),
            (.string, Self.string(quotes)),
            (.constant, #"(?<![\w.$])(?:\d\w*(?:\.\d\w*)?|true|false|nil|null|None|True|False|undefined)\b"#),
            // foo.default のように、点に続くものは名前
            (.keyword, words.isEmpty ? nil : #"(?<![\w.$@])(?:\#(words))\b"#),
            // キーと値だけの形式では、ただの文章に色が付いてしまう
            (.type, words.isEmpty ? nil : #"\b[A-Z]\w*"#),
            (.function, words.isEmpty ? nil : #"\b[a-z_]\w*(?=\()"#),
        ]
        self.init(parts: parts)
    }

    private init(parts: [(Kind, String?)]) {
        let pattern = parts.compactMap { kind, part in part.map { "(?<\(kind.rawValue)>\($0))" } }.joined(separator: "|")
        regex = try! NSRegularExpression(pattern: pattern)
    }

    /// CSS と SCSS。後ろに { がある語はセレクタ、それ以外の語はプロパティ名か値とみなす。
    /// プロパティ名と値は同じ色なので、`color 0.2s,` のような値の続きの行と見分けなくてよい
    private static func css(lineComment: Bool) -> Syntax {
        // SCSS の #{$a} の { は数えない。@media などの条件はセレクタではない
        let selector = #"(?=[^{};]*(?<!#)\{)(?<!@[^{};]{0,200})"#
        let word = #"(?:--?|\$)?[a-zA-Z_][\w-]*+"#
        return Syntax(parts: [
            // 全称セレクタの「* {」は、コメントの続きではない
            (.comment, #"/\*.*?(?:\*/|$)|^\s*\*(?=[\s/]|$)(?!.*\{).*"# + (lineComment ? #"|(?<![:(])//.*"# : "")),
            (.string, string("\"'")),
            // @media、!important、数値の単位
            (.keyword, #"@[a-zA-Z-]+|!\s*[a-z]+|(?<=\d)(?:%|[a-zA-Z]+\b)"#),
            (.function, [
                #"\#(word)(?=\()"#,
                #"(?<=@(?:include|mixin)\s)\#(word)"#,
                // .class（url(a.png) の拡張子は除く）、#id、&-suffix、[属性]、:hover
                #"(?<![\w/.-])\.\#(word)"#,
                #"(?:[.#&]|(?<=\[))\#(word)\#(selector)"#,
                #"::[a-zA-Z-]++|:[a-zA-Z][\w-]*+(?:\#(selector)|(?=[^{};]*,\s*$))"#,
            ].joined(separator: "|")),
            (.tag, word + selector),
            (.constant, #"#[\w-]+|(?<![\w-])[+-]?(?:\d+(?:\.\d+)?|\.\d+)(?:e[+-]?\d+)?|"# + word),
        ])
    }

    private static let all: [String: Syntax] = {
        let script = "async await break case catch class const continue default delete do else export extends finally for from function if import in instanceof let new of return static super switch this throw try typeof var void while yield"
        let languages: [(names: String, syntax: Syntax)] = [
            ("swift", Syntax(comment: slashComment, quotes: "\"", keywords: "actor any as associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough fileprivate final for func guard if import in indirect init inout internal is lazy let mutating nonisolated open operator override private protocol public repeat rethrows return self Self some static struct subscript super switch throw throws try typealias unowned var weak where while")),
            ("kt kts", Syntax(comment: slashComment, quotes: "\"'", keywords: "abstract as break by catch class companion const constructor continue data do else enum final finally for fun get if import in init inline interface internal is it lateinit object open operator out override package private protected public return sealed set super suspend this throw try typealias val var vararg when where while")),
            ("js jsx mjs cjs", Syntax(comment: slashComment, quotes: "\"'`", keywords: script)),
            ("ts tsx mts cts", Syntax(comment: slashComment, quotes: "\"'`", keywords: script + " abstract any as boolean declare enum implements interface keyof namespace never number private protected public readonly string type unknown")),
            ("rb rake gemspec Gemfile Rakefile Podfile Fastfile", Syntax(comment: hashComment, quotes: "\"'", keywords: "alias and begin break case class def do else elsif end ensure for if in module next not or raise redo require require_relative rescue retry return self super then undef unless until when while yield")),
            ("py", Syntax(comment: hashComment, quotes: "\"'", keywords: "and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return self try while with yield")),
            ("go", Syntax(comment: slashComment, quotes: "\"'`", keywords: "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var")),
            ("sh bash zsh", Syntax(comment: hashComment, quotes: "\"'", keywords: "break case continue do done elif else esac exit export fi for function if in local readonly return set shift source then trap unset until while")),
            ("css", css(lineComment: false)),
            ("scss", css(lineComment: true)),
            ("json", Syntax(comment: nil, quotes: "\"", key: #""(?:[^"\\]|\\.)*+"(?=\s*:)"#)),
            ("yml yaml", Syntax(comment: hashComment, quotes: "\"'", key: #"(?<=^|^[\s-]{1,40})[\w./-]+(?=\s*:(?:\s|$))"#)),
        ]
        return Dictionary(uniqueKeysWithValues: languages.flatMap { language in
            language.names.split(separator: " ").map { (String($0), language.syntax) }
        })
    }()
}
