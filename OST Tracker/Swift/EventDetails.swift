import Foundation

/// Applies an event-details API response (`/events/:id` with `included`) to the
/// persisted `CurrentCourse`. Shared by event selection and roster refresh.
enum EventDetails {
    /// Sets data-entry groups, pacer monitoring, per-event split/short-name maps,
    /// reconciles the effort roster, and stores the event's home time zone.
    /// Does not set event/split identity fields (callers own those) and does not save.
    static func apply(_ root: [String: Any], to course: CurrentCourse) {
        let attributes = (root["data"] as? [String: Any])?["attributes"] as? [String: Any]
        course.dataEntryGroups = attributes?["dataEntryGroups"]
        course.monitorPacers = attributes?["monitorPacers"] as? NSNumber

        let included = root["included"] as? [[String: Any]] ?? []
        EffortModel.mr_reconcile(fromIncluded: included, ofType: "efforts")

        var eventIdsAndSplits = [String: [Any]]()
        var eventShortNames = [String: String]()
        for dict in included where (dict["type"] as? String) == "events" {
            guard let eid = dict["id"] as? String else { continue }
            let attrs = dict["attributes"] as? [String: Any]
            if let shortName = attrs?["shortName"] as? String {
                eventShortNames[eid] = shortName
            }
            var arr = eventIdsAndSplits[eid] ?? []
            if let psn = attrs?["parameterizedSplitNames"] { arr.append(psn) }
            eventIdsAndSplits[eid] = arr
        }
        course.eventIdsAndSplits = eventIdsAndSplits
        course.eventShortNames = eventShortNames

        EventTimeZone.store(railsName: attributes?["homeTimeZone"] as? String)
    }
}

/// The event's home time zone, persisted in UserDefaults (the Core Data model is frozen).
enum EventTimeZone {
    static let defaultsKey = "OSTEventHomeTimeZone"

    /// Stores the Rails/ActiveSupport zone name (e.g. "Mountain Time (US & Canada)").
    /// nil clears the stored value.
    static func store(railsName: String?) {
        if let name = railsName, !name.isEmpty {
            UserDefaults.standard.set(name, forKey: defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        }
    }

    /// The stored home time zone, or the device zone when none/unknown.
    static func current() -> TimeZone {
        let name = UserDefaults.standard.string(forKey: defaultsKey)
        return timeZone(forRailsName: name) ?? .current
    }

    /// Resolves a Rails zone name (or an IANA identifier) to a TimeZone.
    static func timeZone(forRailsName name: String?) -> TimeZone? {
        guard let name = name, !name.isEmpty else { return nil }
        if let iana = railsToIANA[name] { return TimeZone(identifier: iana) }
        return TimeZone(identifier: name)
    }

    /// Subset of ActiveSupport::TimeZone::MAPPING covering North America and common world zones.
    private static let railsToIANA: [String: String] = [
        "Pacific Time (US & Canada)": "America/Los_Angeles",
        "Mountain Time (US & Canada)": "America/Denver",
        "Central Time (US & Canada)": "America/Chicago",
        "Eastern Time (US & Canada)": "America/New_York",
        "Arizona": "America/Phoenix",
        "Alaska": "America/Juneau",
        "Hawaii": "Pacific/Honolulu",
        "Atlantic Time (Canada)": "America/Halifax",
        "Newfoundland": "America/St_Johns",
        "Indiana (East)": "America/Indiana/Indianapolis",
        "Saskatchewan": "America/Regina",
        "Central America": "America/Guatemala",
        "Mexico City": "America/Mexico_City",
        "Tijuana": "America/Tijuana",
        "Puerto Rico": "America/Puerto_Rico",
        "Bogota": "America/Bogota",
        "Lima": "America/Lima",
        "Santiago": "America/Santiago",
        "Buenos Aires": "America/Argentina/Buenos_Aires",
        "Brasilia": "America/Sao_Paulo",
        "UTC": "Etc/UTC",
        "London": "Europe/London",
        "Dublin": "Europe/Dublin",
        "Lisbon": "Europe/Lisbon",
        "Paris": "Europe/Paris",
        "Berlin": "Europe/Berlin",
        "Madrid": "Europe/Madrid",
        "Rome": "Europe/Rome",
        "Amsterdam": "Europe/Amsterdam",
        "Zurich": "Europe/Zurich",
        "Vienna": "Europe/Vienna",
        "Athens": "Europe/Athens",
        "Helsinki": "Europe/Helsinki",
        "Istanbul": "Europe/Istanbul",
        "Moscow": "Europe/Moscow",
        "Cairo": "Africa/Cairo",
        "Johannesburg": "Africa/Johannesburg",
        "Nairobi": "Africa/Nairobi",
        "Dubai": "Asia/Dubai",
        "Kolkata": "Asia/Kolkata",
        "Kathmandu": "Asia/Kathmandu",
        "Bangkok": "Asia/Bangkok",
        "Singapore": "Asia/Singapore",
        "Hong Kong": "Asia/Hong_Kong",
        "Beijing": "Asia/Shanghai",
        "Taipei": "Asia/Taipei",
        "Seoul": "Asia/Seoul",
        "Tokyo": "Asia/Tokyo",
        "Perth": "Australia/Perth",
        "Adelaide": "Australia/Adelaide",
        "Brisbane": "Australia/Brisbane",
        "Sydney": "Australia/Sydney",
        "Melbourne": "Australia/Melbourne",
        "Auckland": "Pacific/Auckland",
    ]
}
