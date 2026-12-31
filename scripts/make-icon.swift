// swift scripts/make-icon.swift: draws assets/AppIcon.icns from assets/icon.svg.
import AppKit
// Same drawing as the website, with macOS's slightly squarer corners.
let svg = try! String(contentsOfFile: "assets/icon.svg", encoding: .utf8).replacingOccurrences(of: "rx=\"19\"", with: "rx=\"14.4\"")
let icon = NSImage(data: Data(svg.utf8))!
let set = "build/AppIcon.iconset"
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px), box = NSRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    icon.draw(in: box)
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(set)/icon_\(name).png"))
}
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); p.arguments = ["-c", "icns", set, "-o", "assets/AppIcon.icns"]
try! p.run(); p.waitUntilExit(); exit(p.terminationStatus)
