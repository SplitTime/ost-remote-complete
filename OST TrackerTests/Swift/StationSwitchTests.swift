import XCTest
import CoreData
@testable import OST_Remote

/// Changing station while Live Entry is already showing must refresh its title and
/// In/Out buttons (#14); `viewWillAppear` is not re-run in that case.
final class StationSwitchTests: XCTestCase {
    private var savedStack: CoreDataStack!
    private var window: UIWindow?
    private var savedAutoSync = false

    override func setUp() {
        super.setUp()
        savedStack = CoreDataStack.shared
        savedAutoSync = AutoSyncController.shared.autoSyncEnabled
        CoreDataStack.shared = CoreDataStack(inMemory: true)
    }

    override func tearDown() {
        window?.isHidden = true
        window = nil
        AutoSyncController.shared.autoSyncEnabled = savedAutoSync
        CoreDataStack.shared = savedStack
        savedStack = nil
        super.tearDown()
    }

    private func groups() throws -> [[String: Any]] {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixture.data("event_details_437")) as? [String: Any])
        let attrs = try XCTUnwrap((root["data"] as? [String: Any])?["attributes"] as? [String: Any])
        return try XCTUnwrap(attrs["dataEntryGroups"] as? [[String: Any]])
    }

    private func group(_ title: String) throws -> [String: Any] {
        try XCTUnwrap(try groups().first { ($0["title"] as? String) == title })
    }

    private func setStation(_ course: CurrentCourse, _ title: String) throws {
        course.splitName = title
        course.splitAttributes = try group(title)
    }

    private func hostedTracker() throws -> (OSTRunnerTrackerViewController, CurrentCourse) {
        let course = try XCTUnwrap(CurrentCourse.mr_createEntity() as? CurrentCourse)
        try setStation(course, "Start")
        let tracker = OSTRunnerTrackerViewController()
        let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        w.rootViewController = tracker
        w.isHidden = false
        window = w
        w.layoutIfNeeded()
        return (tracker, course)
    }

    func test_reloadForCurrentStation_updatesTitleAndButtons() throws {
        let (tracker, course) = try hostedTracker()
        XCTAssertEqual(tracker.lblTitle.text, "Start")
        XCTAssertTrue(tracker.btnRight.isHidden)

        try setStation(course, "Raspberry 1")
        tracker.reloadForCurrentStation()

        XCTAssertEqual(tracker.lblTitle.text, "Raspberry 1")
        XCTAssertEqual(tracker.btnLeft.title(for: .normal), "Raspberry 1 In")
        XCTAssertEqual(tracker.btnRight.title(for: .normal), "Raspberry 1 Out")
        XCTAssertFalse(tracker.btnLeft.isHidden)
        XCTAssertFalse(tracker.btnRight.isHidden)
    }

    func test_reloadForCurrentStation_releasesHeldEntry() throws {
        let (tracker, _) = try hostedTracker()
        tracker.runnerBadge.isHidden = false
        tracker.lblPersonAdded.text = "Camellia Klein"

        tracker.reloadForCurrentStation()

        XCTAssertTrue(tracker.runnerBadge.isHidden)
        XCTAssertEqual(tracker.lblPersonAdded.text, "Enter Bib Number")
    }

    func test_reappearing_doesNotWipeHeldEntry() throws {
        let (tracker, _) = try hostedTracker()
        tracker.runnerBadge.isHidden = false

        tracker.viewWillAppear(false)

        XCTAssertFalse(tracker.runnerBadge.isHidden)
    }
}
