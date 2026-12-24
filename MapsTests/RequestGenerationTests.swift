import XCTest
@testable import Maps

final class RequestGenerationTests: XCTestCase {
    func testBumpInvalidatesPreviousToken() {
        var generation = RequestGeneration()
        let first = generation.bump()
        XCTAssertTrue(generation.isCurrent(first))
        let second = generation.bump()
        XCTAssertFalse(generation.isCurrent(first))
        XCTAssertTrue(generation.isCurrent(second))
    }
}
