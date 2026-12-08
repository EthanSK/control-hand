import ControlHandCore
import Observation
import os
import XCTest
@testable import ControlHand

@MainActor
final class MenuBarActivityTests: XCTestCase {
    func testRestingReportsDoNotNotifyTheMenuBar() {
        let activity = MenuBarActivity()
        let notifications = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = activity.hasActiveGesture
        } onChange: {
            notifications.withLock { $0 += 1 }
        }
        for _ in 0..<600 {
            activity.update(isMovingPointer: false, volumeTarget: nil)
        }
        XCTAssertFalse(activity.hasActiveGesture)
        XCTAssertEqual(notifications.withLock { $0 }, 0)
        activity.update(isMovingPointer: false, volumeTarget: .video)
        XCTAssertTrue(activity.hasActiveGesture)
        XCTAssertEqual(notifications.withLock { $0 }, 1)
    }

    func testBothVolumeTargetsAndPointerKeepTheSameActiveIcon() {
        let activity = MenuBarActivity()
        activity.update(isMovingPointer: false, volumeTarget: .video)
        let notifications = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = activity.hasActiveGesture
        } onChange: {
            notifications.withLock { $0 += 1 }
        }
        activity.update(isMovingPointer: false, volumeTarget: .spotify)
        activity.update(isMovingPointer: true, volumeTarget: nil)
        XCTAssertTrue(activity.hasActiveGesture)
        XCTAssertEqual(notifications.withLock { $0 }, 0)
        activity.update(isMovingPointer: false, volumeTarget: nil)
        XCTAssertFalse(activity.hasActiveGesture)
        XCTAssertEqual(notifications.withLock { $0 }, 1)
    }
}
