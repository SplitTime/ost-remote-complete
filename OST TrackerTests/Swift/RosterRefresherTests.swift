import XCTest
import CoreData
@testable import OST_Remote

final class RosterRefresherTests: XCTestCase {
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

    private func makeEntry(bib: String, name: String?, submitted: Bool = false) -> EntryModel {
        let e = EntryModel.mr_createEntity() as! EntryModel
        e.bibNumber = bib
        e.fullName = name
        e.submitted = submitted ? NSNumber(value: true) : nil
        return e
    }

    private func makeEffort(bib: Int, name: String, eventId: Int = 471) {
        let f = EffortModel.mr_createEntity() as! EffortModel
        f.bibNumber = NSDecimalNumber(value: bib)
        f.fullName = name
        f.eventId = NSDecimalNumber(value: eventId)
    }

    func test_fillMissingNames_fillsUnsubmittedUnknownBib() {
        _ = makeCourse()
        let entry = makeEntry(bib: "7", name: nil)
        entry.combinedCourseId = "471"
        makeEffort(bib: 7, name: "Camellia Klein")
        XCTAssertEqual(EntryNameResolver.fillMissingNames(), 1)
        XCTAssertEqual(entry.fullName, "Camellia Klein")
        XCTAssertEqual(entry.entryCourseId, "471")
    }

    func test_fillMissingNames_skipsSubmittedAndNamedEntries() {
        let submitted = makeEntry(bib: "7", name: nil, submitted: true)
        let named = makeEntry(bib: "7", name: "X")
        makeEffort(bib: 7, name: "Camellia Klein")
        XCTAssertEqual(EntryNameResolver.fillMissingNames(), 0)
        XCTAssertNil(submitted.fullName)
        XCTAssertEqual(named.fullName, "X")
    }

    private func makeCourse() -> CurrentCourse {
        let course = CurrentCourse.mr_createEntity() as! CurrentCourse
        course.eventId = "471"
        return course
    }

    func test_refresh_appliesDetailsResolvesNamesAndNotifies() throws {
        _ = makeCourse()
        let entry = makeEntry(bib: "7", name: nil)
        entry.combinedCourseId = "471"
        let root = try JSONSerialization.jsonObject(with: Fixture.data("event_details_437"))
        var requestedId: String?
        let refresher = RosterRefresher(fetch: { id, done in requestedId = id; done(root, nil) })
        let notified = expectation(forNotification: RosterRefresher.didRefreshNotification, object: nil)
        let done = expectation(description: "completion")
        var completionError: Error?
        refresher.refresh { completionError = $0; done.fulfill() }
        wait(for: [notified, done], timeout: 2)
        XCTAssertNil(completionError)
        XCTAssertEqual(requestedId, "471")
        XCTAssertEqual(entry.fullName, "Camellia Klein")
        XCTAssertFalse(refresher.isRefreshing)
        // apply ran: the fixture roster is present and the zone was stored.
        let bib7 = EffortModel.mr_findFirst(with: NSPredicate(format: "bibNumber == %@", NSDecimalNumber(value: 7))) as? EffortModel
        XCTAssertEqual(bib7?.fullName, "Camellia Klein")
        XCTAssertEqual(UserDefaults.standard.string(forKey: tzKey), "Mountain Time (US & Canada)")
    }

    func test_fillMissingNames_ignoresOtherEventsEntries() {
        _ = makeCourse()
        let other = makeEntry(bib: "7", name: nil)
        other.combinedCourseId = "999"
        let mine = makeEntry(bib: "7", name: nil)
        mine.combinedCourseId = "471"
        makeEffort(bib: 7, name: "Camellia Klein")
        XCTAssertEqual(EntryNameResolver.fillMissingNames(), 1)
        XCTAssertNil(other.fullName)
        XCTAssertEqual(mine.fullName, "Camellia Klein")
    }

    func test_refresh_staleResponseAfterEventChange_isIgnored() throws {
        _ = makeCourse()
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixture.data("event_details_437")) as? [String: Any])
        var pending: ((Any?, Error?) -> Void)?
        let refresher = RosterRefresher(fetch: { _, done in pending = done })
        let notified = expectation(forNotification: RosterRefresher.didRefreshNotification, object: nil)
        notified.isInverted = true
        var completionError: Error?
        var completed = false
        refresher.refresh { completionError = $0; completed = true }
        XCTAssertTrue(refresher.isRefreshing)

        // Change Event happens while the request is in flight.
        let event = try XCTUnwrap(EventModel.mr_createEntity() as? EventModel)
        event.eventId = "437"
        event.eventGroupId = "437"
        event.name = "New"
        event.multiLap = NSNumber(value: false)
        let attrs = try XCTUnwrap((fixture["data"] as? [String: Any])?["attributes"] as? [String: Any])
        let groups = try XCTUnwrap(attrs["dataEntryGroups"] as? [[String: Any]])
        OSTEventSelectionViewController.replaceCurrentCourse(event: event, station: groups[1], details: fixture)
        let effortsBefore = (EffortModel.mr_findAll(with: nil) as? [EffortModel] ?? []).count
        XCTAssertGreaterThan(effortsBefore, 0)
        XCTAssertEqual(UserDefaults.standard.string(forKey: tzKey), "Mountain Time (US & Canada)")

        // The old event's response arrives late.
        let stale: [String: Any] = ["data": ["attributes": ["homeTimeZone": "Eastern Time (US & Canada)"]], "included": []]
        pending?(stale, nil)

        wait(for: [notified], timeout: 0.2)
        XCTAssertTrue(completed)
        XCTAssertNotNil(completionError)
        XCTAssertFalse(refresher.isRefreshing)
        XCTAssertEqual((EffortModel.mr_findAll(with: nil) as? [EffortModel] ?? []).count, effortsBefore)
        XCTAssertEqual(UserDefaults.standard.string(forKey: tzKey), "Mountain Time (US & Canada)")
    }

    func test_refresh_propagatesFetchError() {
        _ = makeCourse()
        let entry = makeEntry(bib: "7", name: nil)
        let failure = NSError(domain: "test", code: 42)
        let refresher = RosterRefresher(fetch: { _, done in done(nil, failure) })
        var received: Error?
        refresher.refresh { received = $0 }
        XCTAssertEqual((received as NSError?)?.code, 42)
        XCTAssertNil(entry.fullName)
    }
}
