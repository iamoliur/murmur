import AppKit
import SwiftUI

/// Local view state. The Command Line Tools toolchain has no SwiftUI macro plugin,
/// so `@State` is unavailable; `@StateObject` with this box does the same job.
final class Local<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

/// A thin, native-feeling slider: 4 pt track, thumb that appears on hover or drag,
/// optional centre detent with trackpad haptics, and full VoiceOver support.
struct LevelSlider: View {
    @Binding var value: Double
    var label: String
    var valueText: String? = nil
    var detent: Double? = nil

    @StateObject private var dragging = Local(false)
    @StateObject private var hovering = Local(false)
    @StateObject private var snapped = Local(false)
    private let thumb: CGFloat = 14

    var body: some View {
        GeometryReader { geo in
            let usable = max(geo.size.width - thumb, 1)
            let x = thumb / 2 + usable * value
            let fill = usable * value + thumb / 2 * min(value * 20, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.14)).frame(height: 4)
                if let d = detent {
                    // Centre-zero control: the fill grows outward from the notch.
                    let lo = min(d, value), hi = max(d, value)
                    Capsule().fill(Color.accentColor)
                        .frame(width: usable * (hi - lo), height: 4)
                        .offset(x: thumb / 2 + usable * lo)
                } else {
                    Capsule().fill(Color.accentColor).frame(width: fill, height: 4)
                }
                if let d = detent {
                    Capsule().fill(Color.primary.opacity(0.28))
                        .frame(width: 1.5, height: 9)
                        .offset(x: thumb / 2 + usable * d - 0.75)
                }
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                    .frame(width: thumb, height: thumb)
                    .scaleEffect(dragging.value ? 1.12 : 1)
                    .offset(x: x - thumb / 2)
                    .opacity(dragging.value || hovering.value ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging.value = true
                        update(to: (g.location.x - thumb / 2) / usable)
                    }
                    .onEnded { _ in dragging.value = false }
            )
        }
        .frame(height: 22)
        .onHover { hovering.value = $0 }
        .animation(.easeOut(duration: 0.12), value: dragging.value)
        .animation(.easeOut(duration: 0.12), value: hovering.value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(valueText ?? "\(Int((value * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(1, value + 0.05)
            case .decrement: value = max(0, value - 0.05)
            @unknown default: break
            }
        }
    }

    private func update(to raw: Double) {
        var v = min(max(raw, 0), 1)
        var hit = false
        if let d = detent, abs(v - d) < 0.04 { v = d; hit = true }
        if v < 0.025 { v = 0; hit = true }
        if v > 0.985 { v = 1; hit = true }
        if hit && !snapped.value {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        }
        snapped.value = hit
        value = v
    }
}

/// Subtle press feedback for the round play button and chips.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
