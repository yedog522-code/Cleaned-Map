import XCTest
#if os(iOS)
import SwiftUI
import UIKit
#endif
@testable import Maps

final class SettingsBuildTests: XCTestCase {
    @MainActor
    func testKeyRestoreDoesNotBlockMainThreadAndSharesResult() async {
        let settings = SettingsStore(keychainAccount: nil)
        settings.restoreAMapKey { Thread.isMainThread ? "wrong-thread" : "fixture" }
        XCTAssertTrue(settings.isRestoringAMapKey)
        XCTAssertTrue(settings.amapWebKey.isEmpty)
        await settings.waitForAMapKey()
        XCTAssertEqual(settings.amapWebKey, "fixture")
        XCTAssertFalse(settings.isRestoringAMapKey)
    }

    @MainActor
    func testLateKeyRestoreCannotUndoSaveOrRemoval() async {
        let settings = SettingsStore(keychainAccount: nil)
        for newValue in ["new-value", ""] {
            let restore = settings.restoreAMapKey { "old-value" }
            settings.setAMapKey(newValue)
            await restore.value
            XCTAssertEqual(settings.amapWebKey, newValue)
            XCTAssertFalse(settings.isRestoringAMapKey)
        }
    }

    func testReadsSixCharactersIncludingLeadingZeroAndLocalChanges() throws {
        let data = Data(#"{"revision":"0f3ad7","hasLocalChanges":true}"#.utf8)
        let build = try XCTUnwrap(AppBuildRevision.decode(data))
        XCTAssertEqual(build.revision, "0f3ad7")
        XCTAssertTrue(build.hasLocalChanges)
    }

    func testMissingOrMalformedRevisionUsesLocalBuildFallback() {
        XCTAssertNil(AppBuildRevision.decode(Data("{}".utf8)))
        for value in ["", "abcde", "abcdef0", "g12345", "abc def", "ab😄"] {
            let json = #"{"revision":"\#(value)","hasLocalChanges":false}"#
            XCTAssertNil(AppBuildRevision.decode(Data(json.utf8)))
        }
    }

    #if os(iOS)
    func testAppIncludesRevisionResourceEvenWhenExportedWithoutGit() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "MapsGitRevision", withExtension: "json"))
        let data = try Data(contentsOf: url)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        if object.isEmpty {
            XCTAssertNil(AppBuildRevision.current)
        } else {
            let revision = try XCTUnwrap(AppBuildRevision.current)
            XCTAssertEqual(revision.revision, object["revision"] as? String)
            XCTAssertEqual(revision.hasLocalChanges, object["hasLocalChanges"] as? Bool)
        }
    }

    @MainActor
    func testSettingsHeaderAdaptsToLargerTextInBothStyles() {
        let build = AppBuildRevision(revision: "012abc", hasLocalChanges: true)
        for style in UIStyle.allCases {
            func measure(_ width: CGFloat, _ size: DynamicTypeSize) -> CGSize {
                let header = SettingsAppHeader(build: build)
                    .environment(\.mapsUIStyle, style)
                    .environment(\.dynamicTypeSize, size)
                return UIHostingController(rootView: header)
                    .sizeThatFits(in: CGSize(width: width, height: 800))
            }
            let regular = measure(336, .large)
            let large = measure(252, .accessibility2)
            XCTAssertLessThanOrEqual(regular.width, 337)
            XCTAssertLessThanOrEqual(large.width, 253)
            XCTAssertGreaterThan(large.height, regular.height)
            XCTAssertLessThanOrEqual(measure(240, .accessibility5).width, 241)
        }
    }
    #endif
}
