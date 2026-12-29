import Foundation
import Testing
@testable import Syntax

struct TextCleanupTests {
    private func cleaned(_ text: String) -> String {
        var result = text as NSString
        for change in TextCleanup.changes(for: text).reversed() {
            result = result.replacingCharacters(in: change.range, with: change.replacement) as NSString
        }
        return result as String
    }

    @Test(arguments: [("a  \nb\t\n", "a\nb\n"), ("a", "a\n"), ("a  ", "a\n"), ("a\r\nb ", "a\r\nb\r\n"), ("", ""), ("a\n", "a\n")])
    func trimsLinesAndEndsWithABreak(text: String, expected: String) {
        #expect(cleaned(text) == expected)
    }
}
