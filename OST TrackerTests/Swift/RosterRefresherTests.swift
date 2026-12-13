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
        let entry = makeEntry(bib: "7", name: nil)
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
