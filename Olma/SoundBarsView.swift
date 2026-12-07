import SwiftUI

struct SoundBarsView: View {
    enum Style {
        case soundBars    // dotm-square-18: equalizer bars (recording)
        case helix        // dotm-square-17: single helix sweep (transcribing)
        case doubleHelix  // dotm-square-15: double helix with bridges (formatting)
    }

    var style: Style = .soundBars
    var color: Color = .white
    var dotSize: CGFloat = 5
    var gap: CGFloat = 2
    var isAnimating: Bool = true

    // Initialised to 1 so the bars render at full opacity on the very first paint.
    // Without this, SwiftUI catches the 0 → 1 transition with the parent's implicit
    // animation modifier and the pill flashes faded for ~250 ms on first show.
    @State private var activation: Double = 1

    private var cycleDuration: Double {
        switch style {
        case .soundBars:  return 1.75 / 1.35
        case .helix:      return 1.6 / 2.5
        case .doubleHelix: return 1.6 / 1.25
        }
    }

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let phase = t.truncatingRemainder(dividingBy: cycleDuration) / cycleDuration
            canvas(phase: phase)
        }
        .onChange(of: isAnimating) {
            withAnimation(.easeInOut(duration: 0.25)) {
                activation = isAnimating ? 1 : 0
            }
        }
        .onAppear {
            activation = isAnimating ? 1 : 0
        }
    }

    private func canvas(phase: Double) -> some View {
        VStack(spacing: gap) {
            ForEach(0..<5, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<5, id: \.self) { col in
                        Circle()
                            .fill(color)
                            .frame(width: dotSize, height: dotSize)
                            .opacity(opacity(row: row, col: col, phase: phase))
                    }
                }
            }
        }
    }

    private func opacity(row: Int, col: Int, phase: Double) -> Double {
        switch style {
        case .soundBars:  return soundBarsOpacity(row: row, col: col, phase: phase)
        case .helix:      return helixOpacity(row: row, col: col, phase: phase)
        case .doubleHelix: return doubleHelixOpacity(row: row, col: col, phase: phase)
        }
    }

    private func soundBarsOpacity(row: Int, col: Int, phase: Double) -> Double {
        let t = phase * 24.0
        let colPhase = t * 0.52 + Double(col) * 1.15
        let rawLevel = 1.0 + ((sin(colPhase) + 1.0) / 2.0) * 4.0
        let level = max(1, min(5, Int(rawLevel.rounded())))
        let topLitRow = 5 - level

        let animated: Double
        if row > topLitRow { animated = 0.94 }
        else if row == topLitRow { animated = 1.0 }
        else { animated = 0.08 }

        return 0.08 + (animated - 0.08) * activation
    }

    private func helixOpacity(row: Int, col: Int, phase: Double) -> Double {
        let stepCount = 20.0
        let loopRadians = (Double.pi * 2) / (stepCount - 1)
        let t = phase * stepCount
        let rowPhase = t * loopRadians + Double(row) * 1.24
        let strandCol = Int((2.0 + 2.0 * sin(rowPhase)).rounded())

        let animated: Double
        if col == strandCol { animated = 1.0 }
        else if abs(col - strandCol) == 1 { animated = 0.24 }
        else { animated = 0.08 }

        return 0.08 + (animated - 0.08) * activation
    }

    private func doubleHelixOpacity(row: Int, col: Int, phase: Double) -> Double {
        let rowPhase = phase * 2.0 * 2.0 * Double.pi + Double(row) * 1.24
        let left = Int((1.0 + sin(rowPhase)).rounded())
        let right = 4 - left
        let bridgeOn = cos(rowPhase * 2) > 0.82

        let animated: Double
        if col == left || col == right { animated = 1.0 }
        else if bridgeOn && col > left && col < right { animated = 0.58 }
        else if abs(col - left) == 1 || abs(col - right) == 1 { animated = 0.24 }
        else { animated = 0.08 }

        return 0.08 + (animated - 0.08) * activation
    }
}
