import SwiftUI

// Port of src/ui/Knob.tsx and Fader.tsx plus the shared button chip.

/// Rotary knob: drag up/right to increase, down/left to decrease. Double-tap resets.
/// A two-stop knob (e.g. Character) flips on a tap. VoiceOver can adjust it.
struct KnobView: View {
    let label: String
    @Binding var value: Int
    var defaultValue = 50
    var snap: [Int]?
    var display: String?
    var accent: Color = Palette.v3

    @State private var startValue: Int?
    @State private var moved = false
    @State private var lastTap = Date.distantPast

    private let dragRange: CGFloat = 180

    private func nearest(_ stops: [Int], _ v: Int) -> Int {
        stops.min(by: { abs($0 - v) < abs($1 - v) })!
    }

    private func emit(_ raw: Double) {
        var next = min(100, max(0, raw))
        if let stops = snap { next = Double(nearest(stops, Int(next.rounded()))) } else { next = next.rounded() }
        if Int(next) != value { value = Int(next) }
    }

    private func bump(_ dir: Int) {
        if let stops = snap {
            let i = stops.firstIndex(of: nearest(stops, value)) ?? 0
            emit(Double(stops[min(stops.count - 1, max(0, i + dir))]))
        } else {
            emit(Double(value + dir * 10))
        }
    }

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle().fill(Palette.line)
                    .overlay(Circle().stroke(Palette.line, lineWidth: 2))
                    .shadow(color: Palette.line, radius: 0, x: 0, y: 3)
                RoundedRectangle(cornerRadius: 2).fill(accent)
                    .frame(width: 3, height: 14)
                    .offset(y: -15)
                    .rotationEffect(.degrees(-135 + Double(value) / 100 * 270))
            }
            .frame(width: 48, height: 48)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if startValue == nil { startValue = value; moved = false }
                        let dy = g.translation.height, dx = g.translation.width
                        if abs(dy) + abs(dx) > 3 { moved = true }
                        if moved { emit(Double(startValue!) + Double((-dy + dx) / dragRange) * 100) }
                    }
                    .onEnded { _ in
                        defer { startValue = nil }
                        if moved { return }
                        if let stops = snap, stops.count == 2 {
                            emit(Double(abs(value - stops[0]) < abs(value - stops[1]) ? stops[1] : stops[0]))
                            return
                        }
                        let now = Date()
                        if now.timeIntervalSince(lastTap) < 0.35 { emit(Double(defaultValue)) }
                        lastTap = now
                    }
            )
            Text(label).font(.system(size: 11, weight: .semibold)).textCase(.uppercase).tracking(0.6)
                .foregroundStyle(Palette.line)
                .frame(minWidth: 88).fixedSize()
            Text(display ?? String(value)).font(.system(size: 11)).foregroundStyle(Palette.helpInk)
        }
        .frame(width: 68)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(display ?? String(value))
        .accessibilityAdjustableAction { dir in bump(dir == .increment ? 1 : -1) }
    }
}

/// Vertical fader, 0...100. Drag to set, double-tap to reset.
struct FaderView: View {
    let label: String
    @Binding var value: Int
    var defaultValue = 75
    var accent: Color = Palette.led
    var dim = false
    var height: CGFloat = 190

    @State private var startValue: Int?
    @State private var moved = false
    @State private var lastTap = Date.distantPast

    private var travel: CGFloat { height - 24 }

    private func emit(_ raw: Double) {
        let next = Int(min(100, max(0, raw)).rounded())
        if next != value { value = next }
    }

    var body: some View {
        VStack(spacing: 2) {
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 3).fill(Palette.line).frame(width: 6).padding(.vertical, 6)
                VStack { Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: 3).fill(accent)
                        .frame(width: 6, height: max(0, CGFloat(value) / 100 * travel))
                        .padding(.bottom, 12)
                }
                RoundedRectangle(cornerRadius: 5).fill(Palette.line)
                    .frame(width: 34, height: 24)
                    .overlay(Rectangle().fill(Palette.onDark).frame(width: 22, height: 2))
                    .offset(y: travel - CGFloat(value) / 100 * travel)
            }
            .frame(width: 40, height: height)
            .opacity(dim ? 0.4 : 1)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if startValue == nil { startValue = value; moved = false }
                        if abs(g.translation.height) > 3 { moved = true }
                        if moved { emit(Double(startValue!) + Double(-g.translation.height / travel) * 100) }
                    }
                    .onEnded { _ in
                        defer { startValue = nil }
                        if moved { return }
                        let now = Date()
                        if now.timeIntervalSince(lastTap) < 0.4 { emit(Double(defaultValue)) }
                        lastTap = now
                    }
            )
            Text("\(value)").font(.system(size: 10)).foregroundStyle(Palette.helpInk)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) level")
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { dir in emit(Double(value + (dir == .increment ? 5 : -5))) }
    }
}

/// Outlined button used for tabs, toggles and chips.
struct Chip: View {
    let title: String
    var on = false
    var color: Color = Palette.line
    var minHeight: CGFloat = 36
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .bold)).tracking(0.6)
                .foregroundStyle(on ? Palette.onDark : Palette.line)
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: minHeight)
                .inkSurface(on ? color : Palette.ctl, radius: 8, pressed: on)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
