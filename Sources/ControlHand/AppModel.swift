import AVFoundation
import AppKit
import ControlHandCore
import Observation
import os

/// Main-thread state shared by the window and the menu bar: camera choice and lifecycle, the
/// Move and click switch, status text and the diagnostic log. Every stop path (button, sleep,
/// lock, disconnect, camera error, quit) goes through `stopCamera`, which turns pointer
/// movement and clicking off before anything else. — Claude Opus 5.5
@MainActor
@Observable
final class AppModel {
    private(set) var cameras: [CameraChoice] = []
    private(set) var selectedCameraID: String?
    private(set) var selectedCameraName: String?
    private(set) var dockTrigger: String
    private(set) var dockDisplays: [DockDisplay] = []
    private(set) var dockDisplayName: String?
    private(set) var stopsCameraWhenUndocked: Bool
    private(set) var isDockCamera = false
    private(set) var feedStatus: CameraFeed.Status = .waiting
    private(set) var previewFrame: CameraFrame?
    var isPreviewMirrored = true
    private(set) var cameraState = CameraState.off
    /// Off at launch and after every camera stop; only `setPointerEnabled` turns it on. — Claude Opus 5.5
    private(set) var isPointerEnabled = false {
        didSet { updateMenuBarActivity() }
    }
    private(set) var isVolumeEnabled = false
    private(set) var volumeStatus: VolumeHandStatus = .none {
        didSet { updateMenuBarActivity() }
    }
    let menuBarActivity = MenuBarActivity()
    private(set) var dialPositions = VolumeDialPositions()
    var volumeTarget: VolumeTarget? {
        if case .engaged(let target) = volumeStatus { return target }
        return nil
    }
    private(set) var videoResult: VolumeOutputResult?
    private(set) var spotifyResult: VolumeOutputResult?
    var speed: Double {
        didSet {
            pipeline.setSpeed(speed)
            UserDefaults.standard.set(speed, forKey: DefaultsKey.speed)
        }
    }
    private(set) var handPhase: PinchMotionPhase? {
        didSet { updateMenuBarActivity() }
    }
    private(set) var clickState = HoldStillClickState.off
    private(set) var overlay: HandOverlay?
    private(set) var volumeOverlay: VolumeHandOverlay?
    var showsHandOutline: Bool {
        didSet { handOutlinePreference.save(showsHandOutline) }
    }
    var playsHandDetectionSound: Bool {
        didSet {
            handDetectionSoundPreference.save(playsHandDetectionSound)
            if oldValue, !playsHandDetectionSound { handDetectionSound?.stop() }
        }
    }
    /// An explanation shown under the controls, such as a missing permission. — Claude Opus 5.5
    private(set) var notice: String?
    /// Recent status changes, newest last. Capped at `maximumLogEntries`; never contains images
    /// or per-frame data. — Claude Opus 5.5
    private(set) var log: [DiagnosticEntry] = []

    let features: ControlHandFeatures
    let pipeline: HandTrackingPipeline
    let launchAtLogin = LaunchAtLogin()
    let updater = AppUpdater()
    @ObservationIgnored private let volumeOutputs = VolumeOutputs()
    @ObservationIgnored private let floatingKnobs = FloatingVolumeKnobs()
    @ObservationIgnored private let handOutlinePreference: HandOutlinePreference
    @ObservationIgnored private let dockPreferences: DockCameraPreferences
    @ObservationIgnored private var dockAutomation: DockCameraAutomation
    @ObservationIgnored private var isMonitoringDock = false
    @ObservationIgnored private var hasDockDisplayReading = false
    @ObservationIgnored private var dockSessionPauses: Set<CameraSessionPause> = []
    @ObservationIgnored private let allowsHandDetectionSound: Bool
    @ObservationIgnored private let handDetectionSoundPreference: HandDetectionSoundPreference
    @ObservationIgnored private var handAcquisition = HandAcquisition()
    @ObservationIgnored private lazy var handDetectionSound = Bundle.main.url(forResource: "HandDetected", withExtension: "wav")
        .flatMap { NSSound(contentsOf: $0, byReference: false) }

    @ObservationIgnored private var activeGeneration: Int?
    @ObservationIgnored private let automaticallyArmsVolume: Bool
    @ObservationIgnored private var shouldArmVolumeForRun = false
    @ObservationIgnored private var cameraStartRequest = 0
    @ObservationIgnored private var feed: CameraFeed?
    @ObservationIgnored private var frameTimeoutTask: Task<Void, Never>?
    @ObservationIgnored private(set) var hasProcessedFrame = false
    @ObservationIgnored private var lastVisionError: String?
    @ObservationIgnored private var lastLoggedVolumeStatus: VolumeHandStatus?
    @ObservationIgnored private var lastVolumeStatusLog = -Double.infinity
    @ObservationIgnored private var lastVolumeResultLog = -Double.infinity
    /// Logged only when it changes, so a mouse moving across many frames logs once. — Claude Opus 5.5
    @ObservationIgnored private var lastClickReset: HoldStillClickReset?
    @ObservationIgnored private var activeCameraID: String?
    @ObservationIgnored private var nextLogID = 0
    @ObservationIgnored private let logger = Logger(subsystem: "com.ethansk.MagicFinger", category: "status")

    init(features: ControlHandFeatures = .init(arguments: CommandLine.arguments), automaticallyArmsVolume: Bool = true,
         handOutlinePreference: HandOutlinePreference = .init(defaults: .standard),
         dockPreferences: DockCameraPreferences = .init(defaults: .standard),
         handDetectionSoundPreference: HandDetectionSoundPreference = .init(defaults: .standard),
         allowsHandDetectionSound: Bool = true) {
        self.allowsHandDetectionSound = allowsHandDetectionSound
        self.handDetectionSoundPreference = handDetectionSoundPreference
        playsHandDetectionSound = handDetectionSoundPreference.isEnabled
        self.automaticallyArmsVolume = automaticallyArmsVolume
        self.handOutlinePreference = handOutlinePreference
        self.dockPreferences = dockPreferences
        dockTrigger = dockPreferences.trigger
        dockDisplayName = dockPreferences.displayName
        stopsCameraWhenUndocked = dockPreferences.stopsCameraWhenUndocked
        dockAutomation = DockCameraAutomation(isPaused: dockPreferences.isPaused)
        showsHandOutline = handOutlinePreference.isVisible
        self.features = features
        pipeline = HandTrackingPipeline(features: features)
        let storedSpeed = UserDefaults.standard.double(forKey: DefaultsKey.speed)
        speed = storedSpeed > 0 ? storedSpeed : 1
        selectedCameraID = UserDefaults.standard.string(forKey: DefaultsKey.cameraID)
        selectedCameraName = UserDefaults.standard.string(forKey: DefaultsKey.cameraName)
        pipeline.setSpeed(speed)
        // The pipeline delivers reports on the main queue; assert that rather than assume it.
        pipeline.onFrame = { [weak self] report in MainActor.assumeIsolated { self?.handle(report) } }
        pipeline.onCameraFrame = { [weak self] generation, frame in
            MainActor.assumeIsolated { self?.handleCameraFrame(generation: generation, frame: frame) }
        }
        refreshCameras()
        observeSystemEvents()
    }

    var statusText: String {
        switch cameraState {
        case .off:
            return "Camera off"
        case .starting:
            return "Starting camera…"
        case .running:
            switch feedStatus {
            case .waiting: return "Waiting for camera frames…"
            case .black: return "Camera is sending a black image"
            case .stalled: return "Camera stopped sending frames"
            case .live: break
            }
            if !isPointerEnabled {
                switch volumeStatus {
                case .none: return "Show one open palm"
                case .partial: return "Keep your whole hand in frame"
                case .closed: return "Spread your fingers"
                case .turnedAway: return "Face your palm toward the camera"
                case .unassigned: return "Keep your wrist and forearm in frame"
                case .ambiguous: return "Show one open palm at a time"
                case .detected: return isVolumeEnabled ? "Palm detected • Hold briefly" : "Palm detected • Volume controls off"
                case .checking: return "Checking hand…"
                case .engaged(.video): return "Left hand • YouTube volume"
                case .engaged(.spotify): return "Right hand • Spotify volume"
                }
            }
            switch handPhase ?? .noHand {
            case .noHand:
                return "No hand"
            case .handUnclear:
                return "Hand unclear"
            case .waitingForRelease:
                return "Release pinch first"
            case .ready:
                return isPointerEnabled ? "Pinch thumb and index finger to move the pointer" : "Hand ready (Move and click is off)"
            case .pinching:
                guard isPointerEnabled else { return "Pinching (Move and click is off)" }
                // Keyed on armed or not, rather than the 0.2 s settle, which is too brief to read.
                switch clickState {
                case .off, .needsMovement:
                    return "Move to aim, then hold still to click"
                case .armed:
                    return "Hold still to click"
                case .repeating:
                    return "Clicked. Repeats each second until you move or release"
                }
            }
        }
    }

    var hasSelectedCamera: Bool {
        CameraChoice.selected(id: selectedCameraID, in: cameras) != nil
    }

    var hasLiveCamera: Bool {
        cameraState == .running && feedStatus == .live
    }

    private(set) var firstUsableResolution: String?

    var cameraHelp: String? {
        if cameraState == .running {
            switch feedStatus {
            case .black: return "Check the camera or capture card input, or choose another camera."
            case .stalled: return "Reconnect the camera or choose another one."
            case .waiting, .live: return nil
            }
        }
        if cameraState == .off, notice == nil {
            if selectedCameraID != nil, !hasSelectedCamera {
                return "\(selectedCameraName ?? "Selected camera") is unavailable. Reconnect it or choose another camera."
            }
            if cameras.isEmpty { return "No cameras found" }
        }
        return nil
    }

    var isMovingPointer: Bool {
        isPointerEnabled && handPhase == .pinching
    }

    private func updateMenuBarActivity() {
        menuBarActivity.update(isMovingPointer: isMovingPointer, volumeTarget: volumeTarget)
    }

    /// Manual starts can ask for camera access. Dock automation uses access already granted.
    func startCamera(requestPermission: Bool = true, armVolume: Bool? = nil, fromDock: Bool = false) {
        guard cameraState == .off else { return }
        // A permission reply must belong to this exact Start, not a later Start after Stop.
        // Found and fixed by GPT-6.1 Sol.
        cameraStartRequest += 1
        let request = cameraStartRequest
        notice = nil
        guard let device = selectedDevice() else {
            notice = cameraHelp ?? "Choose a camera"
            return
        }
        if let issue = CameraAdmission.issue(isConnected: device.isConnected, isSuspended: device.isSuspended,
                                              isInUse: device.isInUseByAnotherApplication) {
            notice = issue.message(camera: device.localizedName)
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            isDockCamera = fromDock
            begin(with: device, armVolume: armVolume)
            updateDockCamera()
        case .notDetermined:
            guard requestPermission else { notice = Notice.cameraAccessOff; return }
            cameraState = .starting
            Task {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard cameraStartRequest == request, cameraState == .starting,
                      activeGeneration == nil else { return }
                if granted {
                    guard let current = selectedDevice(), current.uniqueID == device.uniqueID else {
                        cameraState = .off
                        notice = "\(device.localizedName) is unavailable. Reconnect it or choose another camera."
                        return
                    }
                    begin(with: current, armVolume: armVolume)
                    updateDockCamera()
                } else {
                    cameraState = .off
                    notice = Notice.cameraAccessOff
                }
            }
        case .denied, .restricted:
            notice = Notice.cameraAccessOff
        @unknown default:
            notice = Notice.cameraAccessOff
        }
    }

    /// Stops pointer movement immediately, then the camera. Safe to call in any state. — Claude Opus 5.5
    func stopCamera(reason: CameraStopReason) {
        if case .userRequested = reason {
            CameraUpdateHandoff.clear()
            if dockTrigger != DockTrigger.off, isDockConnected != false {
                dockAutomation.isPaused = true
                dockPreferences.isPaused = true
            }
        }
        if case .disconnected = reason, isDockCamera { dockAutomation.cameraDisconnected() }
        isDockCamera = false
        cameraStartRequest += 1
        let wasActive = cameraState != .off
        pipeline.stop()
        isPointerEnabled = false
        isVolumeEnabled = false
        shouldArmVolumeForRun = false
        floatingKnobs.hideAll()
        volumeStatus = .none
        dialPositions = VolumeDialPositions()
        videoResult = nil
        spotifyResult = nil
        cameraState = .off
        frameTimeoutTask?.cancel()
        frameTimeoutTask = nil
        feed = nil
        feedStatus = .waiting
        previewFrame = nil
        firstUsableResolution = nil
        handAcquisition = HandAcquisition()
        handPhase = nil
        clickState = .off
        overlay = nil
        volumeOverlay = nil
        hasProcessedFrame = false
        lastVisionError = nil
        lastLoggedVolumeStatus = nil
        lastVolumeStatusLog = -.infinity
        lastVolumeResultLog = -.infinity
        lastClickReset = nil
        activeGeneration = nil
        activeCameraID = nil
        notice = reason.notice
        if wasActive {
            record("Camera stopped: \(reason.logDescription)")
        }
    }

    /// Turns Move and click on or off. Turning it on needs macOS Accessibility access; this asks
    /// macOS to show its usual prompt but never changes the setting itself. — Claude Opus 5.5
    func setPointerEnabled(_ enabled: Bool) {
        guard enabled else {
            if isPointerEnabled {
                isPointerEnabled = false
                pipeline.setPointerEnabled(false)
                record("Move and click off")
            }
            return
        }
        guard features.pointerControlsAvailable, hasLiveCamera, !isPointerEnabled else { return }
        if !CGPreflightPostEventAccess() {
            _ = CGRequestPostEventAccess()
            guard CGPreflightPostEventAccess() else {
                notice = Notice.accessibilityOff
                record("Move and click needs Accessibility access")
                return
            }
        }
        notice = nil
        setVolumeEnabled(false)
        isPointerEnabled = true
        pipeline.setPointerEnabled(true)
        overlay = nil
        volumeOverlay = nil
        record("Move and click on")
    }

    func setVolumeEnabled(_ enabled: Bool) {
        guard isVolumeEnabled != enabled, !enabled || hasLiveCamera else { return }
        if enabled { setPointerEnabled(false) }
        isVolumeEnabled = enabled
        pipeline.setVolumeEnabled(enabled)
        floatingKnobs.hideAll()
        overlay = nil
        volumeOverlay = nil
        volumeStatus = .none
        dialPositions = VolumeDialPositions()
        lastLoggedVolumeStatus = nil
        videoResult = nil
        spotifyResult = nil
        record(enabled ? "Volume controls on" : "Volume controls off")
    }

    func allowSpotifyControl() {
        volumeOutputs.requestSpotifyPermission { [weak self] allowed in
            self?.spotifyResult = allowed ? nil : .spotifyPermission
        }
    }

    func selectCamera(_ id: String?) {
        guard cameraState == .off, id != selectedCameraID else { return }
        guard id == nil || cameras.contains(where: { $0.id == id && $0.isAvailable }) else { return }
        selectedCameraID = id
        selectedCameraName = cameras.first(where: { $0.id == id })?.name
        UserDefaults.standard.set(selectedCameraID, forKey: DefaultsKey.cameraID)
        UserDefaults.standard.set(selectedCameraName, forKey: DefaultsKey.cameraName)
        notice = nil
        updateDockCamera()
    }

    var isDockConnected: Bool? {
        DockTrigger.matches(dockTrigger, displays: hasDockDisplayReading ? dockDisplays : nil)
    }

    func beginDockMonitoring() {
        isMonitoringDock = true
        refreshDockDisplays()
    }

    func refreshDockDisplays() {
        let connected = DockDisplay.connected()
        hasDockDisplayReading = connected != nil
        if let connected, connected != dockDisplays { dockDisplays = connected }
        updateDockCamera()
    }

    func setDockTrigger(_ trigger: String) {
        guard trigger != dockTrigger else { return }
        let display = dockDisplays.first { $0.id == trigger }
        guard trigger == DockTrigger.off || trigger == DockTrigger.anyDisplay || display != nil else { return }
        dockTrigger = trigger
        dockDisplayName = display?.name
        dockPreferences.trigger = trigger
        dockPreferences.displayName = dockDisplayName
        dockPreferences.isPaused = false
        dockAutomation = DockCameraAutomation(isPaused: false)
        refreshDockDisplays()
    }

    func setStopsCameraWhenUndocked(_ enabled: Bool) {
        stopsCameraWhenUndocked = enabled
        dockPreferences.stopsCameraWhenUndocked = enabled
        updateDockCamera()
    }

    private func updateDockCamera() {
        guard isMonitoringDock else { return }
        let wasPaused = dockAutomation.isPaused
        let action = dockAutomation.update(isDocked: isDockConnected, isSessionAvailable: dockSessionPauses.isEmpty,
                                           isCameraRunning: cameraState != .off, isDockCamera: isDockCamera,
                                           isCameraReady: cameraState == .off && hasSelectedCamera,
                                           stopsWhenUndocked: stopsCameraWhenUndocked)
        if wasPaused != dockAutomation.isPaused { dockPreferences.isPaused = dockAutomation.isPaused }
        switch action {
        case .start: startCamera(requestPermission: false, fromDock: true)
        case .stop: stopCamera(reason: .dockDisconnected)
        case nil: break
        }
    }

    func refreshCameras() {
        cameras = Self.discoverDevices().map {
            CameraChoice(id: $0.uniqueID, name: $0.localizedName, isAvailable: $0.isConnected && !$0.isSuspended)
        }.sorted {
            if $0.name == $1.name { return $0.id < $1.id }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        if let selected = cameras.first(where: { $0.id == selectedCameraID }) {
            selectedCameraName = selected.name
        }
        updateDockCamera()
    }

    private func begin(with device: AVCaptureDevice, armVolume: Bool?) {
        cameraState = .starting
        shouldArmVolumeForRun = armVolume ?? automaticallyArmsVolume
        feed = CameraFeed(startedAt: ProcessInfo.processInfo.systemUptime)
        activeCameraID = device.uniqueID
        let cameraName = device.localizedName
        activeGeneration = pipeline.start(device: device) { [weak self] generation, error in
            guard let self, self.activeGeneration == generation, self.cameraState != .off else { return }
            if let error {
                let message = (error as? CameraAdmission)?.message(camera: cameraName) ?? error.localizedDescription
                self.stopCamera(reason: .couldNotStart(message))
            } else {
                self.cameraState = .running
                self.armVolumeOnFirstLiveFrame()
                self.record("Camera opened: \(cameraName)")
                self.scheduleFrameTimeout(generation: generation)
            }
        }
    }

    private func handleCameraFrame(generation: Int, frame: CameraFrame) {
        guard generation == activeGeneration, cameraState != .off, var feed else { return }
        feed.receive(at: frame.receivedAt, isBlack: frame.isBlack)
        self.feed = feed
        previewFrame = frame
        updateFeedStatus(feed.status)
        armVolumeOnFirstLiveFrame()
        if firstUsableResolution == nil, !frame.isBlack, let format = CMSampleBufferGetFormatDescription(frame.sampleBuffer) {
            let size = CMVideoFormatDescriptionGetDimensions(format)
            firstUsableResolution = "\(size.width)×\(size.height)"
            record("First usable camera frame: \(size.width)×\(size.height)")
        }
        if cameraState == .running, frameTimeoutTask == nil { scheduleFrameTimeout(generation: generation) }
    }

    private func armVolumeOnFirstLiveFrame() {
        guard shouldArmVolumeForRun, hasLiveCamera else { return }
        shouldArmVolumeForRun = false
        setVolumeEnabled(true)
    }

    private func scheduleFrameTimeout(generation: Int) {
        guard let feed, frameTimeoutTask == nil else { return }
        let remaining = max(0, feed.lastFrameAt + CameraFeed.timeout - ProcessInfo.processInfo.systemUptime)
        frameTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled, let self, self.activeGeneration == generation, var feed = self.feed else { return }
            self.frameTimeoutTask = nil
            feed.check(at: ProcessInfo.processInfo.systemUptime)
            self.feed = feed
            if feed.status == .stalled {
                self.previewFrame = nil
                self.updateFeedStatus(.stalled)
            } else {
                self.scheduleFrameTimeout(generation: generation)
            }
        }
    }

    private func updateFeedStatus(_ status: CameraFeed.Status) {
        guard status != feedStatus else { return }
        feedStatus = status
        switch status {
        case .waiting, .live:
            break
        case .black, .stalled:
            handAcquisition = HandAcquisition()
            overlay = nil
            volumeOverlay = nil
            volumeStatus = .none
            setPointerEnabled(false)
            setVolumeEnabled(false)
            record(statusText)
        }
    }

    private func handle(_ report: FrameReport) {
        // Frames already queued before a stop or restart belong to an old run; drop them.
        guard report.generation == activeGeneration, hasLiveCamera else { return }
        // One receipt per run proves Vision processed a frame. Error transitions stay bounded
        // without logging images or per-frame data. — GPT-6.1 Sol
        if report.visionError != lastVisionError {
            lastVisionError = report.visionError
            record(report.visionError.map { "Hand tracking error: \($0)" } ?? "Hand tracking resumed")
        }
        if !hasProcessedFrame, report.visionError == nil {
            hasProcessedFrame = true
            record("First camera frame processed")
        }
        let now = ProcessInfo.processInfo.systemUptime
        if allowsHandDetectionSound, report.visionError == nil,
           (0...0.25).contains(now - report.cameraReceivedAt) {
            let hasVisiblePalm = report.volumePalms.contains { $0.hasVisiblePalm }
            if handAcquisition.update(isHandVisible: hasVisiblePalm, at: report.cameraReceivedAt),
               playsHandDetectionSound {
                let started = handDetectionSound?.play() == true
                record(started ? "Hand detection sound started" : "Hand detection sound could not start")
            }
        }
        let hasFreshVolumeReport = isVolumeEnabled && now - report.volumeMeasuredAt < 0.16
        let intent = hasFreshVolumeReport ? report.volumeIntent.flatMap { pipeline.isCurrent($0) ? $0 : nil } : nil
        if !isPointerEnabled {
            let checkingTarget = hasFreshVolumeReport ? report.checkingTarget : nil
            volumeStatus = intent.map { .engaged($0.target) }
                ?? checkingTarget.map(VolumeHandStatus.checking) ?? report.volumeStatus
            if let target = intent?.target ?? checkingTarget {
                dialPositions.update(report.dialRotation, for: target)
            }
            if isVolumeEnabled, volumeStatus != lastLoggedVolumeStatus, now - lastVolumeStatusLog >= 0.33 {
                lastLoggedVolumeStatus = volumeStatus
                lastVolumeStatusLog = now
                record("Volume gesture: \(statusText)", persistent: true)
            }
        }
        volumeOverlay = VolumeHandOverlay(palms: report.volumePalms,
                                          engagedWrist: intent == nil ? nil : report.trackedWrist,
                                          frameAspectRatio: report.frameAspectRatio,
                                          cameraReceivedAt: report.cameraReceivedAt)
        // The step this frame actually handed to an output, for the floating knobs.
        var sentStep: (target: VolumeTarget, delta: Int)?
        if isVolumeEnabled {
            if let intent, report.volumeDelta != 0 {
                let accepted = volumeOutputs.adjust(intent.target, by: report.volumeDelta,
                                     isCurrent: { [pipeline] in pipeline.isCurrent(intent) }) { [weak self] result in
                    guard let self, self.isVolumeEnabled, self.activeGeneration == intent.generation,
                          result != .cancelled else { return }
                    switch intent.target {
                    case .video: self.videoResult = result
                    case .spotify: self.spotifyResult = result
                    }
                    self.floatingKnobs.recordOutputResult(result, for: intent.target)
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - self.lastVolumeResultLog >= 0.33 {
                        self.lastVolumeResultLog = now
                        let target = intent.target == .video ? "YouTube" : "Spotify"
                        self.record("\(target) volume reply: \(result.label)", persistent: true)
                    }
                }
                if accepted { sentStep = (intent.target, report.volumeDelta) }
            }
        }
        // Floating corner knobs mirror the state above: a step counts only when volume
        // controls are on and this frame's step was actually sent. Bug fixed 2026-12-07: the
        // knob used to count steps VolumeOutputs dropped while a slow YouTube request was still
        // in flight, so its arrow moved while the level didn't. — Claude Opus 5.5
        if isVolumeEnabled {
            floatingKnobs.update(status: volumeStatus, step: sentStep, dials: dialPositions)
        }
        guard let update = report.update, isPointerEnabled else {
            handPhase = nil
            return
        }
        handPhase = report.visionError == nil ? update.phase : .handUnclear
        clickState = report.click.state
        overlay = update.hand.map { HandOverlay(measurement: $0, phase: update.phase, frameAspectRatio: report.frameAspectRatio) }
        switch update.event {
        case .engaged:
            record("Pinch started")
        case .released:
            record("Pinch released")
        case .lost:
            record("Hand lost during pinch")
        case nil:
            break
        }
        // Logged on change, even when no click was pending, so a check that keeps refusing
        // frames shows up in the log instead of clicks silently never happening. — Claude Opus 5.5
        if report.click.reset != lastClickReset {
            lastClickReset = report.click.reset
            if let reset = report.click.reset {
                record("Click cancelled: \(reset.logDescription)")
            }
        }
        switch report.pointerResult {
        case .clicked:
            record(report.click.click == .repeated ? "Repeat click posted" : "Click posted")
        case .accessibilityOff:
            // The pipeline already stopped posting; mirror that here.
            isPointerEnabled = false
            notice = Notice.accessibilityOff
            record("Move and click turned off: Accessibility access is off")
        case .notRequested, .moved, .skippedButtonHeld, .failed:
            break
        }
    }

    private func selectedDevice() -> AVCaptureDevice? {
        guard let selectedCameraID else { return nil }
        return Self.discoverDevices().first { $0.uniqueID == selectedCameraID && $0.isConnected && !$0.isSuspended }
    }

    private static func discoverDevices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                         mediaType: .video, position: .unspecified).devices
    }

    private func record(_ message: String, persistent: Bool = false) {
        if persistent {
            logger.notice("\(message, privacy: .public)")
        } else {
            logger.info("\(message, privacy: .public)")
        }
        nextLogID += 1
        log.append(DiagnosticEntry(id: nextLogID, time: Date(), message: message))
        if log.count > maximumLogEntries {
            log.removeFirst(log.count - maximumLogEntries)
        }
    }

    /// Stops the camera for every system event where hand tracking shouldn't continue. The
    /// model lives for the whole app run, so these observers are never removed. — Claude Opus 5.5
    private func observeSystemEvents() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: pipeline.session, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
            MainActor.assumeIsolated { self?.stopCamera(reason: .cameraError(error?.localizedDescription ?? "unknown")) }
        }
        center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: pipeline.session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopCamera(reason: .interrupted) }
        }
        center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: .main) { [weak self] note in
            let disconnectedID = (note.object as? AVCaptureDevice)?.uniqueID
            MainActor.assumeIsolated {
                guard let self else { return }
                if let disconnectedID, disconnectedID == self.activeCameraID ||
                    (self.cameraState == .starting && disconnectedID == self.selectedCameraID) {
                    self.stopCamera(reason: .disconnected)
                } else if let disconnectedID, disconnectedID == self.selectedCameraID, self.cameraState == .off {
                    // The device can disappear between discovery and start, before a session owns it.
                    self.dockAutomation.cameraDisconnected()
                }
                self.refreshCameras()
            }
        }
        center.addObserver(forName: AVCaptureDevice.wasConnectedNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshCameras() }
        }

        let workspace = NSWorkspace.shared.notificationCenter
        let workspacePauses: [(Notification.Name, Notification.Name, CameraSessionPause)] = [
            (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification, .sleep),
            (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification, .displaySleep),
            (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification, .userSwitched),
        ]
        for (stop, resume, pause) in workspacePauses { observePause(stop, resume, pause, center: workspace) }
        // Not a documented constant, but the long-standing name macOS posts when the screen locks.
        observePause(.init("com.apple.screenIsLocked"), .init("com.apple.screenIsUnlocked"),
                     .screenLocked, center: DistributedNotificationCenter.default())
    }

    private func observePause(_ stop: Notification.Name, _ resume: Notification.Name, _ pause: CameraSessionPause,
                              center: NotificationCenter) {
        center.addObserver(forName: stop, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.dockSessionPauses.insert(pause)
                self?.stopCamera(reason: pause.stopReason)
            }
        }
        center.addObserver(forName: resume, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.dockSessionPauses.remove(pause)
                self?.refreshDockDisplays()
            }
        }
    }
}

private enum CameraSessionPause: Hashable {
    case sleep, displaySleep, screenLocked, userSwitched

    var stopReason: CameraStopReason {
        switch self {
        case .sleep: .sleep
        case .displaySleep: .displaySleep
        case .screenLocked: .screenLocked
        case .userSwitched: .userSwitched
        }
    }
}

enum CameraState: Equatable {
    case off
    case starting
    case running
}

/// Why the camera stopped, with the notice shown to Ethan and the log wording. — Claude Opus 5.5
enum CameraStopReason {
    case userRequested
    case appQuitting
    case dockDisconnected
    case sleep
    case displaySleep
    case screenLocked
    case userSwitched
    case disconnected
    case interrupted
    case cameraError(String)
    case couldNotStart(String)

    var notice: String? {
        switch self {
        case .userRequested, .appQuitting, .dockDisconnected:
            return nil
        case .sleep:
            return "Camera stopped because this Mac went to sleep"
        case .displaySleep:
            return "Camera stopped because the display went to sleep"
        case .screenLocked:
            return "Camera stopped because the screen locked"
        case .userSwitched:
            return "Camera stopped because you switched user"
        case .disconnected:
            return "Camera disconnected"
        case .interrupted:
            return "Camera interrupted"
        case .cameraError(let description):
            return "Camera error: \(description)"
        case .couldNotStart(let description):
            return "Couldn't start camera: \(description)"
        }
    }

    var logDescription: String {
        switch self {
        case .userRequested:
            return "stop requested"
        case .appQuitting:
            return "app quitting"
        case .dockDisconnected:
            return "dock disconnected or automatic start turned off"
        case .sleep:
            return "sleep"
        case .displaySleep:
            return "display sleep"
        case .screenLocked:
            return "screen locked"
        case .userSwitched:
            return "user switched"
        case .disconnected:
            return "disconnected"
        case .interrupted:
            return "interrupted"
        case .cameraError(let description):
            return "error: \(description)"
        case .couldNotStart(let description):
            return "could not start: \(description)"
        }
    }
}

/// One line of the in-app diagnostic log. — Claude Opus 5.5
struct DiagnosticEntry: Identifiable {
    let id: Int
    let time: Date
    let message: String
}

/// Inline explanations shown under the controls. — Claude Opus 5.5
private enum Notice {
    static let cameraAccessOff = "Camera access is off. Turn it on in System Settings > Privacy & Security > Camera."
    static let accessibilityOff = "Accessibility access is off. Turn it on in System Settings > Privacy & Security > Accessibility, then turn on Move and click again."
}

private extension HoldStillClickReset {
    /// Log wording, after "Click cancelled: ". — Claude Opus 5.5
    var logDescription: String {
        switch self {
        case .buttonHeld:
            return "a mouse button is held"
        case .outsideMovement:
            return "the pointer was moved another way, such as the mouse"
        case .frameGap:
            return "camera frames paused"
        case .lateFrame:
            return "a camera frame arrived late"
        case .outOfOrderTime:
            return "camera frame times went backwards"
        case .unreadableTime:
            return "a camera frame time couldn't be read"
        case .unreadablePointer:
            return "the pointer position couldn't be read"
        }
    }
}

private enum DefaultsKey {
    static let speed = "speed"
    static let cameraID = "selectedCameraID"
    static let cameraName = "selectedCameraName"
}

/// Keeps the in-memory log small; os_log handles its own retention. — Claude Opus 5.5
private let maximumLogEntries = 200
