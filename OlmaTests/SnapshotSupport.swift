import AppKit
import SwiftUI
import XCTest
@testable import Olma

/// Dependency-free visual snapshot testing (Phase 2 of the QA harness).
///
/// Renders a SwiftUI view to a deterministic bitmap via `ImageRenderer` and
/// compares it against a committed reference PNG under
/// `OlmaTests/__Snapshots__/`. Catches visual regressions that the
/// behaviour-level scenario suite can't see — wrong layout, spacing, labels, or
/// truncation in a state.
///
/// Bootstrapping / refreshing references:
///   OLMA_SNAPSHOT_RECORD=1 Scripts/qa/run-qa.sh SnapshotSupportTests   # (any snapshot suite)
/// When a reference doesn't exist yet, the first run records it and passes with
/// a note (commit the PNG). When `OLMA_SNAPSHOT_RECORD=1` is set, every
/// reference is rewritten. Otherwise the run verifies and fails on drift,
/// writing `<name>.failure.png` next to the reference for eyeballing.
///
/// `ImageRenderer` does not render `NSViewRepresentable` content (the pill's
/// `VisualEffectBlur`), so snapshots capture the SwiftUI layers — fills, text,
/// borders, action labels — which is exactly where layout regressions live. The
/// blur is a constant and not worth the cross-machine fragility of vibrancy.
@MainActor
enum Snapshot {
    /// Mean per-channel byte difference (0–255) tolerated before a snapshot is
    /// considered changed. Small enough to catch a moved label, loose enough to
    /// absorb sub-pixel font-AA jitter.
    static let tolerance: Double = 2.0

    static var isRecording: Bool {
        ProcessInfo.processInfo.environment["OLMA_SNAPSHOT_RECORD"] == "1"
    }

    static var snapshotsDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("__Snapshots__", isDirectory: true)
    }

    /// Render `view` and assert it matches the committed reference `named`.
    ///
    /// `usesAppKitHosting` picks the renderer:
    /// - `false` (default) → `ImageRenderer`, the real SwiftUI layout engine.
    ///   Faithful text wrapping; use for any view of pure SwiftUI.
    /// - `true` → offscreen `NSHostingView`. Needed only when the view embeds an
    ///   `NSViewRepresentable` (e.g. the pill's `VisualEffectBlur`), which
    ///   `ImageRenderer` can't draw — it would stamp an "unsupported" placeholder.
    ///   Trades faithful wrapping for representable support, so reserve it for
    ///   single-line content like the pill.
    static func assert<V: View>(
        _ view: V,
        named name: String,
        usesAppKitHosting: Bool = false,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        guard let rendered = (usesAppKitHosting ? renderViaHosting(view) : renderViaImageRenderer(view)) else {
            XCTFail("Snapshot '\(name)': ImageRenderer produced no image", file: file, line: line)
            return
        }

        let dir = snapshotsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let reference = dir.appendingPathComponent("\(name).png")

        // Record path: no reference yet, or explicit record mode.
        if isRecording || !FileManager.default.fileExists(atPath: reference.path) {
            guard let png = pngData(from: rendered) else {
                XCTFail("Snapshot '\(name)': failed to encode PNG", file: file, line: line)
                return
            }
            do {
                try png.write(to: reference)
                if !isRecording {
                    // First-time record: pass but flag so the dev commits the file.
                    XCTContext.runActivity(named: "Recorded new snapshot: \(name)") { _ in }
                }
            } catch {
                XCTFail("Snapshot '\(name)': failed to write reference: \(error)", file: file, line: line)
            }
            return
        }

        // Verify path.
        guard let referenceImage = loadCGImage(reference) else {
            XCTFail("Snapshot '\(name)': reference unreadable at \(reference.path)", file: file, line: line)
            return
        }

        let diff = compare(rendered, referenceImage)
        if diff.dimensionsDiffer {
            writeFailureArtifact(rendered, named: name)
            XCTFail(
                "Snapshot '\(name)': size changed (rendered \(diff.renderedSize), reference \(diff.referenceSize)). " +
                "Wrote \(name).failure.png. If intended, re-record with OLMA_SNAPSHOT_RECORD=1.",
                file: file, line: line
            )
            return
        }
        if diff.meanDifference > tolerance {
            writeFailureArtifact(rendered, named: name)
            XCTFail(
                "Snapshot '\(name)': changed (mean diff \(String(format: "%.2f", diff.meanDifference)) > \(tolerance)). " +
                "Wrote \(name).failure.png. If intended, re-record with OLMA_SNAPSHOT_RECORD=1.",
                file: file, line: line
            )
        }
    }

    // MARK: - Rendering

    /// Faithful SwiftUI rendering (correct text wrapping, etc.) at 2x. Cannot
    /// draw `NSViewRepresentable` content.
    private static func renderViaImageRenderer<V: View>(_ view: V) -> CGImage? {
        // Pin a fixed colour scheme so snapshots are deterministic regardless of
        // the host machine's light/dark setting (otherwise references recorded
        // on one appearance fail on the other).
        let renderer = ImageRenderer(
            content: view
                .environment(\.colorScheme, .light)
                .environment(\.isSnapshotRendering, true)
        )
        renderer.scale = 2.0
        renderer.isOpaque = false
        return renderer.cgImage
    }

    /// Offscreen `NSHostingView` in an unshown window — renders the whole AppKit
    /// tree including `NSViewRepresentable`s like the pill's blur. Note: its
    /// sizing mis-measures non-`fixedSize` wrapping text as a single line, so use
    /// it only for single-line content. The window is never ordered front.
    private static func renderViaHosting<V: View>(_ view: V) -> CGImage? {
        // Pin a fixed appearance (both the SwiftUI colour scheme and the AppKit
        // NSAppearance, since this path draws materials/vibrancy) so snapshots
        // don't flip with the host machine's light/dark setting.
        let hosting = NSHostingView(
            rootView: view
                .environment(\.colorScheme, .light)
                .environment(\.isSnapshotRendering, true)
        )
        hosting.appearance = NSAppearance(named: .aqua)
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.layoutSubtreeIfNeeded()
        var size = hosting.intrinsicContentSize
        if size.width < 1 || size.height < 1 { size = hosting.fittingSize }
        if size.width < 1 || size.height < 1 { size = CGSize(width: 240, height: 80) }

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return rep.cgImage
    }

    private static func pngData(from image: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .png, properties: [:])
    }

    private static func loadCGImage(_ url: URL) -> CGImage? {
        guard let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data) else { return nil }
        return rep.cgImage
    }

    private static func writeFailureArtifact(_ image: CGImage, named name: String) {
        guard let png = pngData(from: image) else { return }
        try? png.write(to: snapshotsDirectory.appendingPathComponent("\(name).failure.png"))
    }

    // MARK: - Pixel comparison

    private struct Diff {
        let dimensionsDiffer: Bool
        let meanDifference: Double
        let renderedSize: String
        let referenceSize: String
    }

    private static func compare(_ a: CGImage, _ b: CGImage) -> Diff {
        let sizeA = "\(a.width)x\(a.height)"
        let sizeB = "\(b.width)x\(b.height)"
        guard a.width == b.width, a.height == b.height else {
            return Diff(dimensionsDiffer: true, meanDifference: .infinity, renderedSize: sizeA, referenceSize: sizeB)
        }
        guard let bytesA = rgbaBytes(a), let bytesB = rgbaBytes(b), bytesA.count == bytesB.count else {
            return Diff(dimensionsDiffer: true, meanDifference: .infinity, renderedSize: sizeA, referenceSize: sizeB)
        }
        var total: Double = 0
        for i in 0..<bytesA.count {
            total += Double(abs(Int(bytesA[i]) - Int(bytesB[i])))
        }
        return Diff(
            dimensionsDiffer: false,
            meanDifference: total / Double(bytesA.count),
            renderedSize: sizeA,
            referenceSize: sizeB
        )
    }

    /// Draw into a known RGBA8 context so two images are byte-comparable
    /// regardless of their source colour space or alpha layout.
    private static func rgbaBytes(_ image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
        guard let context = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}
