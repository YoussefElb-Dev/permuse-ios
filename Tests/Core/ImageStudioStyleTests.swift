import Foundation
import XCTest
@testable import PermuseCore

final class ImageStudioStyleTests: XCTestCase {
    func testStyleTravelsInBothPromptFormatsButLeavesTheDraftEditable() throws {
        let recipe = ImageStudioRecipe(model: "lab/art", prompt: "A red umbrella", style: .watercolor)
        let expected = recipe.prompt + "\n\n" + ImageStudioStyle.watercolor.instruction
        let base = "https://example.test/v1"
        let generation = try ImageStudioWire.request(base: base, key: "", recipe: recipe, editPNG: nil)
        let body = try JSONSerialization.jsonObject(with: XCTUnwrap(generation.httpBody)) as? [String: Any]
        XCTAssertEqual(body?["prompt"] as? String, expected)
        XCTAssertNil(body?["style"])
        let edit = try ImageStudioWire.request(base: base, key: "", recipe: recipe,
                                               editPNG: Data([137,80,78,71,13,10,26,10,0]))
        let multipart = try XCTUnwrap(edit.httpBody)
        XCTAssertNotNil(multipart.range(of: Data(expected.utf8)))
        var reopened = try JSONDecoder().decode(ImageStudioRecipe.self, from: JSONEncoder().encode(recipe))
        XCTAssertEqual(reopened.prompt, "A red umbrella")
        XCTAssertEqual(reopened.renderedPrompt, expected)
        reopened.style = nil
        XCTAssertEqual(reopened.renderedPrompt, "A red umbrella")
    }

    func testOldRecipesAndPromptLimits() throws {
        let data = Data(#"{"model":"ink","prompt":"Mountain","aspect":"Square","quality":"low"}"#.utf8)
        let old = try JSONDecoder().decode(ImageStudioRecipe.self, from: data)
        XCTAssertNil(old.style)
        XCTAssertEqual(old.renderedPrompt, "Mountain")
        for style in ImageStudioStyle.allCases {
            XCTAssertThrowsError(try ImageStudioRecipe(model: "ink", prompt: "  ", style: style).validate())
            let prompt = String(repeating: "x", count: ImageStudioWire.maxPromptBytes)
            XCTAssertThrowsError(try ImageStudioRecipe(model: "ink", prompt: prompt, style: style).validate())
            XCTAssertNoThrow(try ImageStudioRecipe(model: "ink", prompt: "Mountain", style: style).validate())
        }
    }
}
