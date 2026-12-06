// Renders Resources/AppIcon.svg into icon-<size>.png files for scripts/build.sh, which turns
// them into the app's .icns. Usage: swift scripts/make-icon.swift <output-directory> — Claude Opus 5.5
import AppKit
import Foundation

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let source = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources/AppIcon.svg")
guard let icon = NSImage(contentsOf: source) else {
    fatalError("Could not load the app icon at \(source.path)")
}
icon.cacheMode = .never
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

for size in [16, 32, 64, 128, 256, 512, 1024] {
    // Explicit pixel sizes keep the output independent of the connected display's scale.
    guard let representation = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
        fatalError("Could not create a \(size)px bitmap")
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: representation)
    NSGraphicsContext.current?.imageInterpolation = .high
    icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
    NSGraphicsContext.restoreGraphicsState()
    guard let png = representation.representation(using: .png, properties: [:]) else {
        fatalError("Could not encode the \(size)px icon")
    }
    try png.write(to: destination.appendingPathComponent("icon-\(size).png"))
}
