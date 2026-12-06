import AVFoundation
import CoreVideo
import XCTest
@testable import ControlHand

final class CameraFeedTests: XCTestCase {
    func testSelectionUsesExactIDAndKeepsMissingChoiceUnavailable() {
        let eos = CameraChoice(id: "eos", name: "EOS Webcam Utility", isAvailable: true)
        let capture = CameraChoice(id: "active-obs-card", name: "USB Video", isAvailable: true)
        let other = CameraChoice(id: "another-card", name: "USB Video", isAvailable: true)
        let disconnected = CameraChoice(id: capture.id, name: capture.name, isAvailable: false)
        XCTAssertEqual(CameraChoice.selected(id: capture.id, in: [eos, other, capture]), capture)
        XCTAssertNil(CameraChoice.selected(id: capture.id, in: [eos, other, disconnected]))
        XCTAssertNil(CameraChoice.selected(id: capture.id, in: [eos, other]))
        XCTAssertEqual(CameraChoice.selected(id: capture.id, in: [capture]), capture)
        XCTAssertNil(CameraChoice.selected(id: nil, in: [eos, capture]))
    }

    func testUnavailableAndBusyInputsAreRefusedBeforeOpening() {
        XCTAssertEqual(CameraAdmission.issue(isConnected: true, isSuspended: false, isInUse: true), .busy)
        XCTAssertEqual(CameraAdmission.issue(isConnected: false, isSuspended: false, isInUse: false), .unavailable)
        XCTAssertEqual(CameraAdmission.issue(isConnected: true, isSuspended: true, isInUse: true), .unavailable)
        XCTAssertNil(CameraAdmission.issue(isConnected: true, isSuspended: false, isInUse: false))
    }

    func testNoFramesBlackFramesAndStaleFramesHaveDifferentStates() {
        let timeout = CameraFeed.timeout
        var feed = CameraFeed(startedAt: 0)
        XCTAssertEqual(feed.status, .waiting)
        feed.check(at: timeout)
        XCTAssertEqual(feed.status, .stalled)
        feed.receive(at: timeout + 0.2, isBlack: true)
        feed.receive(at: timeout * 2 + 0.3, isBlack: true)
        XCTAssertEqual(feed.status, .black)
        feed.receive(at: timeout * 2 + 0.4, isBlack: false)
        XCTAssertEqual(feed.status, .live)
        feed.receive(at: timeout * 2 + 0.5, isBlack: true)
        XCTAssertEqual(feed.status, .live)
        feed.check(at: timeout * 3 + 0.6)
        XCTAssertEqual(feed.status, .stalled)
    }

    @MainActor
    func testDisplaySampleKeepsDecodedPixelsAndDoesNotWaitOnCaptureClock() throws {
        let bright = try makeBuffer(color: 190)
        let black = try makeBuffer(color: 0)
        XCTAssertTrue(CameraFeed.isBlack(black))
        XCTAssertFalse(CameraFeed.isBlack(bright))

        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: bright,
                                                                     formatDescriptionOut: &format), noErr)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: 9000, timescale: 1),
                                        decodeTimeStamp: .invalid)
        var original: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: bright,
            formatDescription: try XCTUnwrap(format), sampleTiming: &timing, sampleBufferOut: &original), noErr)
        let sample = try XCTUnwrap(CameraPreviewNSView.immediateSample(try XCTUnwrap(original)))
        XCTAssertTrue(CMSampleBufferGetImageBuffer(sample) === bright)
        let attachments = try XCTUnwrap(CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[String: Any]])
        XCTAssertEqual(attachments.first?[kCMSampleAttachmentKey_DisplayImmediately as String] as? Bool, true)
        let preview = CameraPreviewNSView()
        preview.frame = CGRect(x: 0, y: 0, width: 320, height: 220)
        preview.setPreviewMirrored(true)
        preview.present(original)
        preview.present(nil)
    }

    private func makeBuffer(color: UInt8) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_32BGRA,
                                           [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixelBuffer), kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
        memset(base, Int32(color), CVPixelBufferGetDataSize(buffer))
        return buffer
    }
}
