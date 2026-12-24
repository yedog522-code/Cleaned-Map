import CoreLocation
import Foundation

/// WGS-84 ↔ GCJ-02 转换。
///
/// Core Location 返回 WGS-84。高德 Web 服务在中国境内使用 GCJ-02。
/// MapKit 在中国设备上显示 GCJ-02 底图，系统蓝点由 MapKit 自行校正。
/// 仅在中国大陆范围内施加偏移，海外坐标保持不变。同一坐标只转换一次。
enum CoordinateTransform {
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323

    static func isInChina(_ coordinate: CLLocationCoordinate2D) -> Bool {
        guard CLLocationCoordinate2DIsValid(coordinate) else { return false }
        let lon = coordinate.longitude
        let lat = coordinate.latitude
        return lon >= 72.004 && lon <= 137.8347 && lat >= 0.8293 && lat <= 55.8271
    }

    static func wgs84ToGcj02(_ coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        guard CLLocationCoordinate2DIsValid(coordinate), isInChina(coordinate) else { return coordinate }
        let d = delta(lat: coordinate.latitude, lon: coordinate.longitude)
        return CLLocationCoordinate2D(latitude: coordinate.latitude + d.lat, longitude: coordinate.longitude + d.lon)
    }

    static func gcj02ToWgs84(_ coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        guard CLLocationCoordinate2DIsValid(coordinate), isInChina(coordinate) else { return coordinate }
        var wgs = coordinate
        for _ in 0..<4 {
            let gcj = wgs84ToGcj02(wgs)
            wgs.latitude += coordinate.latitude - gcj.latitude
            wgs.longitude += coordinate.longitude - gcj.longitude
        }
        return wgs
    }

    static func gcj02ToWgs84(_ point: GeoPoint) -> GeoPoint {
        GeoPoint(gcj02ToWgs84(point.coordinate))
    }

    static func wgs84ToGcj02(_ point: GeoPoint) -> GeoPoint {
        GeoPoint(wgs84ToGcj02(point.coordinate))
    }

    private static func delta(lat: Double, lon: Double) -> (lat: Double, lon: Double) {
        var dLat = transformLat(lon - 105.0, lat - 35.0)
        var dLon = transformLon(lon - 105.0, lat - 35.0)
        let radLat = lat / 180.0 * .pi
        var magic = sin(radLat)
        magic = 1 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * .pi)
        dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * .pi)
        return (dLat, dLon)
    }

    private static func transformLat(_ x: Double, _ y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * .pi) + 40.0 * sin(y / 3.0 * .pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * .pi) + 320 * sin(y * .pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLon(_ x: Double, _ y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * .pi) + 40.0 * sin(x / 3.0 * .pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * .pi) + 300.0 * sin(x / 30.0 * .pi)) * 2.0 / 3.0
        return ret
    }
}
