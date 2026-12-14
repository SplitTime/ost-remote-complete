import XCTest
@testable import OST_Remote

final class BibNotFoundHintTests: XCTestCase {
    func test_hintCopy() {
        XCTAssertEqual(BibNotFoundHint.message, "Not on this roster. Try Refresh Roster.")
        XCTAssertEqual(BibNotFoundHint.actionTitle, "Refresh Roster")
    }
}
