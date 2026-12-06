import XCTest
@testable import ControlHand

final class VideoVolumeReplyTests: XCTestCase {
    @MainActor
    func testConfirmedReceiptMustMatchClampedLevelAndDescribePlayback() {
        let confirmed: [String: Any] = [
            "protocolVersion": 1, "state": "done", "confirmed": true,
            "previousVolumePercent": 98, "volumePercent": 100,
            "playing": true, "paused": false, "muted": true
        ]
        XCTAssertEqual(VideoVolumeBridge.outcome(confirmed, delta: 5), .level(100))
        XCTAssertEqual(VideoVolumeBridge.outcome(confirmed, delta: -5), .unconfirmed)
        XCTAssertEqual(VideoVolumeBridge.outcome(confirmed.filter { $0.key != "muted" }, delta: 5), .unconfirmed)
    }

    @MainActor
    func testRefusedAndMissingRepliesDoNotClaimAVolumeChange() {
        let noPlayer: [String: Any] = ["protocolVersion": 1, "state": "done", "reason": "no-youtube-target",
                                       "confirmed": false, "changed": false]
        XCTAssertEqual(VideoVolumeBridge.outcome(noPlayer, delta: 5), .noVideo)
        var response = noPlayer
        response["reason"] = "ambiguous-youtube-target"
        XCTAssertEqual(VideoVolumeBridge.outcome(response, delta: 5), .ambiguousVideo)
        response["changed"] = true
        XCTAssertEqual(VideoVolumeBridge.outcome(response, delta: 5), .unconfirmed)
        XCTAssertEqual(VideoVolumeBridge.outcome(nil, delta: 5), .unconfirmed)
    }
}
