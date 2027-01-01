import Foundation
import XCTest
@testable import TTSCore

final class FeedbackTests: XCTestCase {
    func testSendsOnlyTheseFields() throws {
        let feedback = Feedback(kind: .idea, message: " Add a sleep timer\n", app: "1.0.0 (23)", os: "iOS 26.1", device: "iPad16,3")
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(feedback)) as? [String: String]
        XCTAssertEqual(sent, ["kind": "idea", "message": "Add a sleep timer", "app": "1.0.0 (23)", "os": "iOS 26.1", "device": "iPad16,3"])
    }

    func testLengthLimits() {
        XCTAssertFalse(Feedback.canSend(" \n "))
        XCTAssertTrue(Feedback.canSend(String(repeating: "a", count: Feedback.characterLimit) + "\n"))
        XCTAssertFalse(Feedback.canSend(String(repeating: "a", count: Feedback.characterLimit + 1)))
        // One family emoji is one Character but 7 scalars, and the server counts scalars.
        XCTAssertEqual(Feedback.length(of: "👨‍👩‍👧‍👦"), 7)
    }

    func testOutcomes() {
        XCTAssertEqual(Feedback.outcome(status: 201), .sent)
        XCTAssertEqual(Feedback.outcome(status: 429), .limitReached)
        XCTAssertEqual(Feedback.outcome(status: 500), .failed)
    }
}
