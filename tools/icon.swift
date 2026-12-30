// Draws the app's icon: swift tools/icon.swift tools/icon.icns
// The Sun with its rings, a few stars in their real colours, and a route with stops.
import AppKit

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func ink(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, alpha])!
}

func draw(_ c: CGContext, _ size: CGFloat) {
    c.scaleBy(x: size / 1024, y: size / 1024)
    // The shape that macOS wants, with air around it.
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: ink(0x000000, 0.35))
    c.addPath(tile); c.setFillColor(ink(0x07111C)); c.fillPath()
    c.restoreGState()
    c.addPath(tile); c.clip()
    let sky = CGGradient(colorsSpace: space, colors: [ink(0x17324C), ink(0x050B13)] as CFArray, locations: [0, 1])!
    c.drawRadialGradient(sky, startCenter: CGPoint(x: 512, y: 560), startRadius: 0, endCenter: CGPoint(x: 512, y: 512), endRadius: 600, options: .drawsAfterEndLocation)

    let small = size < 64
    for (i, r) in [CGFloat(130), 235, 340].enumerated() where !small || i > 0 {
        c.setStrokeColor(ink(0x8FC7F5, 0.62 - CGFloat(i) * 0.12)); c.setLineWidth(small ? 20 : 7)
        c.strokeEllipse(in: CGRect(x: 512 - r, y: 500 - r * 0.42, width: r * 2, height: r * 0.84))
    }
    func star(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ hex: Int) {
        let glow = CGGradient(colorsSpace: space, colors: [ink(hex, 0.75), ink(hex, 0)] as CFArray, locations: [0, 1])!
        c.drawRadialGradient(glow, startCenter: CGPoint(x: x, y: y), startRadius: r * 0.5, endCenter: CGPoint(x: x, y: y), endRadius: r * 2.6, options: [])
        c.setFillColor(ink(hex)); c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }
    // Each star stands on the disc, as in the app.
    func stem(_ x: CGFloat, _ y: CGFloat, _ foot: CGFloat) {
        c.setStrokeColor(ink(0x8FC7F5, 0.45)); c.setLineWidth(5); c.move(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x, y: foot)); c.strokePath()
    }
    if !small {
        for (x, y, foot) in [(CGFloat(300), CGFloat(660), CGFloat(545)), (735, 690, 560), (640, 330, 430), (355, 345, 420)] { stem(x, y, foot) }
        star(735, 690, 24, 0xBFD8FF); star(355, 345, 18, 0xFF8A50); star(610, 775, 13, 0xFFB26B); star(230, 480, 12, 0xFF8A50); star(815, 420, 13, 0xFFD2A1)
    }
    let route = [CGPoint(x: 300, y: 660), CGPoint(x: 512, y: 500), CGPoint(x: 640, y: 330), CGPoint(x: 800, y: 545)]
    c.setStrokeColor(ink(0xFFBE5C)); c.setLineWidth(small ? 44 : 20); c.setLineJoin(.round); c.setLineCap(.round)
    c.addLines(between: route); c.strokePath()
    for (i, p) in route.enumerated() where i != 1 {
        let r: CGFloat = small ? 52 : 33
        c.setFillColor(ink(0xFFBE5C)); c.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        c.setFillColor(ink(0x0B1826)); c.fillEllipse(in: CGRect(x: p.x - r * 0.5, y: p.y - r * 0.5, width: r, height: r))
    }
    star(512, 500, small ? 96 : 62, 0xFFF0C8)
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let set = FileManager.default.temporaryDirectory.appendingPathComponent("starmap-\(ProcessInfo.processInfo.processIdentifier).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: set) }
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = points * scale
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(c, CGFloat(n))
        let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: set.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", out.path]
try tool.run()
tool.waitUntilExit()
exit(tool.terminationStatus)
