import XCTest
@testable import OST_Remote

final class RunnerBadgeTests: XCTestCase {

    private func makeBadge(height: CGFloat) -> OSTRunnerBadge {
        let badge = OSTRunnerBadge(frame: CGRect(x: 0, y: 0, width: 343, height: height))
        badge.confirmButton.isHidden = false
        badge.editButton.isHidden = false
        badge.layoutIfNeeded()
        return badge
    }

    func test_confirmIsPrimaryButton_titledConfirm() {
        let badge = makeBadge(height: 104)
        XCTAssertTrue((badge.confirmButton as Any) is PrimaryButton)
        XCTAssertEqual(badge.confirmButton.title(for: .normal), "Confirm")
    }

    func test_buttonsAtLeast44Tall() {
        for h: CGFloat in [104, 120] {
            let badge = makeBadge(height: h)
            XCTAssertGreaterThanOrEqual(badge.confirmButton.frame.height, 44, "confirm @\(h)")
            XCTAssertGreaterThanOrEqual(badge.editButton.frame.height, 44, "edit @\(h)")
        }
    }

    func test_confirmWiderThanEditAndAtLeastHalfWidth() {
        for h: CGFloat in [104, 120] {
            let badge = makeBadge(height: h)
            XCTAssertGreaterThanOrEqual(badge.confirmButton.frame.width, 0.5 * badge.bounds.width, "@\(h)")
            XCTAssertGreaterThan(badge.confirmButton.frame.width, badge.editButton.frame.width, "@\(h)")
        }
    }

    func test_editTitleAndAccessibility() {
        let badge = makeBadge(height: 104)
        XCTAssertEqual(badge.editButton.title(for: .normal), "Edit")
        XCTAssertEqual(badge.editButton.accessibilityLabel, "Edit recorded time")
    }
}
