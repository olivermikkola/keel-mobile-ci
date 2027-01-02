import SwiftUI
import UIKit
#if canImport(KeelHarness)
import KeelHarness
#endif

/// Self-contained preview slot above the composer. Keeping its state and
/// `onChange` handlers here keeps `LocalChatView.chatScreen` well inside the
/// Swift compiler's type-check budget and preserves `LiveVisualCardView`
/// identity while typing through partial input.
struct LiveVisualPreviewSlot: View {
    let draft: String
    let enabled: Bool
    @Binding var active: Bool

    @State private var currentCard: LiveVisualCard?

    var body: some View {
        Group {
            if let card = currentCard, enabled {
                LiveVisualCardView(card: card, isPreview: true)
                    .padding(.horizontal)
                    .padding(.bottom, 4)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear { sync() }
        .onChange(of: draft) { _, _ in sync() }
        .onChange(of: enabled) { _, _ in sync() }
    }

    private func sync() {
        let next: LiveVisualCard? = enabled
            ? LiveVisualCard.preview(draft: draft, previous: currentCard)
            : nil
        let wasShown = currentCard != nil
        let willShow = next != nil
        if next != currentCard {
            if wasShown != willShow {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    currentCard = next
                }
            } else {
                currentCard = next
            }
        }
        if active != willShow {
            active = willShow
        }
    }
}

/// Shared particle-morphing visual card used both above the composer while
/// typing (`isPreview == true`) and saved inside the chat transcript
/// (`isPreview == false`). Runs purely in SwiftUI `Canvas` with zero LLM cost.
struct LiveVisualCardView: View {
    let card: LiveVisualCard
    let isPreview: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var engine = ParticleMorphEngine()
    @State private var copiedHex: String?
    @State private var settleTask: Task<Void, Never>?
    @State private var morphing = false
    @State private var renderRevision = 0

    private var isDark: Bool { colorScheme == .dark }
    private var cardHeight: CGFloat { isPreview ? 178 : 232 }

    private var isWorldClockPreview: Bool {
        if isPreview, case .worldClock = card.kind { return true }
        return false
    }

    private var needsAmbientMotion: Bool {
        guard isPreview else { return false }
        switch card.kind {
        case .distance, .color: return true
        case .plot(let plot): return plot.is3D
        case .worldClock(let clock): return clock.isNight || clock.isTwilight
        case .billSplit, .math, .unitConversion: return false
        }
    }

    private var pauseAnimationTimeline: Bool {
        if scenePhase != .active { return true }
        if reduceMotion { return true }
        return !needsAmbientMotion && !morphing
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            backgroundView
            particleCanvas
            if !isColorSwatch {
                LinearGradient(
                    colors: [Color.clear, scrimColor.opacity(0.68)],
                    startPoint: UnitPoint(x: 0.5, y: 0.45),
                    endPoint: UnitPoint(x: 0.5, y: 1.0)
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            textOverlay
        }
        .frame(height: cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .shadow(color: .black.opacity(isDark ? 0.28 : 0.08), radius: 10, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(isPreview ? "liveVisualPreviewCard" : "savedVisualCard")
        .onAppear {
            engine.retarget(for: card, isDark: isDark, snap: reduceMotion || !isPreview)
            scheduleSettleIfNeeded()
        }
        .onChange(of: card) { _, newCard in
            copiedHex = nil
            engine.retarget(for: newCard, isDark: isDark, snap: reduceMotion || !isPreview)
            renderRevision &+= 1
            scheduleSettleIfNeeded()
        }
        .onChange(of: colorScheme) { _, newScheme in
            engine.retarget(for: card, isDark: newScheme == .dark, snap: true)
            renderRevision &+= 1
        }
        .onDisappear {
            settleTask?.cancel()
            settleTask = nil
        }
    }

    @ViewBuilder
    private var particleCanvas: some View {
        if !isPreview {
            // Committed transcript cards render statically with no TimelineView.
            Canvas { graphics, size in
                let _ = renderRevision
                let elapsed = engine.step(
                    at: Date(),
                    clockDate: Date(),
                    card: card,
                    isPreview: false,
                    isDark: isDark,
                    reduceMotion: true
                )
                drawScene(
                    in: &graphics,
                    size: size,
                    elapsed: elapsed,
                    reduceMotion: true
                )
            }
            .accessibilityHidden(true)
        } else if isWorldClockPreview {
            // Independent periodic timeline keeps preview clock hands live even
            // when Reduce Motion is enabled, without 60 fps redraws.
            TimelineView(.periodic(from: .now, by: reduceMotion ? 15.0 : 1.0)) { clockContext in
                animatedCanvas(clockDate: clockContext.date)
            }
            .accessibilityHidden(true)
        } else {
            animatedCanvas(clockDate: nil)
                .accessibilityHidden(true)
        }
    }

    private func animatedCanvas(clockDate: Date?) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: pauseAnimationTimeline)) { context in
            let renderDate = clockDate ?? context.date
            Canvas { graphics, size in
                let _ = renderRevision
                let elapsed = engine.step(
                    at: context.date,
                    clockDate: renderDate,
                    card: card,
                    isPreview: isPreview,
                    isDark: isDark,
                    reduceMotion: reduceMotion
                )
                drawScene(
                    in: &graphics,
                    size: size,
                    elapsed: elapsed,
                    reduceMotion: reduceMotion
                )
            }
        }
    }

    @ViewBuilder
    private var textOverlay: some View {
        if isWorldClockPreview {
            TimelineView(.periodic(from: .now, by: reduceMotion ? 15.0 : 1.0)) { clockContext in
                textContent(display: displayText(at: clockContext.date))
            }
        } else {
            textContent(display: (card.headline, card.subtitle, card.detail))
        }
    }

    private func textContent(display: (headline: String, subtitle: String, detail: String?)) -> some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(display.headline)
                    .font(.system(size: isPreview ? 28 : 34, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(primaryTextColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                Text(display.subtitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(1)
                if let detail = display.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(secondaryTextColor.opacity(0.85))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if case .color(let swatch) = card.kind {
                copyHexButton(swatch)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var isColorSwatch: Bool {
        if case .color = card.kind { return true }
        return false
    }

    private func displayText(at date: Date) -> (headline: String, subtitle: String, detail: String?) {
        guard isPreview, case .worldClock(let clock) = card.kind,
              let tz = TimeZone(identifier: clock.timeZoneID) else {
            return (card.headline, card.subtitle, card.detail)
        }
        let live = LiveVisualCard.worldClockState(cityName: clock.cityName, timeZone: tz, now: date)
        let sub = clock.cityName.map { "\(live.relativeDay), in \($0)" } ?? "where you are"
        return (live.formattedTime, sub, live.utcOffsetLabel)
    }

    private func copyHexButton(_ swatch: LiveVisualCard.ColorSwatch) -> some View {
        let isCopied = copiedHex == swatch.hex
        let fg = swatch.prefersDarkText ? Color.black : Color.white
        return Button {
            let hex = swatch.hex
            Task.detached(priority: .userInitiated) { UIPasteboard.general.string = hex }
            copiedHex = hex
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                if copiedHex == hex { copiedHex = nil }
            }
        } label: {
            Label(isCopied ? "Copied" : "Copy", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                .font(.caption.weight(.semibold))
                .foregroundStyle(fg)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(fg.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCopied ? "Hex color copied" : "Copy hex color \(swatch.hex)")
        .accessibilityIdentifier("copySwatchHex")
    }

    private func scheduleSettleIfNeeded() {
        settleTask?.cancel()
        if reduceMotion || !isPreview {
            morphing = false
            return
        }
        morphing = true
        settleTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled {
                morphing = false
            }
        }
    }

    // MARK: - Drawing

    private func drawScene(
        in graphics: inout GraphicsContext,
        size: CGSize,
        elapsed: Double,
        reduceMotion: Bool
    ) {
        let w = Double(size.width)
        let h = Double(size.height)
        guard w > 8, h > 8 else { return }

        let isDistance: Bool
        let is3DPlot: Bool
        switch card.kind {
        case .distance: isDistance = true; is3DPlot = false
        case .plot(let plot): isDistance = false; is3DPlot = plot.is3D
        default: isDistance = false; is3DPlot = false
        }

        let maxExtent: Double
        if isDistance { maxExtent = 1.15 }
        else if is3DPlot { maxExtent = 1.12 }
        else { maxExtent = 0.96 }

        let stage = LiveVisualParticles.stageFrame(width: w, height: h, isPreview: isPreview, maxExtent: maxExtent)
        let centerX = isColorSwatch ? w * 0.50 : stage.centerX
        let centerY = isColorSwatch ? h * 0.48 : stage.centerY
        let scale = isColorSwatch ? min(w * 0.46, h * 0.46) : stage.scale

        let yaw: Double
        let pitch: Double
        if isDistance {
            yaw = reduceMotion ? 0.0 : sin(elapsed * 0.55) * 0.24
            pitch = -0.10
        } else if is3DPlot {
            yaw = reduceMotion ? 0.48 : 0.48 + elapsed * 0.38
            pitch = 0.46
        } else {
            yaw = 0
            pitch = 0
        }

        // Static detail backdrop layers for richer continents and connected curves.
        if case .distance = card.kind {
            drawGlobeBackdrop(in: &graphics, centerX: centerX, centerY: centerY, scale: scale, yaw: yaw, pitch: pitch)
        } else if case .plot(let plot) = card.kind {
            if plot.is3D {
                draw3DPlotContours(in: &graphics, plot: plot, centerX: centerX, centerY: centerY, scale: scale, yaw: yaw, pitch: pitch)
            } else {
                draw2DPlotCurve(in: &graphics, plot: plot, centerX: centerX, centerY: centerY, scale: scale)
            }
        }

        let particles = engine.particles
        let arcPulse = (elapsed * 0.85).truncatingRemainder(dividingBy: 1.0)

        for idx in particles.indices {
            let p = particles[idx]
            if p.a < 0.02 { continue }

            var px = p.x
            var py = p.y
            var alpha = p.a
            var rad = p.radius

            if isDistance || is3DPlot {
                let proj = LiveVisualParticles.project3D(x: px, y: py, z: p.z, yaw: yaw, pitch: pitch)
                px = proj.x
                py = proj.y
                rad *= max(0.58, min(1.28, proj.scale))
                if isDistance && proj.z < -0.05 && p.motion != 4 {
                    alpha *= 0.20
                }
            } else if !reduceMotion {
                switch p.motion {
                case 2:
                    alpha *= 0.60 + 0.40 * sin(elapsed * 2.2 + Double(idx) * 1.37)
                case 3:
                    px += sin(elapsed * 1.6 + py * 5.0 + Double(idx % 7) * 0.6) * 0.024
                default:
                    px += sin(elapsed * 1.1 + Double(idx) * 0.31) * 0.005
                    py += cos(elapsed * 1.0 + Double(idx) * 0.29) * 0.005
                }
            }

            if !reduceMotion && p.motion == 4 {
                let t = Double(idx % 96) / 96.0
                let d = abs(t - arcPulse)
                let boost = max(0.0, 1.0 - min(d, 1.0 - d) * 8.0)
                rad += boost * 1.3
                alpha = min(1.0, alpha + boost * 0.2)
            }

            let sx = centerX + px * scale
            let sy = centerY + py * scale
            if sx < -8 || sx > w + 8 || sy < -8 || sy > h + 8 { continue }

            let diameter = rad * 2.0
            let rect = CGRect(x: sx - rad, y: sy - rad, width: diameter, height: diameter)
            let color = Color(red: p.r, green: p.g, blue: p.b).opacity(max(0, min(1, alpha)))
            graphics.fill(Path(ellipseIn: rect), with: .color(color))
        }
    }

    private func drawGlobeBackdrop(
        in graphics: inout GraphicsContext,
        centerX: Double,
        centerY: Double,
        scale: Double,
        yaw: Double,
        pitch: Double
    ) {
        let backdrop = engine.globeBackdrop
        guard let sample = backdrop.first else { return }
        var frontPath = Path()
        var backPath = Path()
        for p in backdrop {
            let proj = LiveVisualParticles.project3D(x: p.x, y: p.y, z: p.z, yaw: yaw, pitch: pitch)
            let sx = centerX + proj.x * scale
            let sy = centerY + proj.y * scale
            let rad = p.radius * max(0.65, min(1.2, proj.scale))
            let rect = CGRect(x: sx - rad, y: sy - rad, width: rad * 2.0, height: rad * 2.0)
            if proj.z < -0.05 {
                backPath.addEllipse(in: rect)
            } else {
                frontPath.addEllipse(in: rect)
            }
        }
        let baseColor = Color(red: sample.r, green: sample.g, blue: sample.b)
        graphics.fill(backPath, with: .color(baseColor.opacity(sample.a * 0.16)))
        graphics.fill(frontPath, with: .color(baseColor.opacity(sample.a)))
    }

    private func draw3DPlotContours(
        in graphics: inout GraphicsContext,
        plot: LiveVisualCard.FunctionPlot,
        centerX: Double,
        centerY: Double,
        scale: Double,
        yaw: Double,
        pitch: Double
    ) {
        let n = max(2, min(25, plot.gridSize))
        guard plot.samples.count == n * n else { return }
        let range = max(1e-6, plot.maxValue - plot.minValue)
        let breakSet = Set(plot.breaks ?? [])

        for iy in 0..<n {
            var path = Path()
            var drawing = false
            var prevVal: Double?
            var prevIdx = -1
            var colorSum = 0.0
            var colorCount = 0
            let fy = Double(iy) / Double(max(1, n - 1))
            let z = (fy * 2.0 - 1.0) * 0.70

            for ix in 0..<n {
                let sampleIdx = iy * n + ix
                guard let raw = plot.samples[sampleIdx], raw.isFinite,
                      raw >= plot.minValue, raw <= plot.maxValue else {
                    drawing = false
                    prevVal = nil
                    prevIdx = -1
                    continue
                }
                let fx = Double(ix) / Double(max(1, n - 1))
                let x = (fx * 2.0 - 1.0) * 0.70
                let norm = max(0.0, min(1.0, (raw - plot.minValue) / range))
                let y = (0.5 - norm) * 0.68
                let proj = LiveVisualParticles.project3D(x: x, y: y, z: z, yaw: yaw, pitch: pitch)
                let pt = CGPoint(x: centerX + proj.x * scale, y: centerY + proj.y * scale)
                let shouldBreak = breakSet.contains(prevIdx)
                    || (plot.breaks == nil && prevVal.map { $0 * raw < 0 && abs(raw - $0) > 0.85 * range } == true)
                if drawing && !shouldBreak { path.addLine(to: pt) } else { path.move(to: pt); drawing = true }
                prevVal = raw
                prevIdx = sampleIdx
                colorSum += norm
                colorCount += 1
            }
            if colorCount > 1 {
                let col = LiveVisualParticles.rainbow(colorSum / Double(colorCount))
                graphics.stroke(
                    path,
                    with: .color(Color(red: col.0, green: col.1, blue: col.2).opacity(0.24)),
                    lineWidth: 0.9
                )
            }
        }
    }

    private func draw2DPlotCurve(
        in graphics: inout GraphicsContext,
        plot: LiveVisualCard.FunctionPlot,
        centerX: Double,
        centerY: Double,
        scale: Double
    ) {
        let n = max(2, min(200, plot.samples.count))
        guard plot.samples.count == plot.gridSize else { return }
        let range = max(1e-6, plot.maxValue - plot.minValue)
        let breakSet = Set(plot.breaks ?? [])
        var path = Path()
        var drawing = false
        var prevVal: Double?
        var prevIdx = -1
        for i in 0..<n {
            guard let raw = plot.samples[i], raw.isFinite,
                  raw >= plot.minValue, raw <= plot.maxValue else {
                drawing = false
                prevVal = nil
                prevIdx = -1
                continue
            }
            let fx = Double(i) / Double(max(1, n - 1))
            let x = (fx * 2.0 - 1.0) * 0.86
            let norm = max(0.0, min(1.0, (raw - plot.minValue) / range))
            let y = (0.5 - norm) * 0.78
            let pt = CGPoint(x: centerX + x * scale, y: centerY + y * scale)
            let shouldBreak = breakSet.contains(prevIdx)
                || (plot.breaks == nil && prevVal.map { $0 * raw < 0 && abs(raw - $0) > 0.85 * range } == true)
            if drawing && !shouldBreak { path.addLine(to: pt) } else { path.move(to: pt); drawing = true }
            prevVal = raw
            prevIdx = i
        }
        graphics.stroke(path, with: .color(Color.white.opacity(0.22)), lineWidth: 1.2)
    }

    // MARK: - Card Palette

    @ViewBuilder
    private var backgroundView: some View {
        switch card.kind {
        case .plot:
            LinearGradient(
                colors: [Color(red: 0.03, green: 0.05, blue: 0.06), Color(red: 0.06, green: 0.09, blue: 0.11)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .worldClock(let clock):
            if clock.isNight {
                LinearGradient(
                    colors: [Color(red: 0.05, green: 0.08, blue: 0.16), Color(red: 0.10, green: 0.14, blue: 0.25)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else if clock.isTwilight {
                LinearGradient(
                    colors: [Color(red: 0.15, green: 0.14, blue: 0.28), Color(red: 0.45, green: 0.24, blue: 0.22)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                LinearGradient(
                    colors: isDark
                        ? [Color(red: 0.09, green: 0.13, blue: 0.14), Color(red: 0.07, green: 0.10, blue: 0.11)]
                        : [Color(red: 0.99, green: 0.97, blue: 0.93), Color(red: 0.95, green: 0.92, blue: 0.86)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        case .distance:
            LinearGradient(
                colors: isDark
                    ? [Color(red: 0.07, green: 0.11, blue: 0.16), Color(red: 0.05, green: 0.08, blue: 0.12)]
                    : [Color(red: 0.98, green: 0.99, blue: 1.0), Color(red: 0.92, green: 0.95, blue: 0.99)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .color(let swatch):
            let base = Color(red: swatch.red, green: swatch.green, blue: swatch.blue)
            let deeper = Color(
                red: max(0, swatch.red * 0.82),
                green: max(0, swatch.green * 0.82),
                blue: max(0, swatch.blue * 0.82)
            )
            LinearGradient(colors: [base, deeper], startPoint: .top, endPoint: .bottom)
        case .billSplit, .math, .unitConversion:
            LinearGradient(
                colors: isDark
                    ? [Color(red: 0.06, green: 0.12, blue: 0.12), Color(red: 0.05, green: 0.09, blue: 0.09)]
                    : [Color(red: 0.94, green: 0.98, blue: 0.96), Color(red: 0.89, green: 0.95, blue: 0.92)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var scrimColor: Color {
        switch card.kind {
        case .plot: return Color(red: 0.03, green: 0.05, blue: 0.06)
        case .worldClock(let clock):
            if clock.isNight { return Color(red: 0.05, green: 0.08, blue: 0.16) }
            if clock.isTwilight { return Color(red: 0.22, green: 0.14, blue: 0.19) }
            return isDark ? KeelStyle.surface : Color(red: 0.97, green: 0.94, blue: 0.89)
        case .distance:
            return isDark ? Color(red: 0.05, green: 0.08, blue: 0.12) : Color(red: 0.94, green: 0.96, blue: 0.99)
        case .color:
            return Color.clear
        case .billSplit, .math, .unitConversion:
            return isDark ? Color(red: 0.05, green: 0.09, blue: 0.09) : Color(red: 0.91, green: 0.96, blue: 0.94)
        }
    }

    private var primaryTextColor: Color {
        switch card.kind {
        case .plot: return .white
        case .worldClock(let clock):
            return (clock.isNight || clock.isTwilight || isDark) ? .white : KeelStyle.ink
        case .color(let swatch):
            return swatch.prefersDarkText ? Color(red: 0.06, green: 0.07, blue: 0.08) : .white
        case .distance, .billSplit, .math, .unitConversion:
            return isDark ? .white : KeelStyle.ink
        }
    }

    private var secondaryTextColor: Color {
        primaryTextColor.opacity(isColorSwatch ? 0.90 : 0.76)
    }

    private var borderColor: Color {
        switch card.kind {
        case .plot: return Color.white.opacity(0.12)
        case .worldClock(let clock) where clock.isNight || clock.isTwilight:
            return Color.white.opacity(0.14)
        case .color(let swatch):
            return (swatch.prefersDarkText ? Color.black : Color.white).opacity(0.16)
        default:
            return KeelStyle.hairline
        }
    }
}

/// Reference-type particle state container so smooth interpolation runs inside
/// `Canvas` without triggering SwiftUI view-tree diffing or `@Published` warnings.
@MainActor
private final class ParticleMorphEngine: ObservableObject {
    struct LiveParticle {
        var x: Double
        var y: Double
        var z: Double
        var radius: Double
        var r: Double
        var g: Double
        var b: Double
        var a: Double
        var motion: UInt8
    }

    var particles: [LiveParticle] = []
    var globeBackdrop: [ParticleTarget] = []
    private var targets: [ParticleTarget] = []
    private var startDate = Date()
    private var lastStepDate = Date()
    private var lastClockSecond: Int = -1

    func retarget(for card: LiveVisualCard, isDark: Bool, snap: Bool) {
        let next = LiveVisualParticles.targets(for: card, isDarkMode: isDark)
        targets = next
        if case .distance(let d) = card.kind {
            globeBackdrop = LiveVisualParticles.globeLandBackdrop(for: d, isDarkMode: isDark)
        } else {
            globeBackdrop = []
        }
        if particles.count != next.count || snap {
            if snap {
                particles = next.map {
                    LiveParticle(x: $0.x, y: $0.y, z: $0.z, radius: $0.radius, r: $0.r, g: $0.g, b: $0.b, a: $0.a, motion: $0.motion)
                }
            } else {
                particles = next.enumerated().map { idx, t in
                    let angle = Double(idx) * 2.399963229728653
                    let spread = 0.08 + Double(idx % 17) * 0.015
                    return LiveParticle(
                        x: cos(angle) * spread,
                        y: sin(angle) * spread,
                        z: 0,
                        radius: t.radius * 0.8,
                        r: t.r, g: t.g, b: t.b, a: 0.15,
                        motion: t.motion
                    )
                }
            }
        }
        lastClockSecond = -1
        lastStepDate = Date()
    }

    func step(
        at date: Date,
        clockDate: Date,
        card: LiveVisualCard,
        isPreview: Bool,
        isDark: Bool,
        reduceMotion: Bool
    ) -> Double {
        let elapsed = max(0, date.timeIntervalSince(startDate))
        if targets.isEmpty {
            retarget(for: card, isDark: isDark, snap: reduceMotion || !isPreview)
        }

        if isPreview, case .worldClock(let clock) = card.kind,
           let tz = TimeZone(identifier: clock.timeZoneID) {
            let live = LiveVisualCard.worldClockState(cityName: clock.cityName, timeZone: tz, now: clockDate)
            if live.second != lastClockSecond {
                lastClockSecond = live.second
                targets = LiveVisualParticles.clockTargets(
                    hour24: live.hour24,
                    minute: live.minute,
                    second: live.second,
                    isNight: live.isNight,
                    isTwilight: live.isTwilight,
                    isDarkMode: isDark
                )
            }
        }

        let dt = min(0.05, max(0.0, date.timeIntervalSince(lastStepDate)))
        lastStepDate = date
        let blend = (reduceMotion || !isPreview) ? 1.0 : (1.0 - exp(-dt * 11.5))

        let count = min(particles.count, targets.count)
        for i in 0..<count {
            let t = targets[i]
            var p = particles[i]
            p.x += (t.x - p.x) * blend
            p.y += (t.y - p.y) * blend
            p.z += (t.z - p.z) * blend
            p.radius += (t.radius - p.radius) * blend
            p.r += (t.r - p.r) * blend
            p.g += (t.g - p.g) * blend
            p.b += (t.b - p.b) * blend
            p.a += (t.a - p.a) * blend
            p.motion = t.motion
            particles[i] = p
        }
        return elapsed
    }
}
