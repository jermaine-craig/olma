import AppKit
import SwiftUI

enum FontSmoothing {
    static func configureForProcess() {
        UserDefaults.standard.set(false, forKey: "CGFontRenderingFontSmoothingDisabled")
        UserDefaults.standard.set(2, forKey: "AppleFontSmoothing")
    }

    @MainActor
    static func apply(to view: NSView?) {
        guard let view else { return }

        view.wantsLayer = true
        view.layer?.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        view.layer?.allowsEdgeAntialiasing = true
        view.layer?.magnificationFilter = .linear
        view.layer?.minificationFilter = .linear

        for subview in view.subviews {
            apply(to: subview)
        }
    }
}

private struct FontSmoothingHost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            FontSmoothing.apply(to: view.window?.contentView)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            FontSmoothing.apply(to: nsView.window?.contentView)
        }
    }
}

extension View {
    func olmaFontSmoothing() -> some View {
        background(FontSmoothingHost().allowsHitTesting(false))
    }

    func pointerCursor() -> some View {
        onHover { hovering in
            if hovering {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
    }

    func olmaTooltip(_ text: String, edge: Edge = .top) -> some View {
        modifier(OlmaTooltipModifier(text: text, edge: edge))
    }
}

private struct OlmaTooltipLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.black.opacity(0.82))
            )
            .fixedSize()
    }
}

private struct OlmaTooltipModifier: ViewModifier {
    let text: String
    let edge: Edge
    @State private var isHovered = false
    @State private var isVisible = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                isHovered = hovering
                if hovering {
                    Task {
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        if isHovered {
                            withAnimation(.easeIn(duration: 0.12)) { isVisible = true }
                        }
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.08)) { isVisible = false }
                }
            }
            .overlay(alignment: edge == .top ? .top : .bottom) {
                if isVisible {
                    OlmaTooltipLabel(text: text)
                        .offset(y: edge == .top ? -28 : 28)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .zIndex(999)
                }
            }
    }
}

struct OlmaButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.5 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .pointerCursor()
    }
}

struct OlmaIconButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.45 : isHovered ? 0.65 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
    }
}
