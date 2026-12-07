import ControlHandCore
import CoreGraphics
import Foundation

struct VolumePalmMarks: Equatable {
    let wrist: CGPoint?
    let knuckles: [CGPoint?]
    let fingers: [[CGPoint?]]

    var hasVisiblePalm: Bool {
        wrist != nil && knuckles.compactMap { $0 }.count >= 2
    }

    init?(_ palm: PalmObservation) {
        func visible(_ joint: HandJoint) -> CGPoint? {
            guard joint.confidence >= 0.35, joint.location.x.isFinite, joint.location.y.isFinite else { return nil }
            return joint.location
        }
        wrist = visible(palm.wrist)
        knuckles = palm.fingerBases.map(visible)
        fingers = palm.fingers.map { $0.map(visible) }
        let hasVisibleFinger = self.fingers.contains { $0.contains { $0 != nil } }
        guard wrist != nil || knuckles.contains(where: { $0 != nil }) || hasVisibleFinger else { return nil }
    }
}

struct VolumeHandOverlay: Equatable {
    let palms: [VolumePalmMarks]
    let engagedWrist: CGPoint?
    let frameAspectRatio: Double
    let cameraReceivedAt: TimeInterval

    func canDraw(onFrameReceivedAt time: TimeInterval) -> Bool {
        // The camera stays responsive while Vision works. Drop old marks if
        // the displayed frame has advanced since their measurement. — GPT-6.2 Sol
        !palms.isEmpty && (0...0.15).contains(time - cameraReceivedAt)
    }

    func paths(project: (CGPoint) -> CGPoint) -> (detected: CGPath, engaged: CGPath) {
        let detected = CGMutablePath()
        let engaged = CGMutablePath()
        for palm in palms {
            let isEngaged = engagedWrist != nil && palm.wrist == engagedWrist
            let path = isEngaged ? engaged : detected

            func line(from start: CGPoint?, to end: CGPoint?) {
                guard let start, let end else { return }
                path.move(to: project(start))
                path.addLine(to: project(end))
            }

            func trace(_ joints: [CGPoint?]) {
                for (start, end) in zip(joints, joints.dropFirst()) { line(from: start, to: end) }
            }
            trace(palm.knuckles)
            for finger in palm.fingers {
                trace(finger)
                for point in finger.compactMap({ $0 }) where !palm.knuckles.contains(point) {
                    path.addEllipse(in: dot(at: project(point), radius: 2))
                }
            }
            line(from: palm.wrist, to: palm.knuckles.first ?? nil)
            line(from: palm.wrist, to: palm.knuckles.last ?? nil)
            if palm.knuckles.indices.contains(1) {
                line(from: palm.wrist, to: palm.knuckles[1])
            }
            if let wrist = palm.wrist {
                path.addEllipse(in: dot(at: project(wrist), radius: 5))
            }
            for knuckle in palm.knuckles.compactMap({ $0 }) {
                path.addEllipse(in: dot(at: project(knuckle), radius: 3))
            }
        }
        return (detected, engaged)
    }

    private func dot(at point: CGPoint, radius: CGFloat) -> CGRect {
        CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
    }
}

struct HandOutlinePreference {
    let defaults: UserDefaults

    var isVisible: Bool {
        defaults.object(forKey: Self.key) as? Bool ?? true
    }

    func save(_ isVisible: Bool) {
        defaults.set(isVisible, forKey: Self.key)
    }

    private static let key = "showsHandOutline"
}
