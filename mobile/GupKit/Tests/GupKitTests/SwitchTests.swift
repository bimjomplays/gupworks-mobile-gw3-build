import Foundation
import XCTest
#if canImport(GupKit)
@testable import GupKit
#else
@testable import GupWorks3
#endif

// a361: a model whose sign-in is switched off on the PC comes with `unavailable` (its reason); older replies without it decode as before.
final class SwitchTests: XCTestCase {
    func testSwitchedOffModelCarriesItsReason() throws {
        let reply = try JSONDecoder().decode(ModelsReply.self, from: Data(#"""
        {"models":[{"id":"claude-opus-5-5","label":"Opus 5.5","provider":"Claude","note":"Claude is switched off in Settings",
          "efforts":["high"],"unavailable":"Claude is switched off in Settings"},
         {"id":"gpt-6.2-sol","label":"GPT 6.2 Sol","provider":"OpenAI","note":"subscription","efforts":["high"]}]}
        """#.utf8))
        XCTAssertEqual(reply.models[0].unavailable, "Claude is switched off in Settings")
        XCTAssertNil(reply.models[1].unavailable)
    }
}
