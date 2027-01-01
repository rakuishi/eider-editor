import Foundation
import Testing
@testable import EiderCore

struct SyntaxTests {
    /// 「種類:文字」を並べたもの
    private func tokens(_ path: String, _ text: String) throws -> [String] {
        let line = text as NSString
        return try #require(Syntax.of(path: path)).tokens(in: line, lineStart: 0, lineEnd: line.length)
            .map { "\($0.kind):\(line.substring(with: $0.range))" }
    }

    @Test func swift() throws {
        #expect(try tokens("a/B.swift", #"    let cart = Cart(items, saved: true, 0.10) // 型"#)
            == ["keyword:let", "type:Cart", "constant:true", "constant:0.10", "comment:// 型"])
        #expect(try tokens("B.swift", "func total(_ x: Int) { log(.default) }") == ["keyword:func", "function:total", "type:Int", "function:log"])
    }

    @Test func コメントと文字列は先に始まったほうを取る() throws {
        #expect(try tokens("a.ts", #"get("https://a.b/\"c", 'x') // "d""#)
            == ["function:get", #"string:"https://a.b/\"c""#, "string:'x'", #"comment:// "d""#])
        #expect(try tokens("a.kt", "a /* 1 */ + 2") == ["comment:/* 1 */", "constant:2"])
        #expect(try tokens("a.kt", " * return 1") == ["comment: * return 1"])
        // 絵文字のあとも、位置がずれない
        #expect(try tokens("a.swift", #"f("🏔️", 1)"#) == ["function:f", #"string:"🏔️""#, "constant:1"])
    }

    @Test func 途中の行でも本文全体での位置を返す() throws {
        let text = "// 1\nlet a = 2\n// 3" as NSString
        let tokens = try #require(Syntax.of(path: "a.swift")).tokens(in: text, lineStart: 5, lineEnd: 14)
        #expect(tokens.map(\.range) == [NSRange(location: 5, length: 3), NSRange(location: 13, length: 1)])
        #expect(tokens.map(\.kind) == [.keyword, .constant])
    }

    @Test func シャープのコメント() throws {
        #expect(try tokens("a.sh", ##"if [ $# = 0 ]; then echo "${#a}" # 無し"##)
            == ["keyword:if", "constant:0", "keyword:then", ##"string:"${#a}""##, "comment:# 無し"])
        #expect(try tokens("Gemfile", "gem 'a' # b") == ["string:'a'", "comment:# b"])
        #expect(try tokens("a.py", "def f(self): return None") == ["keyword:def", "function:f", "keyword:self", "keyword:return", "constant:None"])
        #expect(try tokens("a.go", "func f() int") == ["keyword:func", "function:f"])
    }

    @Test func キーと値() throws {
        #expect(try tokens("a.json", #"  "Name": "a", "n": 1, "b": null"#)
            == [#"key:"Name""#, #"string:"a""#, #"key:"n""#, "constant:1", #"key:"b""#, "constant:null"])
        #expect(try tokens("a.yml", "  - runs-on: 'x' # Y") == ["key:runs-on", "string:'x'", "comment:# Y"])
        #expect(try tokens("a.yml", "url: http://Example.com") == ["key:url"])
    }

    @Test func CSSのセレクタ() throws {
        #expect(try tokens("a.css", "a:hover {") == ["tag:a", "function::hover"])
        #expect(try tokens("a.css", "ul > li.on::before, #add {") == ["tag:ul", "tag:li", "function:.on", "function:::before", "function:#add"])
        #expect(try tokens("a.css", #"[data-theme="dark"] {"#) == ["function:data-theme", #"string:"dark""#])
        #expect(try tokens("a.css", "* { margin: 0 }") == ["constant:margin", "constant:0"])
        #expect(try tokens("a.css", "a{color:red}h1{top:0}")
            == ["tag:a", "constant:color", "constant:red", "tag:h1", "constant:top", "constant:0"])
        // { のない行では、タグ名は値と見分けられない
        #expect(try tokens("a.css", ".a:hover,") == ["function:.a", "function::hover"])
        #expect(try tokens("a.css", "h1,") == ["constant:h1"])
    }

    @Test func CSSのプロパティと値() throws {
        #expect(try tokens("a.css", "  --width: min(100vw, -1.5px); /* 幅 */")
            == ["constant:--width", "function:min", "constant:100", "keyword:vw", "constant:-1.5", "keyword:px", "comment:/* 幅 */"])
        #expect(try tokens("a.css", "  color: #0052cc !important;") == ["constant:color", "constant:#0052cc", "keyword:!important"])
        #expect(try tokens("a.css", "    color 0.2s,") == ["constant:color", "constant:0.2", "keyword:s"])
        #expect(try tokens("a.css", "src: url(../a.png), url(//b.c/d);")
            == ["constant:src", "function:url", "constant:a", "constant:png", "function:url", "constant:b", "constant:c", "constant:d"])
        #expect(try tokens("a.css", "@media (prefers-color-scheme: dark) {")
            == ["keyword:@media", "constant:prefers-color-scheme", "constant:dark"])
    }

    @Test func SCSS() throws {
        #expect(try tokens("a.scss", "&-on { @include radius($r); } // 丸") ==
            ["function:&-on", "keyword:@include", "function:radius", "constant:$r", "comment:// 丸"])
        #expect(try tokens("a.scss", "width: calc(#{$a} + 1px);")
            == ["constant:width", "function:calc", "constant:$a", "constant:1", "keyword:px"])
    }

    @Test func 知らない言語と長すぎる行には付けない() throws {
        #expect(Syntax.of(path: "a.txt") == nil)
        #expect(Syntax.of(path: "LICENSE") == nil)
        #expect(try tokens("a.js", String(repeating: "f(1);", count: 1000)).isEmpty)
    }

    @Test func 閉じない引用符が続いても遅くならない() throws {
        let time = try ContinuousClock().measure {
            for path in ["a.swift", "a.kt", "a.ts", "a.rb", "a.sh", "a.json", "a.yml", "a.css", "a.scss"] {
                _ = try tokens(path, String(repeating: #"\"a "#, count: 490))
                _ = try tokens(path, String(repeating: "/*'- ", count: 390))
                _ = try tokens(path, String(repeating: "a .b:c ", count: 280))
            }
        }
        #expect(time < .seconds(1))
    }
}
