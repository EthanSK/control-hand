import AVFoundation
import AppKit
import ControlHandCore
import SwiftUI

/// The live, mirrored camera preview with the fingertip overlay on top. — Claude Opus 5.5
struct CameraPreview: NSViewRepresentable {
    let frame: CameraFrame?
    let overlay: HandOverlay?
    let volumeOverlay: VolumeHandOverlay?
    let isMirrored: Bool

    func makeNSView(context: Context) -> CameraPreviewNSView {
        CameraPreviewNSView()
    }

    func updateNSView(_ view: CameraPreviewNSView, context: Context) {
        view.setPreviewMirrored(isMirrored)
        view.present(frame?.sampleBuffer)
        view.overlay = overlay
        if let frame, let volumeOverlay, volumeOverlay.canDraw(onFrameReceivedAt: frame.receivedAt) {
            view.volumeOverlay = volumeOverlay
        } else {
            view.volumeOverlay = nil
        }
    }
}

/// Hosts the capture preview layer and a shape layer for the hand overlay. — Claude Opus 5.5
final class CameraPreviewNSView: NSView {
    var overlay: HandOverlay? {
        didSet { redrawOverlay() }
    }

    var volumeOverlay: VolumeHandOverlay? {
        didSet { if oldValue != volumeOverlay { redrawVolumeOverlay() } }
    }

    private let previewLayer = AVSampleBufferDisplayLayer()
    private var lastFrame: CMSampleBuffer?
    private var isMirrored = false
    private let overlayLayer = CAShapeLayer()
    private let detectedPalmsLayer = CAShapeLayer()
    private let engagedPalmsLayer = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        // Layer-hosting view: its root layer keeps CoreAnimation's default bottom-left origin,
        // which matches view space's upward y.
        layer = CALayer()
        wantsLayer = true
        previewLayer.videoGravity = .resizeAspect
        overlayLayer.lineWidth = 3
        overlayLayer.lineCap = .round
        layer?.addSublayer(previewLayer)
        layer?.addSublayer(overlayLayer)
        configurePalmLayer(detectedPalmsLayer, color: .systemCyan, width: 2, dashed: true)
        configurePalmLayer(engagedPalmsLayer, color: .systemGreen, width: 3.5, dashed: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        previewLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        overlayLayer.frame = bounds
        detectedPalmsLayer.frame = bounds
        engagedPalmsLayer.frame = bounds
        CATransaction.commit()
        redrawOverlay()
        redrawVolumeOverlay()
    }

    func setPreviewMirrored(_ mirrored: Bool) {
        guard mirrored != isMirrored else { return }
        isMirrored = mirrored
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.transform = CATransform3DMakeScale(mirrored ? -1 : 1, 1, 1)
        CATransaction.commit()
        redrawOverlay()
        redrawVolumeOverlay()
    }

    // The preview displays the same decoded frames that reach Vision. Immediate presentation
    // makes it independent of the capture device's clock and of preview-session connections. — GPT-6.2 Sol
    func present(_ sample: CMSampleBuffer?) {
        let renderer = previewLayer.sampleBufferRenderer
        guard let sample else {
            if lastFrame != nil { renderer.flush(removingDisplayedImage: true, completionHandler: nil) }
            lastFrame = nil
            return
        }
        guard sample !== lastFrame else { return }
        if renderer.status == .failed {
            renderer.flush(removingDisplayedImage: true, completionHandler: nil)
        }
        guard renderer.isReadyForMoreMediaData,
              let displaySample = Self.immediateSample(sample) else { return }
        lastFrame = sample
        renderer.enqueue(displaySample)
    }

    static func immediateSample(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        var copy: CMSampleBuffer?
        guard CMSampleBufferCreateCopy(allocator: kCFAllocatorDefault, sampleBuffer: sample,
                                       sampleBufferOut: &copy) == noErr,
              let copy, let attachments = CMSampleBufferGetSampleAttachmentsArray(copy, createIfNecessary: true),
              CFArrayGetCount(attachments) > 0 else { return nil }
        let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
        CFDictionarySetValue(dictionary, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                             Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        return copy
    }

    private func redrawOverlay() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let overlay, overlay.frameAspectRatio > 0 else {
            overlayLayer.path = nil
            return
        }
        func place(_ point: CGPoint) -> CGPoint { project(point, aspectRatio: overlay.frameAspectRatio) }
        func dot(_ center: CGPoint, radius: CGFloat) -> CGRect {
            CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        }
        let thumb = place(overlay.thumbTip)
        let index = place(overlay.indexTip)
        let path = CGMutablePath()
        path.move(to: thumb)
        path.addLine(to: index)
        path.addEllipse(in: dot(thumb, radius: 7))
        path.addEllipse(in: dot(index, radius: 7))
        path.addEllipse(in: dot(place(overlay.palmCenter), radius: 4))
        overlayLayer.path = path

        let color = overlay.phase.overlayColor
        overlayLayer.strokeColor = color.cgColor
        overlayLayer.fillColor = color.withAlphaComponent(0.6).cgColor
    }
    private func redrawVolumeOverlay() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let volumeOverlay, volumeOverlay.frameAspectRatio > 0 else {
            detectedPalmsLayer.path = nil
            engagedPalmsLayer.path = nil
            return
        }
        let paths = volumeOverlay.paths { project($0, aspectRatio: volumeOverlay.frameAspectRatio) }
        detectedPalmsLayer.path = paths.detected.isEmpty ? nil : paths.detected
        engagedPalmsLayer.path = paths.engaged.isEmpty ? nil : paths.engaged
    }

    private func configurePalmLayer(_ shape: CAShapeLayer, color: NSColor, width: CGFloat, dashed: Bool) {
        shape.fillColor = nil
        shape.strokeColor = color.cgColor
        shape.lineCap = .round
        shape.lineJoin = .round
        shape.lineWidth = width
        shape.lineDashPattern = dashed ? [5, 3] : nil
        shape.shadowColor = NSColor.black.cgColor
        shape.shadowRadius = 2
        shape.shadowOpacity = 0.8
        shape.shadowOffset = .zero
        layer?.addSublayer(shape)
    }

    private func project(_ point: CGPoint, aspectRatio: Double) -> CGPoint {
        let videoRect = AVMakeRect(aspectRatio: CGSize(width: aspectRatio, height: 1), insideRect: bounds)
        let normalizedX = point.x / aspectRatio
        let visibleX = isMirrored ? normalizedX : 1 - normalizedX
        return CGPoint(x: videoRect.minX + visibleX * videoRect.width,
                       y: videoRect.minY + point.y * videoRect.height)
    }

}

/// Points to draw for the followed hand, in view space (see `HandJoint`). — Claude Opus 5.5
struct HandOverlay: Equatable {
    let thumbTip: CGPoint
    let indexTip: CGPoint
    let palmCenter: CGPoint
    let phase: PinchMotionPhase
    let frameAspectRatio: Double

    init(measurement: HandMeasurement, phase: PinchMotionPhase, frameAspectRatio: Double) {
        thumbTip = measurement.thumbTip
        indexTip = measurement.indexTip
        palmCenter = measurement.palmCenter
        self.phase = phase
        self.frameAspectRatio = frameAspectRatio
    }
}

private extension PinchMotionPhase {
    /// Green while pinching, white when ready, orange while a release is needed. — Claude Opus 5.5
    var overlayColor: NSColor {
        switch self {
        case .pinching:
            return .systemGreen
        case .ready:
            return .white
        case .waitingForRelease:
            return .systemOrange
        case .noHand, .handUnclear:
            return .systemGray
        }
    }
}
