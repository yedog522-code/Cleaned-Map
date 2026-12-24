import CoreLocation
import XCTest
@testable import Maps

final class CoordinateTransformTests: XCTestCase {
    func testOverseasCoordinatesAreUnchanged() {
        let cupertino = CLLocationCoordinate2D(latitude: 37.3349, longitude: -122.0090)
        let wgs = CoordinateTransform.wgs84ToGcj02(cupertino)
        let back = CoordinateTransform.gcj02ToWgs84(cupertino)
        XCTAssertEqual(wgs.latitude, cupertino.latitude, accuracy: 0.0000001)
        XCTAssertEqual(wgs.longitude, cupertino.longitude, accuracy: 0.0000001)
        XCTAssertEqual(back.latitude, cupertino.latitude, accuracy: 0.0000001)
        XCTAssertEqual(back.longitude, cupertino.longitude, accuracy: 0.0000001)
    }

    func testChinaCoordinatesAreOffsetAndRoundTrip() {
        let shanghai = CLLocationCoordinate2D(latitude: 31.230416, longitude: 121.473701)
        XCTAssertTrue(CoordinateTransform.isInChina(shanghai))
        let gcj = CoordinateTransform.wgs84ToGcj02(shanghai)
        XCTAssertNotEqual(gcj.latitude, shanghai.latitude, accuracy: 0.00001)
        XCTAssertNotEqual(gcj.longitude, shanghai.longitude, accuracy: 0.00001)

        let recovered = CoordinateTransform.gcj02ToWgs84(gcj)
        XCTAssertEqual(recovered.latitude, shanghai.latitude, accuracy: 0.00002)
        XCTAssertEqual(recovered.longitude, shanghai.longitude, accuracy: 0.00002)
    }

    func testInvalidCoordinateIsNotTreatedAsChina() {
        let invalid = kCLLocationCoordinate2DInvalid
        XCTAssertFalse(CoordinateTransform.isInChina(invalid))
        let converted = CoordinateTransform.wgs84ToGcj02(invalid)
        XCTAssertEqual(converted.latitude, invalid.latitude)
        XCTAssertEqual(converted.longitude, invalid.longitude)
    }
}
