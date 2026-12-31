import CoreLocation
import Foundation

enum MapsFormatters {
    static func distance(_ meters: CLLocationDistance) -> String {
        guard meters.isFinite, meters >= 0, meters < Double(Int.max) else { return "—" }
        if meters < 1000 {
            return L10n.meters(Int(meters.rounded()))
        }
        let km = meters / 1000
        if km < 10 {
            return L10n.kilometers(String(format: "%.1f", km))
        }
        return L10n.kilometers("\(Int(km.rounded()))")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        guard let total = Int(exactly: seconds.rounded()), total >= 0 else { return "—" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 && minutes > 0 {
            return L10n.hoursAndMinutes(hours, minutes)
        }
        if hours > 0 {
            return L10n.hours(hours)
        }
        if minutes > 0 {
            return L10n.minutes(minutes)
        }
        return L10n.lessThanOneMinute
    }

    static func etaClock(_ seconds: TimeInterval) -> String {
        NavigationLiveActivityFormatting.etaClock(seconds)
    }

    static func clock(_ date: Date) -> String {
        NavigationLiveActivityFormatting.etaClock(0, now: date)
    }
}
