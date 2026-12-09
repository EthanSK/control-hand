import AVFoundation
import CoreGraphics
import ControlHandCore
import os
import Vision

/// Runs the camera, finds hands with Apple Vision's on-device hand-pose detection and moves the
/// pointer. Capture delivers the preview independently of the serial Vision queue, with at
/// most one detection frame in flight. Each frame lives only in memory for its Vision
/// request: nothing is recorded, saved, logged or sent anywhere, and there is no audio input.
///
/// Thread rules: `controls` is the only state shared with the main thread, behind a lock.
/// `tracker`, `clickTracker`, `pointerMover` and `handPoseRequest` are used
/// only on `visionQueue`. Session configuration runs on `sessionQueue` because `startRunning`
/// blocks. — Claude Opus 5.5; GPT-6.1 Sol
final class HandTrackingPipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let previewDelivery = OSAllocatedUnfairLock(initialState: PreviewDelivery())
    var onCameraFrame: ((Int, CameraFrame) -> Void)?
    /// Receives one report per processed frame on the main thread. Set once before `start`. — Claude Opus 5.5
    var onFrame: ((FrameReport) -> Void)?

    private let sessionQueue = DispatchQueue(label: "com.ethansk.MagicFinger.session")
    private let frameQueue = DispatchQueue(label: "com.ethansk.MagicFinger.frames", qos: .userInteractive)
    // Ethan wants no-hand scanning to favour efficiency cores without slowing active gestures.
    // A background queue permits low-priority scans; individual tracking frames raise their QoS.
    // macOS still owns core placement. — GPT-6.1 Sol
    private let visionQueue = DispatchQueue(label: "com.ethansk.MagicFinger.vision", qos: .background)
    private let handScan = OSAllocatedUnfairLock(initialState: HandScanScheduler())
    private let controls = OSAllocatedUnfairLock(initialState: PipelineControls())

    private var volumeGesture = VolumeGesture()
    private let pointer: PointerTracking?
    private var trackerEpoch = -1
    private let bodyPoseRequest = VNDetectHumanBodyPoseRequest()
    private let handPoseRequest: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        // Two hands lets the tracker keep following the same hand, and notice a switch, when
        // both are in view.
        request.maximumHandCount = 2
        return request
    }()

    init(features: ControlHandFeatures = .init(arguments: [])) {
        pointer = features.pointerControlsAvailable ? PointerTracking() : nil
        super.init()
    }

    var hasPointerTracking: Bool { pointer != nil }

    /// Configures and starts the camera. Returns this run's generation; `completion` runs on the
    /// main thread with that generation and any configuration error. Pointer movement starts
    /// off for every run. — Claude Opus 5.5
    func start(device: AVCaptureDevice, completion: @escaping (_ generation: Int, _ error: Error?) -> Void) -> Int {
        let generation = controls.withLock { controls -> Int in
            controls.generation += 1
            controls.trackerEpoch += 1
            controls.isRunning = true
            controls.isPointerEnabled = false
            controls.isVolumeEnabled = false
            controls.liveVolume = nil
            controls.output = nil
            return controls.generation
        }
        sessionQueue.async { [self] in
            // A Stop pressed before this block ran wins: don't open the camera at all.
            guard controls.withLock({ $0.isRunning && $0.generation == generation }) else { return }
            do {
                try configureSession(for: device, generation: generation)
                guard controls.withLock({ $0.isRunning && $0.generation == generation }) else { return }
                session.startRunning()
                guard session.isRunning else { throw PipelineError.cameraUnavailable }
                DispatchQueue.main.async { completion(generation, nil) }
            } catch {
                DispatchQueue.main.async { completion(generation, error) }
            }
        }
        return generation
    }

    /// Stops pointer movement synchronously, so no pointer event is posted after this returns,
    /// then releases the camera. — Claude Opus 5.5
    func stop() {
        controls.withLock { controls in
            controls.isRunning = false
            controls.isPointerEnabled = false
            controls.isVolumeEnabled = false
            controls.liveVolume = nil
            controls.output = nil
            controls.generation += 1
            controls.trackerEpoch += 1
        }
        sessionQueue.async { [session] in
            session.stopRunning()
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            session.outputs.forEach(session.removeOutput)
            session.commitConfiguration()
        }
    }

    /// Either direction also resets the trackers, so a pinch already held when Move and click
    /// turns on can't move or click until the hand opens and pinches again. — Claude Opus 5.5
    func setPointerEnabled(_ enabled: Bool) {
        controls.withLock { controls in
            controls.isPointerEnabled = enabled && controls.isRunning && pointer != nil
            if enabled { controls.isVolumeEnabled = false }
            controls.liveVolume = nil
            controls.trackerEpoch += 1
        }
    }

    func setVolumeEnabled(_ enabled: Bool) {
        controls.withLock {
            $0.isVolumeEnabled = enabled && $0.isRunning
            if enabled { $0.isPointerEnabled = false }
            $0.liveVolume = nil
            $0.trackerEpoch += 1
        }
    }

    func isCurrent(_ intent: VolumeIntent) -> Bool {
        controls.withLock {
            guard let live = $0.liveVolume else { return false }
            return live.intent == intent && ProcessInfo.processInfo.systemUptime - live.updatedAt < 0.20
        }
    }

    func setSpeed(_ speed: Double) {
        controls.withLock { $0.speed = speed }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let snapshot = controls.withLock { $0 }
        guard snapshot.isRunning, output === snapshot.output, CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer), let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let frame = CameraFrame(sampleBuffer: sampleBuffer, receivedAt: ProcessInfo.processInfo.systemUptime,
                                isBlack: CameraFeed.isBlack(pixelBuffer))
        publishCameraFrame(frame, generation: snapshot.generation)
        let processingQoS = handScan.withLock { scheduler -> DispatchQoS.QoSClass? in
            guard scheduler.begin(at: frame.receivedAt, generation: snapshot.generation,
                                  epoch: snapshot.trackerEpoch) else { return nil }
            return scheduler.processingQoS
        }
        guard let processingQoS else { return }
        // Vision used to block preview delivery on the capture queue. Drop detection frames
        // while busy instead of accumulating stale images or slowing the live preview.
        // Found and fixed by GPT-6.1 Sol.
        // Detach from the capture callback's interactive priority so idle work stays background.
        // Tracking explicitly keeps its original interactive priority. — GPT-6.1 Sol
        visionQueue.async(qos: DispatchQoS(qosClass: processingQoS, relativePriority: 0),
                          flags: [.detached, .enforceQoS]) { [self] in
            autoreleasepool { process(frame, snapshot: snapshot) }
        }
    }

    private func process(_ frame: CameraFrame, snapshot: PipelineControls) {
        var detection = HandDetection()
        defer {
            let hasHand = detection.hasHand
            let hasVisionError = detection.error != nil
            handScan.withLock { $0.finish(at: frame.receivedAt, hasHand: hasHand,
                                         hasVisionError: hasVisionError) }
        }
        guard controls.withLock({ $0.isRunning && $0.generation == snapshot.generation
                                  && $0.trackerEpoch == snapshot.trackerEpoch }),
              let pixelBuffer = CMSampleBufferGetImageBuffer(frame.sampleBuffer) else { return }
        if snapshot.trackerEpoch != trackerEpoch {
            pointer?.tracker.reset()
            pointer?.clickTracker.reset()
            volumeGesture.reset()
            trackerEpoch = snapshot.trackerEpoch
        }

        let frameAspectRatio = Double(CVPixelBufferGetWidth(pixelBuffer)) / Double(max(1, CVPixelBufferGetHeight(pixelBuffer)))
        detection = frame.isBlack
            ? HandDetection()
            : detectHands(in: pixelBuffer, frameAspectRatio: frameAspectRatio, usePointer: snapshot.isPointerEnabled)
        let timing = FrameTiming(sampleBuffer: frame.sampleBuffer, captureClock: session.synchronizationClock)
        var update: PinchMotionUpdate?
        var pointerResult = PointerMoveResult.notRequested
        var clickUpdate = HoldStillClickUpdate.off
        if snapshot.isPointerEnabled, let pointer {
            let pointerUpdate = pointer.tracker.update(hands: detection.pointerHands, speed: snapshot.speed)
            update = pointerUpdate
            func clickFrame(_ sample: HoldStillPointerSample?) -> HoldStillClickFrame {
                HoldStillClickFrame(capturedAt: timing.capturedAt, processedAt: timing.processedAt, age: timing.age,
                                    speed: snapshot.speed, pointer: sample)
            }
            if pointerUpdate.phase == .pinching {
                (pointerResult, clickUpdate) = controls.withLockUnchecked { controls -> (PointerMoveResult, HoldStillClickUpdate) in
                    guard controls.isRunning, controls.isPointerEnabled, controls.generation == snapshot.generation,
                          controls.trackerEpoch == snapshot.trackerEpoch else {
                        pointer.clickTracker.reset()
                        return (.notRequested, .off)
                    }
                    let outcome = pointer.moveAndClick(delta: pointerUpdate.pointerDelta, frame: clickFrame)
                    if outcome.result == .accessibilityOff {
                        controls.isPointerEnabled = false
                        controls.trackerEpoch += 1
                    }
                    return (outcome.result, outcome.click)
                }
            } else {
                clickUpdate = pointer.clickTracker.update(clickFrame(nil))
            }
        }

        let volume = snapshot.isVolumeEnabled
            ? volumeGesture.update(hand: detection.volumeHand, status: detection.volumeStatus,
                                   time: timing.capturedAt, age: timing.age)
            : nil
        let intent = volume?.target.map {
            VolumeIntent(generation: snapshot.generation, epoch: snapshot.trackerEpoch,
                         engagement: volume?.engagement ?? 0, target: $0)
        }
        controls.withLock {
            guard $0.generation == snapshot.generation, $0.trackerEpoch == snapshot.trackerEpoch else { return }
            $0.liveVolume = intent.map { ($0, ProcessInfo.processInfo.systemUptime) }
        }
        let report = FrameReport(volumeStatus: detection.volumeStatus, volumePalms: detection.volumePalms,
                                 trackedWrist: detection.volumeHand?.wrist, cameraReceivedAt: frame.receivedAt,
                                 volumeIntent: intent, volumeMeasuredAt: ProcessInfo.processInfo.systemUptime,
                                 volumeDelta: volume?.delta ?? 0, dialRotation: volume?.rotation ?? 0,
                                 checkingTarget: volume?.checkingTarget, generation: snapshot.generation,
                                 update: update, frameAspectRatio: frameAspectRatio,
                                 pointerResult: pointerResult, click: clickUpdate, visionError: detection.error)
        DispatchQueue.main.async { [weak self] in
            self?.onFrame?(report)
        }
    }

    private func publishCameraFrame(_ frame: CameraFrame, generation: Int) {
        let needsDelivery = previewDelivery.withLockUnchecked {
            let needsDelivery = $0.latest == nil
            $0.latest = (generation, frame)
            return needsDelivery
        }
        guard needsDelivery else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let next = self.previewDelivery.withLockUnchecked({ state in
                let latest = state.latest
                state.latest = nil
                return latest
            }) else { return }
            self.onCameraFrame?(next.generation, next.frame)
        }
    }

    private func detectHands(in pixelBuffer: CVPixelBuffer, frameAspectRatio: Double, usePointer: Bool)
        -> HandDetection {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        do {
            try handler.perform([handPoseRequest])
        } catch {
            return HandDetection(error: error.localizedDescription)
        }
        let observations = handPoseRequest.results ?? []
        guard !observations.isEmpty else { return HandDetection() }

        // Match a unique anatomical wrist to distinguish an open palm from
        // the opposite hand viewed from the back. There is no height check. — GPT-6.2 Sol
        var body: VNHumanBodyPoseObservation?
        if !usePointer, (try? handler.perform([bodyPoseRequest])) != nil,
           let bodies = bodyPoseRequest.results, bodies.count == 1 {
            body = bodies.first
        }

        func convert(_ point: VNRecognizedPoint?) -> HandJoint {
            guard let point else { return HandJoint(location: .zero, confidence: 0) }
            return .fromVision(normalizedX: point.location.x, normalizedY: point.location.y,
                               confidence: Double(point.confidence), frameAspectRatio: frameAspectRatio)
        }
        let arms: [(VolumeTarget, VNHumanBodyPoseObservation.JointName)] = [
            (.video, .leftWrist), (.spotify, .rightWrist)
        ]
        let anatomicalArms = arms.compactMap { target, wrist -> PalmArm? in
            guard let body, let point = try? body.recognizedPoint(wrist) else { return nil }
            return PalmArm(target: target, wrist: convert(point))
        }
        let hands = observations.map { observation in
            func hand(_ name: VNHumanHandPoseObservation.JointName) -> HandJoint {
                convert(try? observation.recognizedPoint(name))
            }
            let palm = PalmObservation(wrist: hand(.wrist), fingers: Self.fingerChains.map { $0.map(hand) },
                                       arms: anatomicalArms)
            let marks = VolumePalmMarks(palm)
            return (palm, marks)
        }
        let marks = hands.compactMap { $0.1 }
        if usePointer {
            return HandDetection(hasHand: true, pointerHands: observations.map { HandObservation(vision: $0, frameAspectRatio: frameAspectRatio) },
                                 volumePalms: marks)
        }
        let volume = KnobHand.detect(hands.map { $0.0 })
        return HandDetection(hasHand: true, volumeStatus: volume.status, volumeHand: volume.hand, volumePalms: marks)
    }

    private static let fingerChains: [[VNHumanHandPoseObservation.JointName]] = [
        [.thumbCMC, .thumbMP, .thumbIP, .thumbTip],
        [.indexMCP, .indexPIP, .indexDIP, .indexTip],
        [.middleMCP, .middlePIP, .middleDIP, .middleTip],
        [.ringMCP, .ringPIP, .ringDIP, .ringTip],
        [.littleMCP, .littlePIP, .littleDIP, .littleTip]
    ]

    private func configureSession(for device: AVCaptureDevice, generation: Int) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)

        if let issue = CameraAdmission.issue(isConnected: device.isConnected, isSuspended: device.isSuspended,
                                              isInUse: device.isInUseByAnotherApplication) { throw issue }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw PipelineError.cameraUnavailable }
        session.addInput(input)
        // Ask for the active resolution where macOS offers a matching preset. Do not
        // set the device's active format or frame rate. — GPT-6.2 Sol
        let size = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        if let preset = Self.preset(matching: size), session.canSetSessionPreset(preset) {
            session.sessionPreset = preset
        }

        let output = AVCaptureVideoDataOutput()
        // Late frames are dropped rather than queued, so the pointer never acts on stale hands.
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: frameQueue)
        guard session.canAddOutput(output) else { throw PipelineError.cameraUnavailable }
        session.addOutput(output)
        let formats: [OSType] = [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                 kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_32BGRA]
        let native = CMFormatDescriptionGetMediaSubType(device.activeFormat.formatDescription)
        if formats.contains(native), output.availableVideoPixelFormatTypes.contains(native) {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: native]
        } else if let supported = formats.first(where: { output.availableVideoPixelFormatTypes.contains($0) }) {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: supported]
        }
        controls.withLock {
            guard $0.generation == generation, $0.isRunning else { return }
            $0.output = output
        }
        // Only the preview is mirrored. Mirroring here as well would flip the motion twice;
        // HandJoint.fromVision does the one mirror for motion and the overlay.
        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }
    private static func preset(matching size: CMVideoDimensions) -> AVCaptureSession.Preset? {
        switch (size.width, size.height) {
        case (640, 480): return .vga640x480
        case (1280, 720): return .hd1280x720
        case (1920, 1080): return .hd1920x1080
        case (3840, 2160): return .hd4K3840x2160
        default: return nil
        }
    }

}

/// What one processed frame produced, delivered to the main thread. — Claude Opus 5.5
struct VolumeIntent: Equatable, Sendable {
    let generation: Int
    let epoch: Int
    let engagement: Int
    let target: VolumeTarget
}

struct FrameReport {
    let volumeStatus: VolumeHandStatus
    let volumePalms: [VolumePalmMarks]
    let trackedWrist: CGPoint?
    let cameraReceivedAt: TimeInterval
    let volumeIntent: VolumeIntent?
    let volumeMeasuredAt: Double
    let volumeDelta: Int
    let dialRotation: Double
    let checkingTarget: VolumeTarget?
    let generation: Int
    let update: PinchMotionUpdate?
    /// Camera frame width divided by height, for placing the overlay. — Claude Opus 5.5
    let frameAspectRatio: Double
    let pointerResult: PointerMoveResult
    let click: HoldStillClickUpdate
    /// Error text only, without camera pixels or landmarks. — GPT-6.1 Sol
    let visionError: String?
}

private struct HandDetection {
    var hasHand = false
    var pointerHands: [HandObservation] = []
    var volumeStatus: VolumeHandStatus = .none
    var volumeHand: KnobHand?
    var volumePalms: [VolumePalmMarks] = []
    var error: String?
}

/// One frame's times in seconds, for the click tracker. — Claude Opus 5.5
private struct FrameTiming {
    /// The camera's presentation time, on the capture session's clock. — Claude Opus 5.5
    let capturedAt: Double
    /// Host time now, just before this frame acts on the pointer. — Claude Opus 5.5
    let processedAt: Double
    /// `processedAt` minus the capture time converted to host time. — Claude Opus 5.5
    let age: Double

    /// An invalid timestamp becomes NaN, which the click tracker refuses. — Claude Opus 5.5
    init(sampleBuffer: CMSampleBuffer, captureClock: CMClock?) {
        let hostClock = CMClockGetHostTimeClock()
        let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let capturedOnHost = CMSyncConvertTime(presentationTime, from: captureClock ?? hostClock, to: hostClock)
        capturedAt = presentationTime.seconds
        processedAt = CMClockGetTime(hostClock).seconds
        age = processedAt - capturedOnHost.seconds
    }
}

/// State shared between the main thread and the frame queue. — Claude Opus 5.5
private struct PipelineControls {
    /// Increments on every start and stop, so work from an old run can be recognised and dropped. — Claude Opus 5.5
    var generation = 0
    /// Increments whenever the tracker must forget its pinch and wait for a visible release. — Claude Opus 5.5
    var trackerEpoch = 0
    var isRunning = false
    var output: AVCaptureVideoDataOutput?
    var isPointerEnabled = false
    var isVolumeEnabled = false
    var liveVolume: (intent: VolumeIntent, updatedAt: Double)?
    var speed = 1.0
}

private final class PointerTracking {
    var tracker = PinchMotionTracker()
    var clickTracker = HoldStillClickTracker()
    private let pointerMover = PointerMover()

    /// Moves the pointer for one pinching frame, then posts the click if one is due. Runs under
    /// the controls lock. Movement is posted on the same frame as before: the click decision
    /// never holds it back. — Claude Opus 5.5
    func moveAndClick(delta: CGVector, frame: (HoldStillPointerSample?) -> HoldStillClickFrame)
        -> (result: PointerMoveResult, click: HoldStillClickUpdate) {
        guard let pointer = pointerMover.sample(moving: delta) else {
            clickTracker.reset()
            return (.failed, HoldStillClickUpdate(click: nil, reset: .unreadablePointer, state: .needsMovement))
        }
        let click = clickTracker.update(frame(pointer))
        // A held button means the physical mouse is clicking or dragging; a synthetic move
        // without the button would break that drag, so skip the frame. The tracker has already
        // cancelled any click for the same reason.
        guard !pointer.isButtonHeld else { return (.skippedButtonHeld, click) }

        var result = pointer.target == pointer.cursor ? .notRequested : pointerMover.move(from: pointer.cursor, to: pointer.target)
        // The click lands where this frame left the cursor. A failed move must not turn into a
        // click somewhere unintended.
        if click.click != nil, result == .notRequested || result == .moved {
            result = pointerMover.click(at: pointer.target)
        }
        switch result {
        case .notRequested, .moved, .clicked:
            return (result, click)
        case .skippedButtonHeld, .accessibilityOff, .failed:
            // The cursor isn't where the tracker expects, or a click it counted wasn't posted, so
            // the status must not say it clicked. Start over.
            clickTracker.reset()
            return (result, HoldStillClickUpdate(click: nil, reset: nil, state: .needsMovement))
        }
    }

}

private struct PreviewDelivery {
    var latest: (generation: Int, frame: CameraFrame)?
}

private enum PipelineError: LocalizedError {
    case cameraUnavailable

    var errorDescription: String? {
        switch self {
        case .cameraUnavailable:
            return "the camera can't be used right now"
        }
    }
}

extension HandObservation {
    /// Reads the joints Control Hand needs from a Vision observation. A joint Vision couldn't
    /// return gets confidence 0, so the tracker treats the hand as unclear. — Claude Opus 5.5
    init(vision observation: VNHumanHandPoseObservation, frameAspectRatio: Double) {
        func joint(_ name: VNHumanHandPoseObservation.JointName) -> HandJoint {
            guard let point = try? observation.recognizedPoint(name) else {
                return HandJoint(location: .zero, confidence: 0)
            }
            return .fromVision(normalizedX: point.location.x, normalizedY: point.location.y,
                               confidence: Double(point.confidence), frameAspectRatio: frameAspectRatio)
        }
        self.init(thumbTip: joint(.thumbTip), indexTip: joint(.indexTip), wrist: joint(.wrist),
                  indexKnuckle: joint(.indexMCP), middleKnuckle: joint(.middleMCP), littleKnuckle: joint(.littleMCP),
                  chirality: observation.controlHandChirality)
    }
}


private extension VNHumanHandPoseObservation {
    var controlHandChirality: HandChirality {
        switch chirality {
        case .left: return .left
        case .right: return .right
        case .unknown: return .unknown
        }
    }
}
