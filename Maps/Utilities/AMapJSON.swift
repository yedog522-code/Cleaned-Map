import CoreLocation
import Foundation

enum AMapJSON {
    static func string(_ value: Any?) -> String? {
        switch value {
        case nil, is NSNull:
            return nil
        case let text as String:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed == "[]" ? nil : trimmed
        case let number as NSNumber:
            return number.stringValue
        case let number as Int:
            return String(number)
        case let number as Double:
            return String(number)
        case let array as [Any]:
            if array.isEmpty { return nil }
            if array.count == 1 { return string(array[0]) }
            return nil
        default:
            return nil
        }
    }

    /// AMap distances, durations, fares and stop counts must be safe to round for display.
    static func double(_ value: Any?) -> Double? {
        if let array = value as? [Any] {
            return array.count == 1 ? double(array[0]) : nil
        }
        let number: Double
        if let raw = value as? NSNumber {
            guard CFGetTypeID(raw) != CFBooleanGetTypeID() else { return nil }
            number = raw.doubleValue
        } else if let text = string(value), let parsed = Double(text) {
            number = parsed
        } else {
            return nil
        }
        guard number.isFinite, number >= 0, number < Double(Int.max) else { return nil }
        return number
    }

    static func dictionary(_ value: Any?) -> [String: Any]? {
        if value is NSNull { return nil }
        if let array = value as? [Any] {
            if array.isEmpty { return nil }
            if array.count == 1 { return array[0] as? [String: Any] }
            return nil
        }
        return value as? [String: Any]
    }

    static func dictionaries(_ value: Any?) -> [[String: Any]] {
        if value == nil || value is NSNull { return [] }
        if let array = value as? [[String: Any]] { return array }
        if let array = value as? [Any] {
            return array.compactMap { item in
                if item is NSNull { return nil }
                return item as? [String: Any]
            }
        }
        if let dict = value as? [String: Any] { return [dict] }
        if let text = value as? String, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text == "[]" {
            return []
        }
        return []
    }

    static func parseLonLat(_ text: String?) -> CLLocationCoordinate2D? {
        guard let text, !text.isEmpty, text != "[]" else { return nil }
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        return coordinate(longitude: parts[0], latitude: parts[1])
    }

    private static func coordinate(longitude: Substring, latitude: Substring) -> CLLocationCoordinate2D? {
        guard let lon = Double(longitude.trimmingCharacters(in: .whitespacesAndNewlines)), lon.isFinite,
              let lat = Double(latitude.trimmingCharacters(in: .whitespacesAndNewlines)), lat.isFinite else { return nil }
        let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }

    static func parsePolyline(_ text: String?) -> [CLLocationCoordinate2D] {
        guard let text, !text.isEmpty, text != "[]" else { return [] }
        if text.contains(";") {
            return text.split(separator: ";").compactMap { parseLonLat(String($0)) }
        }
        // Validate pairs together. Dropping a single malformed number shifts every later pair.
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
        return stride(from: 0, to: parts.count - 1, by: 2).compactMap { index in
            coordinate(longitude: parts[index], latitude: parts[index + 1])
        }
    }

    static func lonLatString(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.6f,%.6f", coordinate.longitude, coordinate.latitude)
    }

    static func statusOK(_ json: [String: Any]) -> Bool {
        if let status = string(json["status"]) { return status == "1" }
        if let status = json["status"] as? Int { return status == 1 }
        return false
    }

    static func serviceError(_ json: [String: Any]) -> MapDataError {
        // Gateways sometimes replace info with a human-readable message.
        // A recognized quota in either field must still stop automatic requests.
        let info = string(json["info"])
        let code = string(json["infocode"])
        if let limit = lookupLimit(info) ?? lookupLimit(code) { return limit }
        switch info ?? code {
        case "INVALID_USER_KEY":
            return .amap("高德 Key 无效，请检查是否为 Web 服务类型的 API Key。")
        case "USER_KEY_RECYCLED":
            return .amap("高德 Key 已被回收，请重新申请。")
        case "INVALID_USER_SCODE", "INVALID_USER_SIGNATURE":
            return .amap("高德数字签名校验失败。")
        case "SERVICE_NOT_AVAILABLE":
            return .amap("高德服务暂不可用。")
        default:
            return .amap("高德服务暂时无法完成请求，请稍后重试。")
        }
    }

    private static func lookupLimit(_ value: String?) -> MapDataError? {
        switch value {
        case "QUOTA_PLAN_RUN_OUT", "40000":
            return .amapRateLimited("高德服务余额已耗尽。")
        case "ABROAD_QUOTA_PLAN_RUN_OUT", "40003":
            return .amapRateLimited("高德海外服务余额已耗尽。")
        case "SERVICE_EXPIRED", "40002":
            return .amapRateLimited("高德服务已到期。")
        case "DAILY_QUERY_OVER_LIMIT", "10003":
            return .amapRateLimited("高德 Key 今日调用量已达上限。")
        case "USER_DAILY_QUERY_OVER_LIMIT", "10044":
            return .amapRateLimited("高德账号今日调用量已达上限。")
        case "ABROAD_DAILY_QUERY_OVER_LIMIT", "10029", "USER_ABROAD_DAILY_QUERY_OVER_LIMIT", "10045":
            return .amapRateLimited("高德海外服务调用量已达上限。")
        case "IP_QUERY_OVER_LIMIT", "10010":
            return .amapRateLimited("当前 IP 的高德访问量已达上限。")
        case "ACCESS_TOO_FREQUENT", "10004",
             "QPS_HAS_EXCEEDED_THE_LIMIT", "10014", "GATEWAY_TIMEOUT", "10015",
             "CQPS_HAS_EXCEEDED_THE_LIMIT", "10019",
             "CKQPS_HAS_EXCEEDED_THE_LIMIT", "10020",
             "CUQPS_HAS_EXCEEDED_THE_LIMIT", "10021":
            return .amapRateLimited("高德接口请求过于频繁，请稍后再试。")
        default:
            return nil
        }
    }
}
