// Run on a Mac, without Simulator:
// swiftc LiveContainerSwiftUI/FlekStore/Models/FSAppDescription.swift \
//   Tests/FlekDeckReliability/DescriptionParserRegression.swift -o /tmp/description-regression && /tmp/description-regression
import Foundation

@main
struct FlekDescriptionParserRegression {
    static func main() async {
        let nested = await FSDescriptionParser.Worker.shared.render(
            "<ol start='3'><li><p>Outer</p><ul><li>Inner</li></ul>Tail</li><li value=7>B</li><li>C</li></ol>")
        precondition(nested.map { String($0.text.characters) } == ["Outer", "Inner", "Tail", "B", "C"])
        precondition(nested.map(\.kind) == [.listItem(marker: "3."), .listItem(marker: "•"),
                                            .listItem(marker: ""), .listItem(marker: "7."),
                                            .listItem(marker: "8.")])
        precondition(nested.map(\.listDepth) == [0, 1, 0, 0, 0])

        let entities = FSDescriptionParser.blocks(from: "<p>&amp;lt; &amp;#65; &#x41;</p>")
        precondition(entities.map { String($0.text.characters) } == ["&lt; &#65; A"])
        let table = FSDescriptionParser.blocks(from: "<table><tr><th>Left</th><td>Right</td></tr></table>")
        precondition(table.map { String($0.text.characters) } == ["Left | Right"])

        func urls(_ source: String) -> [String] {
            FSDescriptionParser.blocks(from: source).flatMap { block in
                block.text.runs.compactMap { $0.link?.absoluteString }
            }
        }
        precondition(urls("<a href=https://example.org/a>One</a>") == ["https://example.org/a"])
        precondition(urls("<a data-href='https://wrong.example' HREF=\"https://example.org\">Two</a>")
                     == ["https://example.org"])
        precondition(urls("<a title='href=\"https://wrong.example\"' href='mailto:mail@example.org'>No</a>").isEmpty)
        let limit = FSDescriptionParser.blocks(from: "<ol start='\(Int.max)'><li>A</li><li>B</li></ol>")
        precondition(limit.count == 2)
        print("FlekDeck description parser regressions passed")
    }
}
