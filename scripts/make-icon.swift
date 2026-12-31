// swift scripts/make-icon.swift: draws assets/AppIcon.icns.
// The hands are "sign_language" from Google's Material Symbols (Apache 2.0).
import AppKit
let hands = "M303-807q-14-10-16-26t8-30q10-14 26-16.5t30 7.5l192 144q14 10 16 26t-8 30q-10 14-26 16t-30-8L303-807Zm337 251ZM439-856q-14-10-16.5-26t7.5-30q10-14 26-16t30 8l196 146 9-69q3-24 19-41t39-21l6-1q15-2 27 6t17 22l84 283q8 27 3 55t-22 51l-41 55q-12 16-28 16t-28-9q-12-9-15.5-24t7.5-31l41-55q6-8 7-17t-1-18l-48-163-6 39q-3 23-24 32t-39-5L439-856ZM80-280q-17 0-28.5-11.5T40-320q0-17 11.5-28.5T80-360h240q17 0 28.5 11.5T360-320q0 17-11.5 28.5T320-280H80Zm40 120q-17 0-28.5-11.5T80-200q0-17 11.5-28.5T120-240h200q17 0 28.5 11.5T360-200q0 17-11.5 28.5T320-160H120Zm80 120q-17 0-28.5-11.5T160-80q0-17 11.5-28.5T200-120h400q17 0 28.5-11.5T640-160v-200q0-10-4-18t-12-14L488-494l19 35q11 20-.5 39.5T472-400H160q-17 0-28.5-11.5T120-440q0-17 11.5-28.5T160-480h244l-34-60q-12-21-9.5-44.5T380-625l4-4q11-11 25.5-11.5T436-632l236 176q23 17 35.5 42t12.5 54v200q0 50-35 85t-85 35H200Zm300-227ZM248-599q10-14 25.5-16t29.5 8q14 10 16.5 25.5T312-552q-10 14-26 16.5t-30-7.5q-14-10-16-26t8-30Zm15-88q-14-10-16-26t8-30q10-14 26-16t30 8l32 25q15 12 15.5 27t-8.5 27q-9 12-24 16t-30-7l-33-24Z"
let svg = ##"<svg xmlns="http://www.w3.org/2000/svg" width="600" height="600" viewBox="0 -960 960 960"><path fill="#fff" d="\##(hands)"/></svg>"##
let glyph = NSImage(data: Data(svg.utf8))!
let set = "build/AppIcon.iconset"
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px), box = NSRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    let c = [NSColor(srgbRed: 1, green: 0.36, blue: 0.27, alpha: 1), NSColor(srgbRed: 1, green: 0.62, blue: 0.36, alpha: 1)]
    NSGradient(colors: c)!.draw(in: NSBezierPath(roundedRect: box, xRadius: s * 0.18, yRadius: s * 0.18), angle: 60)
    glyph.draw(in: box.insetBy(dx: box.width * 0.17, dy: box.width * 0.17))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(set)/icon_\(name).png"))
}
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); p.arguments = ["-c", "icns", set, "-o", "assets/AppIcon.icns"]
try! p.run(); p.waitUntilExit(); exit(p.terminationStatus)
