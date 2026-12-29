import Foundation
import XCTest
@testable import RoweCore

final class RoweMathReadingTests: XCTestCase {
    private func block(_ text: String) -> Block { Block(documentId: "math", content: text) }

    private func parts(_ block: Block) -> [String] {
        let segments = RoweMathReading.segments(in: block) ?? [.prose(NSRange(location: 0, length: block.content.utf16.count))]
        let ns = block.content as NSString
        XCTAssertEqual(segments.map { ns.substring(with: $0.range) }.joined(), block.content)
        return segments.map {
            switch $0 {
            case .prose(let range): return "P:" + RoweMathReading.prose(range, in: block).content
            case .equation(_, let latex, _): return "E:" + latex
            }
        }
    }

    func testReportedEquationHasNoProseDuplicateAndRetainsEditableSource() throws {
        let original = block("$a^2+2ab+b^2$")
        XCTAssertEqual(parts(original), ["E:a^2+2ab+b^2"])
        let restored = try JSONDecoder().decode(Block.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(restored.content, "$a^2+2ab+b^2$")
        XCTAssertEqual(parts(restored), parts(original))
    }

    func testInlineDisplayAndAdjacentEquationsStayInOrder() {
        XCTAssertEqual(parts(block("Before $x$ middle $$\ny^{2}\n$$ after $z$.")),
                       ["P:Before ", "E:x", "P: middle ", "E:y^{2}", "P: after ", "E:z", "P:."])
        XCTAssertEqual(parts(block("$a$$b$$c$")), ["E:a", "E:b", "E:c"])
        XCTAssertEqual(parts(block("$$x +\ny$$")), ["E:x +\ny"])
    }

    func testLiteralsEscapesAndMalformedInputAreNotSilentlyRemoved() {
        for source in ["", "plain", "$", "$$", "$$$$", "$ $", "$$ \n $$", "$left", "$no\nmatch$",
                       "$5 and $10", "Pay $ 5 and $ 10", #"\$x\$"#, #"$\frac{a$"#, "`$notMath$`", "``$x$``"] {
            XCTAssertNil(RoweMathReading.segments(in: block(source)), source)
        }
        XCTAssertEqual(parts(block(#"\$5, $x+\$y$, \\$z$"#)),
                       [#"P:\$5, "#, #"E:x+\$y"#, #"P:, \\"#, "E:z"])
        XCTAssertEqual(parts(block(#"\`before $x$ after \`"#)), [#"P:\`before "#, "E:x", #"P: after \`"#])
        var protectedTick = block("`link $x$ `")
        protectedTick.runs = [TextRunAttributes(location: 0, length: 1, linkURL: "https://example.org")]
        XCTAssertEqual(parts(protectedTick), ["P:`link ", "E:x", "P: `"])
        XCTAssertEqual(parts(block("$ x + 1 $")), ["E:x + 1"])
        XCTAssertEqual(parts(block("$$unclosed and $z$")), ["P:$$unclosed and ", "E:z"])
        XCTAssertEqual(parts(block("$x$ and $unfinished")), ["E:x", "P: and $unfinished"])
    }

    func testRichTextAndCaretsUseOriginalUTF16Coordinates() throws {
        let source = "👩🏽‍💻 $α²$ and 🧪 link"
        let ns = source as NSString
        let term = ns.range(of: "$α²$")
        let suffix = ns.range(of: " and 🧪 link")
        let link = ns.range(of: "link")
        var original = block(source)
        original.runs = [
            TextRunAttributes(location: 0, length: ns.length, isBold: true),
            TextRunAttributes(location: link.location, length: link.length, linkURL: "https://example.org")
        ]
        let before = original
        let segments = try XCTUnwrap(RoweMathReading.segments(in: original))
        XCTAssertEqual(segments, [.prose(NSRange(location: 0, length: term.location)),
                                  .equation(term, latex: "α²", editOffset: term.location + 1),
                                  .prose(suffix)])
        let tail = RoweMathReading.prose(suffix, in: original)
        XCTAssertEqual(tail.content, ns.substring(with: suffix))
        XCTAssertEqual(tail.runs[0].length, suffix.length)
        XCTAssertEqual(tail.runs[1].location + suffix.location, link.location)
        XCTAssertEqual(tail.runs[1].linkURL, original.runs[1].linkURL)
        XCTAssertEqual(original, before)
    }

    func testCodeBlocksInlineCodeAndLinkLabelsRemainLiteral() {
        var value = block("$x$")
        value.isInlineCode = true
        XCTAssertNil(RoweMathReading.segments(in: value))
        value.isInlineCode = false
        value.kind = .code
        XCTAssertNil(RoweMathReading.segments(in: value))
        var styled = block("$x$ then $y$ then $z$")
        let ns = styled.content as NSString
        let code = ns.range(of: "$x$"), link = ns.range(of: "$y$")
        styled.runs = [
            TextRunAttributes(location: code.location, length: code.length, isCode: true),
            TextRunAttributes(location: link.location, length: link.length, linkURL: "https://example.org")
        ]
        XCTAssertEqual(parts(styled), ["P:$x$ then $y$ then ", "E:z"])
    }
}
