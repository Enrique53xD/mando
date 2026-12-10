import AppKit

// Mando logo: the macOS cursor arrow as a single soft white shape (like the Racha flame),
// on a transparent 600x600 canvas (same format as the Zoundry icon layer).
let size: CGFloat = 600
let out = CommandLine.arguments[1]
let r = CGFloat(Double(CommandLine.arguments[2]) ?? 22)

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// Cursor outline in 11.2 x 18.4 units (y pointing down), like the system arrow.
let raw: [(CGFloat, CGFloat)] = [(0, 0), (0, 16), (3.7, 12.6), (6.1, 18.4), (9.0, 17.2), (6.6, 11.6), (11.2, 11.6)]
let unit: CGFloat = 23
let w = 11.2 * unit, h = 18.4 * unit
// Optical centering: nudged right because the arrow's weight sits on the left.
let ox = (size - w) / 2 + 12, oy = (size - h) / 2
let pts = raw.map { CGPoint(x: ox + $0.0 * unit, y: size - (oy + $0.1 * unit)) }

// Each corner is rounded with a tangent arc: works for both outer and inner ones.
// The tip gets a larger radius; the stem joints a smaller one so it doesn't get thin.
let radii: [CGFloat] = [r * 1.3, r, r * 0.35, r * 0.9, r * 0.9, r * 0.35, r]
let path = CGMutablePath()
let n = pts.count
let start = CGPoint(x: (pts[n - 1].x + pts[0].x) / 2, y: (pts[n - 1].y + pts[0].y) / 2)
path.move(to: start)
for i in 0..<n {
    path.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % n], radius: radii[i])
}
path.closeSubpath()
ctx.addPath(path)
ctx.setFillColor(NSColor.white.cgColor)
ctx.fillPath()

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
