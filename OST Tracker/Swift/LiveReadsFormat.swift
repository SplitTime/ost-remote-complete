import Foundation

/// Pure presentation helpers for the live reads list. Kept free of UIKit and
/// global state so the formatting rules are unit-testable.
enum LiveReadsFormat {

    /// Event-local wall clock (`HH:mm:ss`) for one read.
    ///
    /// `absolute_time` is preferred: it is the canonical instant, rendered in
    /// `zone` (the event's home zone). `entered_time` is only a fallback for when
    /// `absolute_time` is missing or unparseable. Its clock is pulled out as-is,
    /// because RFID reads stamp `entered_time` in UTC, so it is not
    /// event-local. Its format also varies by source (a bare `10:42:03`, or a
    /// full `2022-07-12 23:58:28-6:00` from the app). `—` when neither is usable.
    static func clock(enteredTime: String?, absoluteTime: String?, zone: TimeZone = .current) -> String {
        if let absolute = absoluteTime,
           let date = absoluteParser.date(from: absolute) ?? absoluteParserNoFraction.date(from: absolute) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = zone
            f.dateFormat = "HH:mm:ss"
            return f.string(from: date)
        }
        if let entered = enteredTime, let hms = firstClock(in: entered) {
            return hms
        }
        return "—"
    }

    /// Title line for a read: the bib, plus the runner's name when it could be
    /// resolved from the local roster. Falls back to the bare bib when the name
    /// is missing or blank (e.g. an unmatched read).
    static func nameLine(bib: String, name: String?) -> String {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "#\(bib)" : "#\(bib)  \(trimmed)"
    }

    /// Human-readable label for a read's `source`. Reads from this device →
    /// "This app"; any other `ost-remote` device → "Remote device"; everything
    /// else passes through verbatim (e.g. "Rake Task"). Empty when missing.
    static func friendlySource(_ raw: String?, myUUID: String?) -> String {
        guard let raw = raw, !raw.isEmpty else { return "" }
        guard raw == "ost-remote" || raw.hasPrefix("ost-remote-") else { return raw }
        let uuid = raw == "ost-remote" ? "" : String(raw.dropFirst("ost-remote-".count))
        if let myUUID = myUUID, !uuid.isEmpty, uuid == myUUID { return "This app" }
        return "Remote device"
    }

    // MARK: - Helpers

    /// First `HH:mm:ss` substring (the time-of-day), ignoring date and offset.
    private static func firstClock(in s: String) -> String? {
        guard let r = s.range(of: "[0-9]{2}:[0-9]{2}:[0-9]{2}", options: .regularExpression) else { return nil }
        return String(s[r])
    }

    private static let absoluteParserNoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let absoluteParser: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}
