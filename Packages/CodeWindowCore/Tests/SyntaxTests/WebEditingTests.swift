import Foundation
import Testing
@testable import Syntax

struct WebEditingTests {
    private func partner(_ marked: String) -> String? {
        let location = (marked as NSString).range(of: "|").location
        let text = marked.replacingOccurrences(of: "|", with: "")
        guard let match = TagPair.match(in: text, at: location) else { return nil }
        return "\(match.name.location),\(match.partner.location)"
    }

    @Test func findsTheOtherTag() {
        #expect(partner("<di|v><div></div></div>") == "1,18")
        #expect(partner("<div><div></div></d|iv>") == "18,1")
        #expect(partner("<p| a=\">\" on={() => x < 2}>{ok && <p/>}</p>") != nil)
        #expect(partner("const a: Array<string|> = []") == nil)
        #expect(partner("<img| src=\"a\">") == nil)
        #expect(partner("<div>te|xt</div>") == nil)
        // Fragments.
        #expect(partner("<|></>") == "1,4")
        #expect(partner("<Foo.Bar|>x</Foo.Bar>") == "1,12")
    }

    @Test func readsAndWritesColors() {
        let found = ColorLiteral.find(in: "a { color: #7C3AED; b: rgb(16, 185, 129); c: hsl(0 100% 50% / 0.5) } &#123; #header")
        #expect(found.map(\.format) == [.hex, .rgb, .hsl])
        #expect(ColorLiteral.write(found[0].color, as: .hex) == "#7c3aed")
        #expect(ColorLiteral.write(found[1].color, as: .rgb) == "rgb(16 185 129)")
        #expect(ColorLiteral.write(found[2].color, as: .hsl) == "hsl(0 100% 50% / 0.5)")
        #expect(ColorLiteral.write(.init(red: 1, green: 0, blue: 0), as: .oklch) == "oklch(0.628 0.258 29.2)")
        let back = ColorLiteral.parse("oklch(0.628 0.2577 29.23)")!.color
        #expect(back.red > 0.99 && back.green < 0.02 && back.blue < 0.02)
    }
}

struct EmmetTests {
    @Test func expandsAbbreviations() {
        let list = Emmet.expand("ul.menu>li.item$*2", jsx: true, indent: "  ", unit: "  ")
        #expect(list?.text == "<ul className=\"menu\">\n    <li className=\"item1\"></li>\n    <li className=\"item2\"></li>\n  </ul>")
        #expect(list?.cursor == 48)
        #expect(Emmet.expand("#a+img", jsx: false, indent: "", unit: "  ")?.text == "<div id=\"a\"></div>\n<img src=\"\" alt=\"\">")
        #expect(Emmet.abbreviation(endingLine: "    div.card>p{Hi there}") == "div.card>p{Hi there}")
        #expect(Emmet.abbreviation(endingLine: "  nav") == "nav")
        #expect(Emmet.abbreviation(endingLine: "  items.map") == nil)
        #expect(Emmet.abbreviation(endingLine: "  return a > b") == nil)
    }
}

struct TailwindClassTests {
    @Test func findsClassesAndColors() {
        #expect(TailwindClasses.classStart(in: #"<div className="p-4 md:bg-re"#) == 23)
        #expect(TailwindClasses.classStart(in: #"cn("a", "tex"#) == 9)
        #expect(TailwindClasses.classStart(in: #"const a = "bg-"#) == nil)
        #expect(TailwindClasses.classStart(in: #"<div className="a">bg"#) == nil)
        #expect(TailwindClasses.colorName(of: "md:hover:bg-red-500/50", among: ["red-500"]) == "red-500")
        #expect(TailwindClasses.colorName(of: "border-t-black", among: ["black"]) == "black")
        #expect(TailwindClasses.colorName(of: "p-red-500", among: ["red-500"]) == nil)
        #expect(TailwindClasses.matches("flex", in: ["inline-flex", "flex-col", "flex"]) == ["flex", "flex-col", "inline-flex"])
    }
}
