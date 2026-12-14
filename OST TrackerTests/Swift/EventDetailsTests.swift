import XCTest
import CoreData
@testable import OST_Remote

final class EventDetailsTests: XCTestCase {
    private var savedStack: CoreDataStack!
    private let tzKey = "OSTEventHomeTimeZone"

    override func setUp() {
        super.setUp()
        savedStack = CoreDataStack.shared
        CoreDataStack.shared = CoreDataStack(inMemory: true)
        UserDefaults.standard.removeObject(forKey: tzKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: tzKey)
        CoreDataStack.shared = savedStack
        savedStack = nil
        super.tearDown()
    }

    private func fixtureRoot() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Fixture.data("event_details_437")) as? [String: Any])
    }

    private func applyFixture() throws -> CurrentCourse {
        let course = try XCTUnwrap(CurrentCourse.mr_createEntity() as? CurrentCourse)
        EventDetails.apply(try fixtureRoot(), to: course)
        return course
    }

    func test_apply_setsGroupsShortNamesAndPacers() throws {
        let root = try fixtureRoot()
        let attrs = try XCTUnwrap((root["data"] as? [String: Any])?["attributes"] as? [String: Any])
        let expectedGroups = try XCTUnwrap(attrs["dataEntryGroups"] as? [Any])
        let course = try applyFixture()

        XCTAssertEqual((course.dataEntryGroups as? [Any])?.count, expectedGroups.count)
        XCTAssertEqual(expectedGroups.count, 17)
        // The fixture's event has a null shortName, so no short-name entry is produced.
        XCTAssertEqual((course.eventShortNames as? [String: String])?.isEmpty, true)
        let splits = course.eventIdsAndSplits as? [String: [Any]]
        XCTAssertEqual(splits?.keys.sorted(), ["471"])
        XCTAssertEqual(course.monitorPacers, attrs["monitorPacers"] as? NSNumber)
        XCTAssertEqual(course.monitorPacers?.boolValue, true)
    }

    func test_apply_keysShortNamesByEventId() throws {
        let course = try XCTUnwrap(CurrentCourse.mr_createEntity() as? CurrentCourse)
        let root: [String: Any] = [
            "data": ["attributes": [:]],
            "included": [["type": "events", "id": "471",
                          "attributes": ["shortName": "Sawatch 50", "parameterizedSplitNames": ["a", "b"]]]],
        ]
        EventDetails.apply(root, to: course)
        XCTAssertEqual(course.eventShortNames as? [String: String], ["471": "Sawatch 50"])
        XCTAssertEqual((course.eventIdsAndSplits as? [String: [Any]])?["471"]?.count, 1)
    }

    func test_apply_reconcilesEfforts() throws {
        _ = try applyFixture()
        let effort = EffortModel.mr_findFirst(with: NSPredicate(format: "bibNumber == %@", NSDecimalNumber(value: 7))) as? EffortModel
        XCTAssertEqual(effort?.fullName, "Camellia Klein")
    }

    func test_apply_storesHomeTimeZone() throws {
        _ = try applyFixture()
        XCTAssertEqual(EventTimeZone.current().identifier, "America/Denver")
    }

    func test_timeZone_unknownNameIsNil_andCurrentFallsBack() {
        XCTAssertNil(EventTimeZone.timeZone(forRailsName: "Narnia"))
        EventTimeZone.store(railsName: nil)
        XCTAssertEqual(EventTimeZone.current(), TimeZone.current)
    }

    func test_timeZone_acceptsIANAIdentifier() {
        XCTAssertEqual(EventTimeZone.timeZone(forRailsName: "America/Denver")?.identifier, "America/Denver")
    }

    func test_timeZone_requiredRailsNames() {
        let expected = [
            "Pacific Time (US & Canada)": "America/Los_Angeles",
            "Mountain Time (US & Canada)": "America/Denver",
            "Central Time (US & Canada)": "America/Chicago",
            "Eastern Time (US & Canada)": "America/New_York",
            "Arizona": "America/Phoenix",
            "Alaska": "America/Juneau",
            "Hawaii": "Pacific/Honolulu",
            "Atlantic Time (Canada)": "America/Halifax",
            "UTC": "Etc/UTC",
            "London": "Europe/London",
        ]
        for (rails, iana) in expected {
            XCTAssertEqual(EventTimeZone.timeZone(forRailsName: rails)?.identifier, iana, rails)
        }
    }
}
