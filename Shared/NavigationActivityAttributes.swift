import ActivityKit
import Foundation

struct NavigationActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var maneuverInstruction: String
        var maneuverSymbolName: String
        var distanceToManeuverMeters: Double
        var remainingTimeSeconds: Double
        var remainingDistanceMeters: Double
        var etaText: String
        var hasArrived: Bool
    }

    var destinationName: String
    var transportModeTitle: String
}

enum NavigationLiveActivityFormatting {
    static func compactDistance(_ meters: Double) -> String {
        guard meters.isFinite, meters >= 0, meters < Double(Int.max) else { return "—" }
        if meters < 1000 {
            return L10n.compactMeters(Int(meters.rounded()))
        }
        let km = meters / 1000
        if km < 10 {
            return L10n.compactKilometers(String(format: "%.1f", km))
        }
        return L10n.compactKilometers("\(Int(km.rounded()))")
    }

    static func remainingTime(_ seconds: Double) -> String {
        guard let total = Int(exactly: seconds.rounded()), total >= 0 else { return "—" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 && minutes > 0 {
            return L10n.compactHoursAndMinutes(hours, minutes)
        }
        if hours > 0 {
            return L10n.compactHours(hours)
        }
        if minutes > 0 {
            return L10n.compactMinutes(minutes)
        }
        return L10n.compactLessThanOneMinute
    }

    static func etaClock(_ seconds: Double, now: Date = Date()) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: now.addingTimeInterval(seconds))
    }

    static func contentState(
        instruction: String,
        symbolName: String,
        distanceToManeuverMeters: Double,
        remainingTimeSeconds: Double,
        remainingDistanceMeters: Double,
        hasArrived: Bool,
        now: Date = Date()
    ) -> NavigationActivityAttributes.ContentState {
        NavigationActivityAttributes.ContentState(
            maneuverInstruction: hasArrived ? L10n.arrivedAtDestination : instruction,
            maneuverSymbolName: hasArrived ? "flag.checkered" : symbolName,
            distanceToManeuverMeters: hasArrived ? 0 : distanceToManeuverMeters,
            remainingTimeSeconds: hasArrived ? 0 : remainingTimeSeconds,
            remainingDistanceMeters: hasArrived ? 0 : remainingDistanceMeters,
            etaText: etaClock(hasArrived ? 0 : remainingTimeSeconds, now: now),
            hasArrived: hasArrived
        )
    }
}

enum NavigationLiveActivityThrottle {
    static let minimumInterval: TimeInterval = 2
    static let maneuverDistanceDelta: Double = 8
    static let remainingDistanceDelta: Double = 20
    static let remainingTimeDelta: Double = 12

    static func shouldPublish(
        previous: NavigationActivityAttributes.ContentState?,
        next: NavigationActivityAttributes.ContentState,
        lastPublishedAt: Date?,
        now: Date = Date()
    ) -> Bool {
        guard let previous else { return true }
        if previous.maneuverInstruction != next.maneuverInstruction { return true }
        if previous.maneuverSymbolName != next.maneuverSymbolName { return true }
        if previous.hasArrived != next.hasArrived { return true }
        if next.hasArrived { return false }

        let elapsed = lastPublishedAt.map { now.timeIntervalSince($0) } ?? .greatestFiniteMagnitude
        guard elapsed < 0 || elapsed >= minimumInterval else { return false }
        if previous.etaText != next.etaText { return true }

        if abs(previous.distanceToManeuverMeters - next.distanceToManeuverMeters) >= maneuverDistanceDelta {
            return true
        }
        if abs(previous.remainingDistanceMeters - next.remainingDistanceMeters) >= remainingDistanceDelta {
            return true
        }
        if abs(previous.remainingTimeSeconds - next.remainingTimeSeconds) >= remainingTimeDelta {
            return true
        }
        return false
    }
}
