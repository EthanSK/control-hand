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
                                 isDockCamera: false, isCameraReady: true, stopsWhenUndocked: true))
        XCTAssertNil(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: false, stopsWhenUndocked: true))
        XCTAssertEqual(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                    isDockCamera: false, isCameraReady: true, stopsWhenUndocked: true), .start)
        XCTAssertNil(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: true, stopsWhenUndocked: true))
    }

    func testUnplugStopsOnlyADockStartedCameraAndRearmsTheNextConnection() {
        var dock = DockCameraAutomation(isPaused: false)
        XCTAssertNil(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: true,
                                 isDockCamera: false, isCameraReady: false, stopsWhenUndocked: true))
        XCTAssertNil(dock.update(isDocked: false, isSessionAvailable: true, isCameraRunning: true,
                                 isDockCamera: false, isCameraReady: false, stopsWhenUndocked: true))
        XCTAssertEqual(dock.update(isDocked: false, isSessionAvailable: true, isCameraRunning: true,
                                    isDockCamera: true, isCameraReady: false, stopsWhenUndocked: true), .stop)
        XCTAssertEqual(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                    isDockCamera: false, isCameraReady: true, stopsWhenUndocked: true), .start)
    }

    func testManualStopPersistsAndOnlyAConfirmedDisconnectRearmsIt() throws {
        let suite = "ControlHandTests.dock.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = DockCameraPreferences(defaults: defaults)
        XCTAssertEqual(preferences.trigger, DockTrigger.off)
        XCTAssertFalse(preferences.isPaused)
        XCTAssertTrue(preferences.stopsCameraWhenUndocked)
        preferences.trigger = "desk"
        preferences.displayName = "Desk display"
        preferences.isPaused = true
        preferences.stopsCameraWhenUndocked = false

        let reloaded = DockCameraPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(reloaded.trigger, "desk")
        XCTAssertEqual(reloaded.displayName, "Desk display")
        XCTAssertFalse(reloaded.stopsCameraWhenUndocked)
        var dock = DockCameraAutomation(isPaused: reloaded.isPaused)
        XCTAssertNil(dock.update(isDocked: nil, isSessionAvailable: true, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: true, stopsWhenUndocked: true))
        XCTAssertNil(dock.update(isDocked: false, isSessionAvailable: false, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: true, stopsWhenUndocked: true))
        XCTAssertTrue(dock.isPaused)
        XCTAssertNil(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: true, stopsWhenUndocked: true))
        XCTAssertNil(dock.update(isDocked: false, isSessionAvailable: true, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: true, stopsWhenUndocked: true))
        XCTAssertFalse(dock.isPaused)
        XCTAssertEqual(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                    isDockCamera: false, isCameraReady: true, stopsWhenUndocked: true), .start)
    }

    func testSimulatorUsesTheConfiguredStartAndStopRules() {
        var simulation = DockCameraSimulation()
        XCTAssertEqual(simulation.send(isDocked: true, trigger: DockTrigger.off, stopsWhenUndocked: true), .staysOff)
        XCTAssertEqual(simulation.send(isDocked: true, trigger: "desk", stopsWhenUndocked: true), .starts)
        XCTAssertEqual(simulation.send(isDocked: true, trigger: "desk", stopsWhenUndocked: true), .staysOn)
        XCTAssertEqual(simulation.send(isDocked: false, trigger: "desk", stopsWhenUndocked: true), .stops)
        XCTAssertEqual(simulation.send(isDocked: false, trigger: "desk", stopsWhenUndocked: true), .staysOff)
        XCTAssertEqual(simulation.send(isDocked: true, trigger: DockTrigger.anyDisplay, stopsWhenUndocked: false), .starts)
        XCTAssertEqual(simulation.send(isDocked: false, trigger: DockTrigger.anyDisplay, stopsWhenUndocked: false), .staysOn)
        XCTAssertEqual(simulation.send(isDocked: true, trigger: DockTrigger.anyDisplay, stopsWhenUndocked: false), .staysOn)
        XCTAssertEqual(simulation.send(isDocked: false, trigger: DockTrigger.anyDisplay, stopsWhenUndocked: true), .stops)
    }

    func testSuspendedSessionCannotStartAndCameraReconnectCanRetry() {
        var dock = DockCameraAutomation(isPaused: false)
        XCTAssertNil(dock.update(isDocked: true, isSessionAvailable: false, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: true, stopsWhenUndocked: true))
        XCTAssertEqual(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                    isDockCamera: false, isCameraReady: true, stopsWhenUndocked: true), .start)
        dock.cameraDisconnected()
        XCTAssertNil(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                 isDockCamera: false, isCameraReady: false, stopsWhenUndocked: true))
        XCTAssertEqual(dock.update(isDocked: true, isSessionAvailable: true, isCameraRunning: false,
                                    isDockCamera: false, isCameraReady: true, stopsWhenUndocked: true), .start)
    }
}
