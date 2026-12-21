import Foundation
import XCTest
@testable import PermuseCore

final class WorkbenchTests: XCTestCase {
    func testLibraryWithoutWorkbenchKeepsItsHistoryOnFirstWorkbenchSave() throws {
        let providerID = UUID(), threadID = UUID(), entryID = UUID()
        // The old file must not pick up new keys from the current encoder.
        let old = Data("""
        {
          "version": 1, "chosen": "\(providerID)", "lastThread": "\(threadID)",
          "providers": [{"id":"\(providerID)","name":"Lab","base":"https://fixture.example/v1",
                         "discovered":[],"manual":["lab/model"],"selected":"lab/model","stream":true}],
          "threads": [{"id":"\(threadID)","title":"Saved conversation","updated":0,
                       "route":{"providerID":"\(providerID)","providerName":"Lab","model":"lab/model"},
                       "messages":[{"id":"\(entryID)","role":"user","text":"Keep this note","state":"complete"}]}]
        }
        """.utf8)
        var library = try JSONDecoder().decode(Library.self, from: old)
        let thread = try XCTUnwrap(library.threads.first)
        XCTAssertEqual(library.chosen, providerID)
        XCTAssertEqual(library.lastThread, thread.id)
        XCTAssertEqual(thread.messages.first?.id, entryID)
        XCTAssertEqual(thread.messages.first?.text, "Keep this note")
        XCTAssertNil(thread.project)
        XCTAssertNil(thread.forkEntry)

        var bench = library.workbench ?? Workbench()
        XCTAssertEqual(bench, Workbench())
        let form = PromptForm(name: "Brief", body: "Summarize [topic]")
        bench.forms.append(form)
        library.workbench = bench
        let restored = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(library))
        XCTAssertEqual(restored.threads, [thread])
        XCTAssertEqual(restored.providers.map(\.selected), ["lab/model"])
        XCTAssertEqual(restored.lastThread, threadID)
        XCTAssertEqual(restored.workbench?.forms, [form])
    }

    func testTemplateListsFieldsOnceInOrderAndFillsEveryOccurrence() {
        let form = PromptForm(name: "Review", body: "[topic] for [audience]\nRevisit [topic].")
        XCTAssertEqual(form.fields, ["topic", "audience"])
        XCTAssertEqual(form.fill(["topic": "maps"]), "maps for [audience]\nRevisit maps.")
        XCTAssertEqual(form.fill(["topic": "[audience]", "audience": "editors"]),
                       "[audience] for editors\nRevisit [audience].")
    }

    func testEstimateRequiresARateAndBothTokenCounts() throws {
        let route = ChatRoute(providerID: UUID(), providerName: "Lab", model: "lab/model")
        func event(_ tokens: TokenUsage?) -> MeterEvent {
            MeterEvent(id: UUID(), date: Date(), route: route, tokens: tokens)
        }
        var bench = Workbench()
        let counted = event(.init(prompt_tokens: 1_500, completion_tokens: 250, total_tokens: nil))
        XCTAssertNil(bench.estimate(counted))
        bench.rates[Workbench.key(route)] = Rate(input: 2, output: 8)
        let incomplete: [TokenUsage?] = [
            nil,
            .init(prompt_tokens: nil, completion_tokens: nil, total_tokens: 100),
            .init(prompt_tokens: 30, completion_tokens: nil, total_tokens: 100),
            .init(prompt_tokens: nil, completion_tokens: 70, total_tokens: 100)
        ]
        for tokens in incomplete {
            XCTAssertNil(bench.estimate(event(tokens)), "Incomplete usage: \(String(describing: tokens))")
        }
        XCTAssertEqual(try XCTUnwrap(bench.estimate(counted)), 0.005, accuracy: 1e-12)
        XCTAssertEqual(bench.estimate(event(.init(prompt_tokens: 0, completion_tokens: 0, total_tokens: 0))), 0)
    }

    func testNestedBranchKeepsProjectAndPointsToItsImmediateFork() throws {
        let project = UUID()
        let a = ChatRoute(providerID: UUID(), providerName: "A", model: "alpha")
        let b = ChatRoute(providerID: UUID(), providerName: "B", model: "beta")
        let question = Entry(role: .user, text: "Question"), answer = Entry(role: .assistant, text: "Answer")
        let root = ChatThread(instructions: "Cite sources", project: project, route: a, messages: [question, answer])
        let child = try XCTUnwrap(root.branch(through: answer.id, to: b))
        XCTAssertEqual(child.project, project)
        XCTAssertEqual(child.parent, root.id)
        XCTAssertEqual(child.forkEntry, answer.id)
        XCTAssertEqual(child.route, b)

        let grandchild = try XCTUnwrap(child.branch(through: question.id, to: a))
        XCTAssertEqual(grandchild.project, project)
        XCTAssertEqual(grandchild.instructions, root.instructions)
        XCTAssertEqual(grandchild.parent, child.id)
        XCTAssertEqual(grandchild.forkEntry, question.id)
        XCTAssertEqual(grandchild.messages, [question])
    }
}
