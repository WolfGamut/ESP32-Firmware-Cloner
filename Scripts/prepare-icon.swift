import AppKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("Usage: prepare-icon.swift input.png output.png\n".utf8))
    exit(64)
}

let inputURL = URL(fileURLWithPath: arguments[1])
let outputURL = URL(fileURLWithPath: arguments[2])
let canvasSize = 1024
let canvas = NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize)

guard let source = NSImage(contentsOf: inputURL) else {
    FileHandle.standardError.write(Data("Could not read icon source: \(inputURL.path)\n".utf8))
    exit(66)
}

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: canvasSize,
    pixelsHigh: canvasSize,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    FileHandle.standardError.write(Data("Could not allocate output bitmap.\n".utf8))
    exit(70)
}

rep.size = NSSize(width: canvasSize, height: canvasSize)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current?.imageInterpolation = .high

NSColor.clear.setFill()
canvas.fill()

let backgroundRect = canvas.insetBy(dx: 52, dy: 52)
let backgroundPath = NSBezierPath(roundedRect: backgroundRect, xRadius: 190, yRadius: 190)
let backgroundGradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.18, green: 0.20, blue: 0.22, alpha: 1.0),
    NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.12, alpha: 1.0)
])
backgroundGradient?.draw(in: backgroundPath, angle: -90)

NSColor(calibratedWhite: 1.0, alpha: 0.10).setStroke()
backgroundPath.lineWidth = 2
backgroundPath.stroke()

let artworkScale: CGFloat = 1.42
let artworkSize = CGFloat(canvasSize) * artworkScale
let artworkRect = NSRect(
    x: (CGFloat(canvasSize) - artworkSize) / 2,
    y: (CGFloat(canvasSize) - artworkSize) / 2,
    width: artworkSize,
    height: artworkSize
)
source.draw(in: artworkRect, from: .zero, operation: .sourceOver, fraction: 1.0)

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("Could not encode output PNG.\n".utf8))
    exit(70)
}

do {
    try png.write(to: outputURL, options: .atomic)
} catch {
    FileHandle.standardError.write(Data("Could not write output PNG: \(error.localizedDescription)\n".utf8))
    exit(73)
}
