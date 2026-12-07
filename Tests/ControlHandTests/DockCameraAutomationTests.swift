import XCTest
@testable import ControlHand

final class DockCameraAutomationTests: XCTestCase {
    func testTriggerMatchesTheConfiguredDisplayByID() {
        let desk = DockDisplay(id: "desk", name: "Monitor")
        let other = DockDisplay(id: "other", name: "Monitor")
        XCTAssertEqual(DockTrigger.matches(DockTrigger.off, displays: [desk]), false)
        XCTAssertEqual(DockTrigger.matches(DockTrigger.anyDisplay, displays: []), false)
        XCTAssertEqual(DockTrigger.matches(DockTrigger.anyDisplay, displays: [other]), true)
        XCTAssertEqual(DockTrigger.matches(desk.id, displays: [other]), false)
        XCTAssertEqual(DockTrigger.matches(desk.id, displays: [desk, other]), true)
        XCTAssertNil(DockTrigger.matches(desk.id, displays: nil))
    }

    func testWaitsForTheSelectedCameraAndStartsOnlyOncePerConnection() {
        var dock = DockCameraAutomation(isPaused: false)
        XCTAssertNil(dock.update(isDocked: false, isSessionAvailable: true, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: true))
        XCTAssertNil(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: false))
        XCTAssertEqual(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                    isDockCamera: false, isCameraReady: true), .start)
        XCTAssertNil(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: true))
    }

    func testUnplugStopsOnlyADockStartedCameraAndRearmsTheNextConnection() {
        var dock = DockCameraAutomation(isPaused: false)
        XCTAssertNil(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: true,
                                 isDockCamera: false, isCameraReady: false))
        XCTAssertNil(dock.update(isDocked: false, isSessionAvailable: true, isCameraRunning: true,
                                 isDockCamera: false, isCameraReady: false))
        XCTAssertEqual(dock.update(isDocked: false, isSessionAvailable: true, isCameraRunning: true,
                                    isDockCamera: true, isCameraReady: false), .stop)
        XCTAssertEqual(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                    isDockCamera: false, isCameraReady: true), .start)
    }

    func testManualStopPersistsAndOnlyAConfirmedDisconnectRearmsIt() throws {
        let suite = "ControlHandTests.dock.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = DockCameraPreferences(defaults: defaults)
        XCTAssertEqual(preferences.trigger, DockTrigger.off)
        XCTAssertFalse(preferences.isPaused)
        preferences.trigger = "desk"
        preferences.displayName = "Desk display"
        preferences.isPaused = true

        let reloaded = DockCameraPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(reloaded.trigger, "desk")
        XCTAssertEqual(reloaded.displayName, "Desk display")
        var dock = DockCameraAutomation(isPaused: reloaded.isPaused)
        XCTAssertNil(dock.update(isDocked: nil, isSessionAvailable: true, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: true))
        XCTAssertNil(dock.update(isDocked: false, isSessionAvailable: false, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: true))
        XCTAssertTrue(dock.isPaused)
        XCTAssertNil(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: true))
        XCTAssertNil(dock.update(isDocked: false, isSessionAvailable: true, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: true))
        XCTAssertFalse(dock.isPaused)
        XCTAssertEqual(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                    isDockCamera: false, isCameraReady: true), .start)
    }

    func testSuspendedSessionCannotStartAndCameraReconnectCanRetry() {
        var dock = DockCameraAutomation(isPaused: false)
        XCTAssertNil(dock.update(isDocked: true, isSessionAvailable: false, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: true))
        XCTAssertEqual(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                    isDockCamera: false, isCameraReady: true), .start)
        dock.cameraDisconnected()
        XCTAssertNil(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: false))
        XCTAssertEqual(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                    isDockCamera: false, isCameraReady: true), .start)
    }
}
