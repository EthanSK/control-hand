# Control Hand learnings

## Capture and detection have different timing needs

`AVCaptureVideoDataOutput.alwaysDiscardsLateVideoFrames` bounds late capture delivery, but running Vision synchronously on that delegate queue also lowers the preview's delivery rate. Keep capture/preview delivery short and allow only one frame onto the serial Vision queue. Drop additional detection work while busy rather than moving an unbounded queue to another thread. Stop/start generations and control epochs must still reject old work.

No-hand detection already skips the body-pose request. Body pose provides the anatomical wrist matching that assigns a palm to YouTube or Spotify, so removing it from active volume tracking changes hand identity behavior. Idle savings should target hand-scan cadence while preserving full-rate work after any hand observation, including partial or ineligible hands.

Verified from the pipeline and scheduler regression tests for 0.9.2. A generated 720p empty-frame Vision benchmark confirms lower request count and CPU work; live camera CPU, acquisition and gesture acceptance remain separate checks. Apple Vision's automatic compute selection can use the Neural Engine while capture, request preparation and UI work still consume CPU. Engine activity does not establish the fraction of the whole workload.

## Idle scans need their own dispatch priority

For 0.9.6, the Vision queue defaults to background priority. Each admitted frame selects its priority from the same recent-hand rule used for scan cadence: no recent hand uses background priority; any observed hand, the existing 400 ms brief-loss grace, and uncertain Vision errors retain user-interactive priority. Capture and preview delivery, scan intervals, gesture thresholds and body-pose matching are unchanged.

Submit the frame with explicit QoS and detached/enforced work-item flags so the interactive capture callback does not lend its priority to idle scans. A native macOS dispatch probe verified background → interactive → background execution from an interactive submitter. Scheduler tests cover priority transitions, errors, camera generations and mode resets. This is an energy-efficiency preference, not CPU affinity: macOS chooses the cores, and lower priority may delay initial acquisition under contention. Physical-camera CPU, energy and acquisition latency still need a controlled live comparison; the dispatch probe does not establish those savings.

[Apple's Apple silicon performance guidance](https://developer.apple.com/documentation/apple-silicon/tuning-your-code-s-performance-for-apple-silicon/) describes background QoS as favouring energy efficiency and making lower-performance core placement more likely.

## Menu-bar observation needs its own small projection

A computed Boolean can keep observing a frequently changing gesture status even when the Boolean and visible symbol stay unchanged. Keep the menu-bar label dependent on `MenuBarActivity.hasActiveGesture`, and update that derived projection only when its Boolean changes. The authoritative pointer/volume state remains in `AppModel`; its three input-property observers keep the projection in sync, including stop and mode changes.

Native Observation tests verify that resting updates do not notify the icon, either volume target or pointer movement selects the same active icon, and ending the last active gesture immediately notifies it. Do not confuse fewer observation notifications with a measured whole-app CPU saving: compare native status-item work and process CPU on the installed build separately. Preserve full-rate hand tracking and anatomical body matching while investigating rendering costs.

## Observe preview frames inside the preview

Keep `previewFrame` and per-frame hand overlays in `LiveCameraPreview`, rather than reading them from the root `ContentView`. SwiftUI then observes those changing inputs at the camera preview boundary. Forward the same frame, overlays, outline choice and mirror state to `CameraPreview`; leave its renderer and fresh-overlay guard unchanged. This avoids making the whole window depend on every frame.

The 0.9.4 source passed the full 109-test suite and packaged build. Native installed profiles and process CPU are separate evidence: reducing observation scope alone does not establish an end-to-end saving. Do not cap capture, slow hand recognition or skip anatomical body matching to obtain a quieter UI profile.
