import Foundation

/// Fills in names for entries that were recorded before their bib was on the roster.
enum EntryNameResolver {
    /// For every unsubmitted entry of the current event with an empty name, looks the bib up in the roster
    /// and fills in `fullName` (and `entryCourseId` when missing). Returns the number
    /// fixed. Does not save.
    @discardableResult
    static func fillMissingNames() -> Int {
        guard let eventId = CurrentCourse.getCurrentCourse()?.eventId else { return 0 }
        let entries = EntryModel.mr_findAll(with: NSPredicate(format: "submitted == nil && combinedCourseId == %@", eventId)) as? [EntryModel] ?? []
        var fixed = 0
        for entry in entries where (entry.fullName ?? "").isEmpty {
            guard let bib = entry.bibNumber, !bib.isEmpty else { continue }
            let predicate = NSPredicate(format: "bibNumber == %@", NSDecimalNumber(string: bib))
            guard let effort = EffortModel.mr_findFirst(with: predicate) as? EffortModel,
                  let name = effort.fullName, !name.isEmpty else { continue }
            entry.fullName = name
            if entry.entryCourseId == nil {
                entry.entryCourseId = effort.eventId?.stringValue
            }
            fixed += 1
        }
        return fixed
    }
}

/// Re-downloads the event roster, applies it, and re-resolves names for entries
/// recorded for bibs that were missing from the old roster.
final class RosterRefresher {
    static let shared = RosterRefresher()
    static let didRefreshNotification = Notification.Name("OSTRosterDidRefresh")

    private(set) var isRefreshing = false
    private let fetch: (String, @escaping (Any?, Error?) -> Void) -> Void

    init(fetch: @escaping (String, @escaping (Any?, Error?) -> Void) -> Void = OSTBackend.shared.getEventsDetails) {
        self.fetch = fetch
    }

    /// Completion is called on the main queue (as the backend delivers it). A call
    /// made while a refresh is in flight completes immediately with no work.
    func refresh(completion: @escaping (Error?) -> Void) {
        guard !isRefreshing else { completion(nil); return }
        guard let course = CurrentCourse.getCurrentCourse() else {
            completion(NSError(domain: "RosterRefresher", code: 1,
                               userInfo: [NSLocalizedDescriptionKey: "No event is selected."]))
            return
        }
        isRefreshing = true
        let eventId = course.eventId
        fetch(eventId ?? "") { [weak self] object, error in
            guard let self = self else { return }
            self.isRefreshing = false
            if let error = error { completion(error); return }
            // Change Event / logout may have replaced the course while this was in
            // flight; applying the old payload would clobber the new roster.
            if course.isDeleted || course.managedObjectContext == nil
                || CurrentCourse.getCurrentCourse()?.eventId != eventId {
                completion(NSError(domain: "RosterRefresher", code: 2,
                                   userInfo: [NSLocalizedDescriptionKey: "The event changed during the refresh."]))
                return
            }
            EventDetails.apply(object as? [String: Any] ?? [:], to: course)
            EntryNameResolver.fillMissingNames()
            NSManagedObjectContext.mr_saveDefaultContext()
            NotificationCenter.default.post(name: RosterRefresher.didRefreshNotification, object: nil)
            completion(nil)
        }
    }
}
