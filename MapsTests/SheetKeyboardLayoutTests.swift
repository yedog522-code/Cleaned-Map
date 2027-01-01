import XCTest
@testable import Maps

final class SheetKeyboardLayoutTests: XCTestCase {
    func testHiddenOrUndockedKeyboardHasNoOverlap() {
        XCTAssertEqual(SheetKeyboardLayout.overlap(keyboardMinY: 844, windowMaxY: 844), 0)
        XCTAssertEqual(SheetKeyboardLayout.overlap(keyboardMinY: 900, windowMaxY: 844), 0)
        XCTAssertEqual(SheetKeyboardLayout.overlap(keyboardMinY: 843.4, windowMaxY: 844), 0)
    }

    func testDockedKeyboardOverlapUsesWindowBottom() {
        XCTAssertEqual(SheetKeyboardLayout.overlap(keyboardMinY: 508, windowMaxY: 844), 336)
        XCTAssertEqual(SheetKeyboardLayout.overlap(keyboardMinY: 560, windowMaxY: 912), 352)
    }

    func testRemainingOverlapIsZeroWhenContainerAlreadyClearsKeyboard() {
        // Liquid Glass on iOS 27: SwiftUI already lifts the sheet with the keyboard safe area.
        XCTAssertEqual(
            SheetKeyboardLayout.remainingOverlap(keyboardMinY: 508, containerMaxY: 508),
            0
        )
        XCTAssertEqual(
            SheetKeyboardLayout.remainingOverlap(keyboardMinY: 508, containerMaxY: 500),
            0
        )
    }

    func testRemainingOverlapIsFullKeyboardWhenContainerReachesWindowBottom() {
        // Classic style ignores the bottom safe area, so the container still sits under the keyboard.
        XCTAssertEqual(
            SheetKeyboardLayout.remainingOverlap(keyboardMinY: 508, containerMaxY: 844),
            336
        )
    }

    func testUnmeasuredContainerFallsBackToFullKeyboardOverlap() {
        XCTAssertEqual(
            SheetKeyboardLayout.remainingOverlap(
                keyboardMinY: 508,
                containerMaxY: 0,
                fallbackOverlap: 336
            ),
            336
        )
    }

    func testRemainingOverlapSubtractsHomeIndicatorWhenContainerStopsAboveIt() {
        // Liquid Glass keeps the home-indicator inset, so only the part above that inset remains.
        XCTAssertEqual(
            SheetKeyboardLayout.remainingOverlap(keyboardMinY: 508, containerMaxY: 810),
            302
        )
    }

    func testAvailableHeightUsesOnlyRemainingOverlap() {
        XCTAssertEqual(
            SheetKeyboardLayout.availableHeight(containerHeight: 810, remainingOverlap: 302),
            508
        )
        XCTAssertEqual(
            SheetKeyboardLayout.availableHeight(containerHeight: 508, remainingOverlap: 0),
            508
        )
        XCTAssertEqual(
            SheetKeyboardLayout.availableHeight(containerHeight: 200, remainingOverlap: 180),
            SheetKeyboardLayout.minimumAvailableHeight
        )
    }

    func testDoubleCountingKeyboardWouldClipSearchHomeContent() {
        let windowHeight: CGFloat = 844
        let keyboardMinY: CGFloat = 508
        let liquidGlassContainerMaxY = keyboardMinY
        let alreadyAvoidedHeight = liquidGlassContainerMaxY - 59
        let overlap = SheetKeyboardLayout.overlap(keyboardMinY: keyboardMinY, windowMaxY: windowHeight)
        let remaining = SheetKeyboardLayout.remainingOverlap(
            keyboardMinY: keyboardMinY,
            containerMaxY: liquidGlassContainerMaxY
        )

        let buggyAvailable = SheetKeyboardLayout.availableHeight(
            containerHeight: alreadyAvoidedHeight,
            remainingOverlap: overlap
        )
        let fixedAvailable = SheetKeyboardLayout.availableHeight(
            containerHeight: alreadyAvoidedHeight,
            remainingOverlap: remaining
        )
        let buggyLarge = SheetKeyboardLayout.detentHeights(in: buggyAvailable, liquidGlass: true).large
        let fixedLarge = SheetKeyboardLayout.detentHeights(in: fixedAvailable, liquidGlass: true).large

        XCTAssertEqual(remaining, 0)
        XCTAssertGreaterThan(fixedAvailable, buggyAvailable)
        XCTAssertGreaterThan(fixedLarge, 400)
        XCTAssertLessThan(buggyLarge, 160)
    }

    func testClosedKeyboardKeepsExistingDetentFractions() {
        let liquid = SheetKeyboardLayout.detentHeights(in: 800, liquidGlass: true)
        XCTAssertEqual(liquid.collapsed, 98)
        XCTAssertEqual(liquid.medium, 384)
        XCTAssertEqual(liquid.large, 720)

        let classic = SheetKeyboardLayout.detentHeights(in: 800, liquidGlass: false)
        XCTAssertEqual(classic.collapsed, 118)
        XCTAssertEqual(classic.medium, 384)
        XCTAssertEqual(classic.large, 736)

        let capped = SheetKeyboardLayout.detentHeights(in: 1_000, liquidGlass: true)
        XCTAssertEqual(capped.medium, 430)
    }
}
