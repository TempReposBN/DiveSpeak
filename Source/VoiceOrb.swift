import SwiftUI

/// The only running clock in the orb is active while preparing or playing audio.
/// The layer stays at the same center as its artwork changes size.
struct VoiceOrb: View {
    @ObservedObject var speech: Speech
    let reading: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovering = false

    var body: some View {
        let playing = speech.status == "Speaking"
        let preparing = speech.settingUp || speech.status == "Loading…" || (speech.speaking && !playing)
        let animate = !reduceMotion && (playing || preparing)
        let diameter: CGFloat = speech.speaking ? 46 : (reading ? 40 : 36)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animate)) { tick in
            let time = animate ? tick.date.timeIntervalSinceReferenceDate : 0
            let level = playing ? (reduceMotion ? 0.48 : speech.orbLevel(at: tick.date)) : 0
            OrbGlass(phase: time * (preparing ? 2.8 : 1.75), level: level,
                     preparing: preparing, opaque: opaque, contrast: contrast == .increased)
                .scaleEffect(1 + 0.09 * level)
        }
        .frame(width: 48, height: 48)
        .overlay {
            if reading {
                Circle().strokeBorder(.white, lineWidth: 1)
                    .background(Circle().fill(Color(nsColor: .systemGreen)))
                    .frame(width: 12, height: 12).offset(x: 16, y: -16)
            }
            if speech.problem != nil {
                Image(systemName: "exclamationmark.circle.fill")
                    .symbolRenderingMode(.palette).foregroundStyle(.white, .orange)
                    .font(.system(size: 19, weight: .bold))
                    .shadow(color: .black.opacity(0.28), radius: 1)
            }
        }
        .scaleEffect((diameter + (hovering && !reduceMotion ? 3 : 0)) / 48)
        .shadow(color: Color(rgb: 0x29368B).opacity(0.24), radius: 3, y: 2)
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.76), value: diameter)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
        .frame(width: 54, height: 54)
        .contentShape(Circle())
        .onHover { hovering = $0 }
        .accessibilityHidden(true)
    }
}

/// Vector glass with two opposing folds of light. Coordinates are in a
/// 100-unit circle so the refractions stay sharp at either display scale.
struct OrbGlass: View {
    let phase: Double
    let level: Double
    let preparing: Bool
    let opaque: Bool
    let contrast: Bool

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 100)
            let disk = Path(ellipseIn: CGRect(x: 1, y: 1, width: 98, height: 98))
            let center = CGPoint(x: 50, y: 50)
            let drift = sin(phase)
            let swell = cos(phase * 2) * level
            context.fill(disk, with: .linearGradient(Gradient(colors: [
                Color(rgb: 0xD4F5FF), Color(rgb: 0x395BF0), Color(rgb: 0x19117B),
                Color(rgb: 0x6630DB), Color(rgb: 0xDFC9FF)
            ]), startPoint: CGPoint(x: 27, y: 2), endPoint: CGPoint(x: 70, y: 99)))
            context.clip(to: disk)
            func light(_ x: Double, _ y: Double, _ radius: Double, _ color: Color) {
                context.fill(disk, with: .radialGradient(Gradient(colors: [color, color.opacity(0)]),
                    center: CGPoint(x: x, y: y), startRadius: 0, endRadius: radius))
            }
            light(14, 40 + 12 * drift, 48, Color(rgb: 0x1ADEFF))
            light(78, 18 - 9 * drift, 46, Color(rgb: 0x9750FF))
            light(82, 74 + 11 * drift, 45, Color(rgb: 0xFD88F6))
            light(32, 86, 38, Color(rgb: 0x1375FF))
            // A broad, shaded band below each crest gives it depth. The
            // white thread along its top stays thin even on the idle orb.
            func fold(_ from: Double, _ first: Double, _ second: Double, _ to: Double,
                      _ tint: Color, _ reverse: Bool) {
                var crest = Path()
                crest.move(to: CGPoint(x: -5, y: from))
                crest.addCurve(to: CGPoint(x: 105, y: to),
                               control1: CGPoint(x: 38 + 12 * drift, y: first),
                               control2: CGPoint(x: 61 - 12 * drift, y: second))
                let top = reverse ? 0.0 : 100.0
                var band = crest
                band.addLine(to: CGPoint(x: 105, y: top))
                band.addLine(to: CGPoint(x: -5, y: top))
                band.closeSubpath()
                let start = CGPoint(x: 50, y: reverse ? 65 : 34)
                let end = CGPoint(x: 50, y: top)
                context.fill(band, with: .linearGradient(Gradient(colors: [
                    .white.opacity(0.83), tint.opacity(0.60), tint.opacity(0)
                ]), startPoint: start, endPoint: end))
                context.stroke(crest, with: .linearGradient(Gradient(colors: [
                    .white.opacity(0), .white.opacity(0.88), .white.opacity(0.16)
                ]), startPoint: CGPoint(x: 4, y: 50), endPoint: CGPoint(x: 96, y: 50)), lineWidth: 1.55)
            }
            fold(69, 81 + 24 * swell, 5 + 24 * drift - level * 20, 42, Color(rgb: 0x8373FF), true)
            fold(28, 14 - drift * 20, 99 - swell * 42, 54, Color(rgb: 0x28DFFF), false)
            light(45 + 7 * drift, 49 + 9 * swell, 21 + level * 18, .white.opacity(0.93))
            // Fresnel rim, upper reflection and a small patch of transmitted light.
            context.fill(disk, with: .radialGradient(Gradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: Color(rgb: 0x190E87).opacity(0.44), location: 0.68),
                .init(color: .white.opacity(0.58), location: 1)
            ]), center: center, startRadius: 36, endRadius: 50))
            light(26, 12, 26, .white.opacity(0.86))
            light(65, 97, 24, .white.opacity(0.64))
            var reflection = Path()
            reflection.move(to: CGPoint(x: 12, y: 31))
            reflection.addQuadCurve(to: CGPoint(x: 52, y: 5), control: CGPoint(x: 24, y: 5))
            context.stroke(reflection, with: .linearGradient(Gradient(colors: [
                .white.opacity(0), .white, .white.opacity(0)
            ]), startPoint: CGPoint(x: 12, y: 31), endPoint: CGPoint(x: 52, y: 5)), lineWidth: 3)
            context.stroke(disk, with: .color(.white.opacity(contrast ? 1 : 0.68)), lineWidth: contrast ? 6 : 3)
            if preparing {
                var arc = Path()
                arc.addArc(center: center, radius: 43, startAngle: .radians(phase),
                           endAngle: .radians(phase + 1.7), clockwise: false)
                context.stroke(arc, with: .color(.white), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            }
        }
        .opacity(opaque || contrast ? 1 : 0.94)
    }
}
