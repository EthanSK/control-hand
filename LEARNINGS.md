# Control Hand learnings

## Capture and detection have different timing needs

`AVCaptureVideoDataOutput.alwaysDiscardsLateVideoFrames` bounds late capture delivery, but running Vision synchronously on that delegate queue also lowers the preview's delivery rate. Keep capture/preview delivery short and allow only one frame onto the serial Vision queue. Drop additional detection work while busy rather than moving an unbounded queue to another thread. Stop/start generations and control epochs must still reject old work.

No-hand detection already skips the body-pose request. Body pose provides the anatomical wrist matching that assigns a palm to YouTube or Spotify, so removing it from active volume tracking changes hand identity behavior. Idle savings should target hand-scan cadence while preserving full-rate work after any hand observation, including partial or ineligible hands.

Verified from the pipeline and scheduler regression tests for 0.9.2. A generated 720p empty-frame Vision benchmark confirms lower request count and CPU work; live camera CPU, acquisition and gesture acceptance remain separate checks. Apple Vision's automatic compute selection can use the Neural Engine while capture, request preparation and UI work still consume CPU. Engine activity does not establish the fraction of the whole workload.
