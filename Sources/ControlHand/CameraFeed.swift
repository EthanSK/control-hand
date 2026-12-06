import AVFoundation
import CoreVideo
import Foundation

struct CameraChoice: Equatable, Identifiable {
    let id: String
    let name: String
    let isAvailable: Bool

    static func selected(id: String?, in choices: [Self]) -> Self? {
        guard let id else { return nil }
        return choices.first { $0.id == id && $0.isAvailable }
    }
}

enum CameraAdmission: Error, Equatable {
    case unavailable
    case busy

    static func issue(isConnected: Bool, isSuspended: Bool, isInUse: Bool) -> Self? {
        guard isConnected, !isSuspended else { return .unavailable }
        return isInUse ? .busy : nil
    }

    func message(camera: String) -> String {
        switch self {
        case .unavailable: return "\(camera) is unavailable. Reconnect it or choose another camera."
        case .busy: return "\(camera) is in use by another app. Choose another camera."
        }
    }
}

struct CameraFeed {
    enum Status: Equatable {
        case waiting, live, black, stalled
    }

    private(set) var status: Status = .waiting
    private(set) var lastFrameAt: TimeInterval
    private var firstBlackAt: TimeInterval?
    static let timeout: TimeInterval = 3

    init(startedAt time: TimeInterval) { lastFrameAt = time }

    mutating func receive(at time: TimeInterval, isBlack: Bool) {
        lastFrameAt = time
        if isBlack {
            if firstBlackAt == nil { firstBlackAt = time }
            if let firstBlackAt, time - firstBlackAt >= Self.timeout { status = .black }
        } else {
            firstBlackAt = nil
            status = .live
        }
    }

    mutating func check(at time: TimeInterval) {
        if time - lastFrameAt >= Self.timeout {
            firstBlackAt = nil
            status = .stalled
        }
    }

    // Inspect a few pixels in the decoded frame to identify solid black, without
    // retaining or logging image data. Dark scenes with visible detail still pass. — GPT-6.2 Sol
    static func isBlack(_ buffer: CVPixelBuffer) -> Bool {
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let fullRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        let videoRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let bgra = format == kCVPixelFormatType_32BGRA
        guard fullRange || videoRange || bgra, CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else {
            return false
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = bgra ? CVPixelBufferGetBaseAddress(buffer) : CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else {
            return false
        }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard width >= 8, height >= 8 else { return false }
        let stride = bgra ? CVPixelBufferGetBytesPerRow(buffer) : CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        let blackLevel: UInt8 = videoRange ? 20 : 5
        for row in 0..<8 {
            for column in 0..<8 {
                let x = (2 * column + 1) * width / 16
                let y = (2 * row + 1) * height / 16
                let index = y * stride + x * (bgra ? 4 : 1)
                if pixels[index] > blackLevel { return false }
                if bgra, max(pixels[index + 1], pixels[index + 2]) > blackLevel { return false }
            }
        }
        return true
    }
}

struct CameraFrame {
    let sampleBuffer: CMSampleBuffer
    let receivedAt: TimeInterval
    let isBlack: Bool
}
