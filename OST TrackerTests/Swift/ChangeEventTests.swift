import XCTest
import CoreData
@testable import OST_Remote

final class ChangeEventTests: XCTestCase {
    private var savedStack: CoreDataStack!
    private let tzKey = "OSTEventHomeTimeZone"
    private var savedTimeZone: Any?

    override func setUp() {
        super.setUp()
        savedStack = CoreDataStack.shared
        CoreDataStack.shared = CoreDataStack(inMemory: true)
        savedTimeZone = UserDefaults.standard.object(forKey: tzKey)
    }

    override func tearDown() {
        if let tz = savedTimeZone {
            UserDefaults.standard.set(tz, forKey: tzKey)
        } else {
            UserDefaults.standard.removeObject(forKey: tzKey)
        }
        CoreDataStack.shared = savedStack
        savedStack = nil
        super.tearDown()
    }

    // MARK: - Gate

    func test_gate_blocksWhenUnsynced() {
        XCTAssertEqual(ChangeEventGate.evaluate(unsynced: 3), .mustSync(count: 3))
        XCTAssertEqual(ChangeEventGate.evaluate(unsynced: 0), .proceed)
    }

    // MARK: - Unsynced count

    private func makeEntry(courseId: String, submitted: Bool) {
        let e = EntryModel.mr_createEntity() as! EntryModel
        e.bibNumber = "7"
        e.combinedCourseId = courseId
        e.submitted = submitted ? NSNumber(value: true) : nil
    }

    func test_unsyncedEntryCount_countsCurrentEventOnly() {
        let course = CurrentCourse.mr_createEntity() as! CurrentCourse
        course.eventId = "437"
        makeEntry(courseId: "437", submitted: false)
        makeEntry(courseId: "437", submitted: false)
        makeEntry(courseId: "999", submitted: false)
        makeEntry(courseId: "437", submitted: true)

        XCTAssertEqual(AutoSyncController.shared.unsyncedEntryCount, 2)
    }

    // MARK: - Course replacement

    func test_replaceCourse_leavesExactlyOneCurrentCourse() throws {
        let old = try XCTUnwrap(CurrentCourse.mr_createEntity() as? CurrentCourse)
        old.eventId = "group-A"
        old.eventName = "Old Group"
        let staleEffort = try XCTUnwrap(EffortModel.mr_createEntity() as? EffortModel)
        staleEffort.bibNumber = NSDecimalNumber(value: 99999)
        staleEffort.fullName = "Old Roster Runner"
        staleEffort.effortId = "stale-effort"
        _ = CourseSplits.mr_createEntity()
        let syncedHistory = try XCTUnwrap(EntryModel.mr_createEntity() as? EntryModel)
        syncedHistory.combinedCourseId = "group-A"
        syncedHistory.submitted = NSNumber(value: true)

        let details = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Fixture.data("event_details_437")) as? [String: Any])
        let attrs = try XCTUnwrap((details["data"] as? [String: Any])?["attributes"] as? [String: Any])
        let groups = try XCTUnwrap(attrs["dataEntryGroups"] as? [[String: Any]])
        // The fixture's entries carry no splitId; inject a numeric one (the API may
        // send an NSNumber or a String) to check it lands as a String.
        var station = groups[1]
        var entries = try XCTUnwrap(station["entries"] as? [[String: Any]])
        entries[0]["splitId"] = NSNumber(value: 42)
        station["entries"] = entries

        let event = try XCTUnwrap(EventModel.mr_createEntity() as? EventModel)
        event.eventId = "437"
        event.eventGroupId = "437"
        event.name = "Sawatch Fixture"
        event.multiLap = NSNumber(value: false)

        OSTEventSelectionViewController.replaceCurrentCourse(event: event, station: station, details: details)

        let courses = CurrentCourse.mr_findAll(with: nil) as? [CurrentCourse] ?? []
        XCTAssertEqual(courses.count, 1)
        let course = try XCTUnwrap(courses.first)
        XCTAssertEqual(course.eventId, "437")
        XCTAssertEqual(course.eventGroupId, "437")
        XCTAssertEqual(course.eventName, "Sawatch Fixture")
        XCTAssertEqual(course.splitName, "Raspberry 1")
        XCTAssertEqual(course.splitId, "42")
        XCTAssertEqual(course.multiLap, NSNumber(value: false))
        XCTAssertEqual((course.splitAttributes as? [String: Any])?["title"] as? String, "Raspberry 1")
        XCTAssertEqual((course.dataEntryGroups as? [Any])?.count, groups.count)
        XCTAssertEqual((CourseSplits.mr_findAll(with: nil) ?? []).count, 0)

        // The roster is only the new group's.
        let efforts = EffortModel.mr_findAll(with: nil) as? [EffortModel] ?? []
        XCTAssertFalse(efforts.isEmpty)
        XCTAssertFalse(efforts.contains { $0.fullName == "Old Roster Runner" })
        let bib7 = EffortModel.mr_findFirst(with: NSPredicate(format: "bibNumber == %@", NSDecimalNumber(value: 7))) as? EffortModel
        XCTAssertEqual(bib7?.fullName, "Camellia Klein")

        // Synced history is kept.
        XCTAssertEqual((EntryModel.mr_findAll(with: nil) ?? []).count, 1)
    }
}
