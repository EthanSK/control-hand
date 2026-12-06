import XCTest
@testable import ControlHand

final class DeviceAndSpotifyTests: XCTestCase {
    func testSpotifyWritesOneBoundedStepAndReportsActualReadback() {
        var volume = 97
        var writes: [Int] = []
        let result = SpotifyVolume.adjust(by: 5, isCurrent: { true }, read: { volume }) { next in
            writes.append(next)
            volume = next - 1
        }
        XCTAssertEqual(result, .level(99))
        XCTAssertEqual(writes, [100])
    }

    func testSpotifyDoesNotWriteAfterReleaseOrExternalVolumeChange() {
        for changedElsewhere in [false, true] {
            var reads = 0
            let result = SpotifyVolume.adjust(by: 5, isCurrent: { changedElsewhere || reads < 2 }, read: {
                reads += 1
                return changedElsewhere && reads == 2 ? 55 : 50
            }, write: { _ in XCTFail("A stale detent wrote to Spotify") })
            XCTAssertEqual(result, .cancelled)
        }
    }
}
