import CoreLocation
import Foundation

enum MapsFormatters {
    static func distance(_ meters: CLLocationDistance) -> String {
        guard meters.isFinite, meters >= 0, meters < Double(Int.max) else { return "—" }
        if meters < 1000 {
            return "\(Int(meters.rounded())) 米"
        }
        let km = meters / 1000
        if km < 10 {
            return String(format: "%.1f 公里", km)
        }
        return "\(Int(km.rounded())) 公里"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        guard let total = Int(exactly: seconds.rounded()), total >= 0 else { return "—" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 && minutes > 0 {
            return "\(hours) 小时 \(minutes) 分钟"
        }
        if hours > 0 {
            return "\(hours) 小时"
        }
        if minutes > 0 {
            return "\(minutes) 分钟"
        }
        return "不到 1 分钟"
    }

    static func etaClock(_ seconds: TimeInterval) -> String {
        NavigationLiveActivityFormatting.etaClock(seconds)
    }

    static func clock(_ date: Date) -> String {
        NavigationLiveActivityFormatting.etaClock(0, now: date)
    }
}
