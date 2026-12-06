struct ControlHandFeatures {
    let pointerControlsAvailable: Bool

    init(arguments: [String]) {
        // The parked pointer mode is opt-in for this launch. Saved settings cannot enable it. — GPT-6.2 Sol
        pointerControlsAvailable = arguments.contains("--enable-pointer-controls")
    }
}
