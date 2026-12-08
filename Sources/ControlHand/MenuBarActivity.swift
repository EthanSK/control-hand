import ControlHandCore
import Observation

/// Keeps the menu-bar icon's observation separate from Ethan's resting-hand updates.
/// The icon only changes when a gesture starts or ends; hand/pose reports still arrive
/// at their normal rate. The old label observed every gesture-status change even when
/// its symbol stayed the same. A computed Bool still observes its underlying status.
/// Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
@MainActor
@Observable
final class MenuBarActivity {
    private(set) var hasActiveGesture = false

    func update(isMovingPointer: Bool, volumeTarget: VolumeTarget?) {
        let hasGesture = isMovingPointer || volumeTarget != nil
        guard hasGesture != hasActiveGesture else { return }
        hasActiveGesture = hasGesture
    }
}
