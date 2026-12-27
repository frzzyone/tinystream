// Draws the app icon: swift icon.swift Assets.xcassets/AppIcon.appiconset
import AppKit
let dir = CommandLine.arguments[1]
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
func draw(_ px: Int, mac: Bool) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px), inset = mac ? s * 0.1 : 0
    let tile = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset), w = tile.width
    let shape = NSBezierPath(roundedRect: tile, xRadius: mac ? w * 0.225 : 0, yRadius: mac ? w * 0.225 : 0)
    NSGradient(starting: rgb(35, 27, 69), ending: rgb(14, 10, 32))!.draw(in: shape, angle: -90)
    // Ten dots in rows of 4-3-2-1 form a play button.
    let pitch = w * 0.167, radius = w * 0.0683, step = pitch * CGFloat(3).squareRoot() / 2
    // Centred by eye: between the middle of the outer edges (1.5 steps) and of the area (1 step).
    let left = tile.midX - step * 1.335
    for (row, color) in [rgb(124, 92, 255), rgb(212, 92, 177), rgb(255, 125, 120), rgb(255, 190, 84)].enumerated() {
        color.set()
        for dot in 0..<(4 - row) {
            let x = left + CGFloat(row) * step, y = tile.midY + (CGFloat(dot) - CGFloat(3 - row) / 2) * pitch
            NSBezierPath(ovalIn: NSRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)).fill()
        }
    }
    // The App Store rejects an iOS icon that has an alpha channel.
    let image = mac ? rep.cgImage! : {
        let flat = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        flat.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: px, height: px))
        return flat.makeImage()!
    }()
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(mac ? "mac" : "ios")-\(px).png"))
}
try draw(1024, mac: false)
for px in [16, 32, 64, 128, 256, 512, 1024] { try draw(px, mac: true) }
