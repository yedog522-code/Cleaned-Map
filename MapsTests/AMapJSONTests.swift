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

    func testUnsafeMeasurementsAreRejectedBeforeIntegerConversion() {
        let invalid: [Any] = ["NaN", "inf", "1e100", "-5", true, Double.infinity, Double(Int.max), ["-inf"]]
        for item in invalid { XCTAssertNil(AMapJSON.double(item)) }
        XCTAssertEqual(AMapJSON.double([" 12.5 "]), 12.5)
        XCTAssertEqual(AMapJSON.double(0), 0)
        XCTAssertEqual(AMapJSON.double(1), 1)
    }

    func testInvalidCoordinateDoesNotShiftFollowingPairs() {
        let points = AMapJSON.parsePolyline("120.1,30.1,bad,30.2,120.3,30.3,120.4,,120.5,30.5,120.6")
        XCTAssertEqual(points.map(\.longitude), [120.1, 120.3, 120.5])
        XCTAssertEqual(points.map(\.latitude), [30.1, 30.3, 30.5])
        XCTAssertNil(AMapJSON.parseLonLat("120,,30"))
        XCTAssertNil(AMapJSON.parseLonLat("NaN,30"))
        XCTAssertNil(AMapJSON.parseLonLat("120,100"))
    }

    func testStatusAcceptsStringOrInt() {
        XCTAssertTrue(AMapJSON.statusOK(["status": "1"]))
        XCTAssertTrue(AMapJSON.statusOK(["status": 1]))
        XCTAssertFalse(AMapJSON.statusOK(["status": [] as [Any]]))
        XCTAssertFalse(AMapJSON.statusOK(["status": "0"]))
    }

    func testQuotaErrorsPauseLookupsByNameOrCode() {
        let limits = [
            (10003, "DAILY_QUERY_OVER_LIMIT"),
            (10004, "ACCESS_TOO_FREQUENT"),
            (10010, "IP_QUERY_OVER_LIMIT"),
            (10014, "QPS_HAS_EXCEEDED_THE_LIMIT"),
            (10015, "GATEWAY_TIMEOUT"),
            (10019, "CQPS_HAS_EXCEEDED_THE_LIMIT"),
            (10020, "CKQPS_HAS_EXCEEDED_THE_LIMIT"),
            (10021, "CUQPS_HAS_EXCEEDED_THE_LIMIT"),
            (10029, "ABROAD_DAILY_QUERY_OVER_LIMIT"),
            (10044, "USER_DAILY_QUERY_OVER_LIMIT"),
            (10045, "USER_ABROAD_DAILY_QUERY_OVER_LIMIT"),
            (40000, "QUOTA_PLAN_RUN_OUT"),
            (40002, "SERVICE_EXPIRED"),
            (40003, "ABROAD_QUOTA_PLAN_RUN_OUT")
        ]
        for (code, info) in limits {
            let responses: [[String: Any]] = [
                ["info": info], ["infocode": String(code)], ["info": [], "infocode": code],
                ["info": "服务受限", "infocode": code]
            ]
            for response in responses {
                let error = AMapJSON.serviceError(response)
                guard case .amapRateLimited = error else {
                    XCTFail("Expected a quota error for \(response)")
                    continue
                }
                XCTAssertTrue(MapDataError.shouldPauseLookups(error), info)
            }
        }
    }

    func testOrdinaryServiceErrorsStillAllowFallback() {
        for info in ["INVALID_USER_KEY", "INVALID_PARAMS", "SERVER_IS_BUSY", "OVER_DIRECTION_RANGE", "UNKNOWN_LIMIT"] {
            XCTAssertFalse(MapDataError.shouldPauseLookups(AMapJSON.serviceError(["info": info])), info)
        }
        XCTAssertFalse(MapDataError.shouldPauseLookups(AMapJSON.serviceError(["infocode": "10016"])))
    }
}
