import Foundation
import Testing
@testable import BaruchNotes

struct JSONFinderTests {
    @Test(arguments: [
        #"{"a":"x"}"#,
        "```json\n{\"a\":\"x\"}\n```",
        #"Here you go {really}: {"a":"x"} Hope that helps {}."#,
        #"An open { brace, then {"a":"x"}"#,
    ])
    func findsTheJSONInTheText(_ text: String) throws {
        let json = try #require(JSONFinder.object(in: text))
        #expect(try JSONDecoder().decode([String: String].self, from: json) == ["a": "x"])
    }

    @Test func bracesAndQuotesInsideStringsAreText() throws {
        let object = #"{"summary":"He said \"use } and {\" שלום","more":{"b":[1,{"c":2}]}}"#
        #expect(JSONFinder.object(in: "Sure!\n\(object)\nDone.") == Data(object.utf8))
    }

    @Test(arguments: ["", "No JSON here.", #"{"a":"cut off"#, "[1,2]", "{not: json}"])
    func withoutAnObjectThereIsNone(_ text: String) {
        #expect(JSONFinder.object(in: text) == nil)
    }
}
