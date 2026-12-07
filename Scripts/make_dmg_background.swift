import AppKit

// Renders the DMG install-window background: clean white with a small light arrow pointing from the app
// (left) to the Applications alias (right). Drawn to match the Finder layout — a 640x400-point window
// with the app icon centred at (160,200) and Applications at (480,200).
//
// Usage: swift make_dmg_background.swift <scale> <out.png>   (scale 1 or 2 for retina)

let arguments = CommandLine.arguments
let scale = CGFloat(arguments.count > 1 ? (Double(arguments[1]) ?? 1) : 1)
let outPath = arguments.count > 2 ? arguments[2] : "dmg-background.png"

let width: CGFloat = 640
let height: CGFloat = 400

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(width * scale),
    pixelsHigh: Int(height * scale),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else { fatalError("could not create bitmap") }
rep.size = NSSize(width: width, height: height)

// rep.size is the POINT size (640x400) while the pixel buffer is `scale`x larger, so the context is
// already a hi-dpi context: draw in 640x400 points and the 2x buffer is filled at 2x automatically.
// (Do NOT scaleBy(scale) here — that double-scales and pushes everything but the full-bleed fill off
// the canvas, which is why @2x kept coming out blank.)
let context = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = context

// Background — clean white, so the window reads as a native macOS installer rather than Olma's brand.
NSColor(calibratedWhite: 0.985, alpha: 1).setFill()
NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()

// A small, light, solid arrow centred between the two icons (centres at x=160 and x=480; y=200 is the
// icon centre, which in this bottom-left space is also the window's vertical centre). Drawn as one
// filled polygon so it reads solid, not hairline.
let arrowY: CGFloat = 200
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 308, y: arrowY + 3.5))   // shaft top-left
arrow.line(to: NSPoint(x: 324, y: arrowY + 3.5))   // shaft top-right
arrow.line(to: NSPoint(x: 324, y: arrowY + 8))     // head upper shoulder
arrow.line(to: NSPoint(x: 333, y: arrowY))         // tip
arrow.line(to: NSPoint(x: 324, y: arrowY - 8))     // head lower shoulder
arrow.line(to: NSPoint(x: 324, y: arrowY - 3.5))   // shaft bottom-right
arrow.line(to: NSPoint(x: 308, y: arrowY - 3.5))   // shaft bottom-left
arrow.close()
NSColor(calibratedWhite: 0.74, alpha: 1).setFill()
arrow.fill()

// Caption header, centred near the top (bottom-left origin → high y). System font (SF) so the window
// reads as a native macOS installer. Crisp on Retina thanks to the @2x render above.
let caption = "Drag Olma to Applications"
let paragraph = NSMutableParagraphStyle()
paragraph.alignment = .center
let attributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 13, weight: .regular),
    .foregroundColor: NSColor(calibratedRed: 0.557, green: 0.557, blue: 0.576, alpha: 1), // ~secondary label
    .paragraphStyle: paragraph,
]
let attributed = NSAttributedString(string: caption, attributes: attributes)
let textSize = attributed.size()
attributed.draw(at: NSPoint(x: (width - textSize.width) / 2, y: 322))

context.flushGraphics()
guard let data = rep.representation(using: .png, properties: [:]) else { fatalError("png encode failed") }
try! data.write(to: URL(fileURLWithPath: outPath))
