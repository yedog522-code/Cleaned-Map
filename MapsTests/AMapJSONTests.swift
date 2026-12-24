import XCTest
@testable import Maps

final class AMapJSONTests: XCTestCase {
    func testEmptyArrayIsTreatedAsMissingString() {
        XCTAssertNil(AMapJSON.string([] as [Any]))
        XCTAssertNil(AMapJSON.string("[]"))
        XCTAssertNil(AMapJSON.string(""))
        XCTAssertNil(AMapJSON.string(NSNull()))
        XCTAssertEqual(AMapJSON.string("  杭州  "), "杭州")
        XCTAssertEqual(AMapJSON.string(12), "12")
    }

    func testDoubleAcceptsStringNumberAndEmptyArray() {
        XCTAssertEqual(AMapJSON.double("3.5"), 3.5)
        XCTAssertEqual(AMapJSON.double(8), 8)
        XCTAssertNil(AMapJSON.double([] as [Any]))
        XCTAssertNil(AMapJSON.double("[]"))
        XCTAssertNil(AMapJSON.double(NSNull()))
    }

    func testDictionariesAcceptObjectArrayAndEmptyQuirks() {
        XCTAssertEqual(AMapJSON.dictionaries([] as [Any]).count, 0)
        XCTAssertEqual(AMapJSON.dictionaries("[]").count, 0)
        XCTAssertEqual(AMapJSON.dictionaries(["name": "西湖"]).count, 1)
        let mixed: [Any] = [["id": "1"], NSNull(), "skip"]
        XCTAssertEqual(AMapJSON.dictionaries(mixed).count, 1)
    }

    func testPolylineParsingSkipsInvalidPairs() {
        let points = AMapJSON.parsePolyline("120.15,30.28;120.16,30.29")
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[0].longitude, 120.15, accuracy: 0.000001)
        XCTAssertEqual(points[0].latitude, 30.28, accuracy: 0.000001)
        XCTAssertTrue(AMapJSON.parsePolyline("[]").isEmpty)
        XCTAssertNil(AMapJSON.parseLonLat("[]"))
    }

    func testStatusAcceptsStringOrInt() {
        XCTAssertTrue(AMapJSON.statusOK(["status": "1"]))
        XCTAssertTrue(AMapJSON.statusOK(["status": 1]))
        XCTAssertFalse(AMapJSON.statusOK(["status": [] as [Any]]))
        XCTAssertFalse(AMapJSON.statusOK(["status": "0"]))
    }
}
