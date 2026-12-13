import SwiftUI

struct KPICard: View {
    let title: String
    let value: String
    let unit: String
    let subtitle: String
    let icon: String
    let accentColor: Color
    let progress: Double? // 0...1 optional bar
    var scopeBadge: String? = nil
    var onTap: (() -> Void)? = nil

    @EnvironmentObject private var themeStore: ThemeStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false
    @State private var isPressed: Bool = false

    var body: some View {
        let dark = themeStore.isDarkMode
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .scaleEffect(isHovered && !reduceMotion ? 1.12 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.65), value: isHovered)
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(themeStore.fg.opacity(0.62))
                    .textCase(.uppercase)
                    .tracking(0.4)
                    .contentTransition(.interpolate)
                Spacer()
                if let scopeBadge {
                    Text(scopeBadge)
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(accentColor.opacity(dark ? 0.18 : 0.12), in: Capsule())
                        .overlay(Capsule().strokeBorder(accentColor.opacity(0.32), lineWidth: 0.7))
                        .contentTransition(.interpolate)
                        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.78), value: scopeBadge)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(themeStore.fg)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84), value: value)

                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(themeStore.fg.opacity(0.55))
                        .contentTransition(.interpolate)
                }
            }

            if let progress {
                let clamped = min(max(progress, 0.02), 1.0)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [accentColor.opacity(0.75), accentColor],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(4, geo.size.width * clamped))
                            .shadow(color: accentColor.opacity(dark ? 0.55 : 0.32), radius: 4, x: 0, y: 0)
                            .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.82), value: clamped)
                    }
                }
                .frame(height: 4)
            }

            Text(subtitle)
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(themeStore.fg.opacity(0.55))
                .lineLimit(1)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: subtitle)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(themeStore.cardSurface.opacity(dark ? 0.64 : 0.80))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    dark ? accentColor.opacity(isHovered ? 0.16 : 0.06) : Color.white.opacity(isHovered ? 0.82 : 0.65),
                                    Color.clear
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isHovered
                                ? accentColor.opacity(dark ? 0.68 : 0.55)
                                : (dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)),
                            lineWidth: isHovered ? 1.15 : 1.0
                        )
                )
                .shadow(
                    color: isHovered ? accentColor.opacity(dark ? 0.22 : 0.14) : Color.black.opacity(dark ? 0.22 : 0.05),
                    radius: isHovered ? 12 : 6,
                    y: isHovered ? 4 : 2
                )
        )
        .scaleEffect(isPressed && !reduceMotion ? 0.975 : (isHovered && !reduceMotion ? 1.018 : 1.0))
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.76), value: isHovered)
        .animation(reduceMotion ? nil : .spring(response: 0.18, dampingFraction: 0.72), value: isPressed)
        .onHover { hovering in
            isHovered = hovering
            if onTap != nil {
                if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {
            guard let onTap else { return }
            if !reduceMotion {
                isPressed = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
                    isPressed = false
                }
            }
            onTap()
        }
    }
}

// MARK: - Ultra-Lightweight Smooth Telemetry Charts (1 draw per sample, 0 continuous 60 FPS GPU burn)

struct ChartPoint {
    let time: TimeInterval
    let value: Double
}

struct ChartSeries {
    let points: [ChartPoint]
    let color: Color
    let fillGradient: Bool
    let dashed: Bool
    let lineWidth: CGFloat

    init(
        points: [ChartPoint],
        color: Color,
        fillGradient: Bool = false,
        dashed: Bool = false,
        lineWidth: CGFloat = 2.0
    ) {
        self.points = points
        self.color = color
        self.fillGradient = fillGradient
        self.dashed = dashed
        self.lineWidth = lineWidth
    }
}

struct FPSAndFrameTimeChart: View {
    let samples: [MetricSample]
    let sampleInterval: TimeInterval
    let isWindowActive: Bool

    private var maxFPSDomain: Double {
        var peak: Double = 60
        for s in samples where s.fps > peak { peak = s.fps }
        return max(65, ceil((peak * 1.15) / 10.0) * 10.0)
    }

    private var maxMsDomain: Double {
        var peak: Double = 30
        for s in samples where s.frameTimeP99Ms > peak { peak = s.frameTimeP99Ms }
        return max(35, ceil((peak * 1.15) / 5.0) * 5.0)
    }

    var body: some View {
        let fpsPts = samples.map { ChartPoint(time: $0.timestamp.timeIntervalSinceReferenceDate, value: $0.fps) }
        let msPts = samples.map { ChartPoint(time: $0.timestamp.timeIntervalSinceReferenceDate, value: $0.frameTimeMs) }
        let p99Pts = samples.map { ChartPoint(time: $0.timestamp.timeIntervalSinceReferenceDate, value: $0.frameTimeP99Ms) }

        HStack(spacing: 14) {
            ZephiumChartCard(
                title: "FPS (Fotogramas por segundo)",
                legend: "Últimos 60 s",
                accent: .green
            ) {
                SmoothTelemetryChart(
                    series: [
                        ChartSeries(points: fpsPts, color: .green, fillGradient: true, lineWidth: 2.2)
                    ],
                    maxY: maxFPSDomain,
                    referenceY: 60,
                    referenceColor: .green.opacity(0.28),
                    unitSuffix: "",
                    sampleInterval: sampleInterval,
                    isWindowActive: isWindowActive
                )
            }

            ZephiumChartCard(
                title: "Frame Time (ms)",
                legend: "Promedio vs P99 (1% low)",
                accent: .cyan
            ) {
                SmoothTelemetryChart(
                    series: [
                        ChartSeries(points: p99Pts, color: .yellow.opacity(0.85), dashed: true, lineWidth: 1.5),
                        ChartSeries(points: msPts, color: .cyan, fillGradient: true, lineWidth: 2.2)
                    ],
                    maxY: maxMsDomain,
                    referenceY: 16.67,
                    referenceColor: .green.opacity(0.32),
                    unitSuffix: "",
                    sampleInterval: sampleInterval,
                    isWindowActive: isWindowActive
                )
            }
        }
    }
}

struct CPUGPUAndRAMCharts: View {
    let samples: [MetricSample]
    let totalMemoryMB: Double
    let showSystemCPU: Bool
    let showSystemRAM: Bool
    let showSystemGPU: Bool
    let sampleInterval: TimeInterval
    let isWindowActive: Bool

    private var maxCPUDomain: Double {
        var peak: Double = 100
        for s in samples {
            let c = showSystemCPU ? s.systemCpuPercent : s.cpuPercent
            let g = showSystemGPU ? s.systemGpuPercent : s.gpuPercent
            if c > peak { peak = c }
            if g > peak { peak = g }
        }
        return max(100, ceil((peak * 1.1) / 20.0) * 20.0)
    }

    private var maxRAMDomain: Double {
        if showSystemRAM {
            return max(1024, ceil(totalMemoryMB / 1024.0) * 1024.0)
        }
        var peak: Double = 256
        for s in samples where s.ramMB > peak { peak = s.ramMB }
        return max(256, ceil((peak * 1.2) / 64.0) * 64.0)
    }

    var body: some View {
        let cpuPts = samples.map {
            ChartPoint(time: $0.timestamp.timeIntervalSinceReferenceDate, value: showSystemCPU ? $0.systemCpuPercent : $0.cpuPercent)
        }
        let gpuPts = samples.map {
            ChartPoint(time: $0.timestamp.timeIntervalSinceReferenceDate, value: showSystemGPU ? $0.systemGpuPercent : $0.gpuPercent)
        }
        let ramPts = samples.map {
            ChartPoint(time: $0.timestamp.timeIntervalSinceReferenceDate, value: showSystemRAM ? $0.systemRamMB : $0.ramMB)
        }

        HStack(spacing: 14) {
            ZephiumChartCard(
                title: "Uso de \(showSystemCPU ? "CPU Mac" : "CPU App") y \(showSystemGPU ? "GPU Mac" : "GPU App") (%)",
                legend: "Azul: \(showSystemCPU ? "CPU Mac" : "CPU App") · Naranja: \(showSystemGPU ? "GPU Mac" : "GPU App")",
                accent: .blue
            ) {
                SmoothTelemetryChart(
                    series: [
                        ChartSeries(points: gpuPts, color: .orange, fillGradient: false, lineWidth: 2.0),
                        ChartSeries(points: cpuPts, color: .blue, fillGradient: true, lineWidth: 2.2)
                    ],
                    maxY: maxCPUDomain,
                    referenceY: nil,
                    referenceColor: .clear,
                    unitSuffix: "%",
                    sampleInterval: sampleInterval,
                    isWindowActive: isWindowActive
                )
            }

            ZephiumChartCard(
                title: showSystemRAM ? "Consumo de RAM Total Mac (MB)" : "Consumo de RAM App (MB)",
                legend: String(format: "Total Mac: %.0f GB", totalMemoryMB / 1024.0),
                accent: .purple
            ) {
                SmoothTelemetryChart(
                    series: [
                        ChartSeries(points: ramPts, color: .purple, fillGradient: true, lineWidth: 2.2)
                    ],
                    maxY: maxRAMDomain,
                    referenceY: nil,
                    referenceColor: .clear,
                    unitSuffix: "",
                    sampleInterval: sampleInterval,
                    isWindowActive: isWindowActive
                )
            }
        }
    }
}

/// Real-time wall-clock oscilloscope chart: plots each sample at its exact timestamp so
/// curves scroll smoothly at 60 FPS with breathing glow tips and interactive hover scrubbing.
private struct SmoothTelemetryChart: View {
    let series: [ChartSeries]
    let maxY: Double
    let referenceY: Double?
    let referenceColor: Color
    let unitSuffix: String
    let sampleInterval: TimeInterval
    let isWindowActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animatedMaxY: Double = 100
    @State private var hoverLocation: CGPoint? = nil

    var body: some View {
        let hasData = series.contains { $0.points.count >= 2 }
        let shouldPause = reduceMotion || !isWindowActive || !hasData
        let safeMaxY = max(animatedMaxY, 1.0)

        ZStack {
            StaticChartGrid(
                maxY: safeMaxY,
                referenceY: referenceY,
                referenceColor: referenceColor,
                unitSuffix: unitSuffix
            )

            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: shouldPause)) { timeline in
                let nowRef = timeline.date.timeIntervalSinceReferenceDate
                // Trail wall-clock by ~1 sample interval so newest segment enters smoothly from the right edge
                let rightEdgeTime: TimeInterval = {
                    if shouldPause, let latest = series.compactMap({ $0.points.last?.time }).max() {
                        return latest
                    }
                    return nowRef - max(sampleInterval, 0.4)
                }()
                let pulsePhase = shouldPause ? 0.5 : (sin(nowRef * 4.2) * 0.5 + 0.5)

                SmoothChartCurveCanvas(
                    series: series,
                    maxY: safeMaxY,
                    rightEdgeTime: rightEdgeTime,
                    windowSeconds: 60.0,
                    pulsePhase: pulsePhase,
                    hoverLocation: hoverLocation,
                    unitSuffix: unitSuffix
                )
            }
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let loc):
                hoverLocation = loc
            case .ended:
                hoverLocation = nil
            }
        }
        .onAppear {
            animatedMaxY = maxY
        }
        .onChange(of: maxY) { _, newMax in
            if reduceMotion || !isWindowActive {
                animatedMaxY = newMax
            } else {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                    animatedMaxY = newMax
                }
            }
        }
    }
}

private struct StaticChartGrid: View {
    let maxY: Double
    let referenceY: Double?
    let referenceColor: Color
    let unitSuffix: String

    var body: some View {
        Canvas { context, size in
            let leftMargin: CGFloat = 34
            let topMargin: CGFloat = 6
            let bottomMargin: CGFloat = 6
            let rightMargin: CGFloat = 8
            let plotRect = CGRect(
                x: leftMargin,
                y: topMargin,
                width: max(10, size.width - leftMargin - rightMargin),
                height: max(10, size.height - topMargin - bottomMargin)
            )

            let steps = 3
            for i in 0...steps {
                let frac = CGFloat(i) / CGFloat(steps)
                let y = plotRect.maxY - frac * plotRect.height
                let labelVal = maxY * Double(frac)

                var gridPath = Path()
                gridPath.move(to: CGPoint(x: plotRect.minX, y: y))
                gridPath.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                context.stroke(
                    gridPath,
                    with: .color(Color.primary.opacity(0.08)),
                    style: StrokeStyle(lineWidth: 0.6, dash: [3, 3])
                )

                let labelText = Text(String(format: "%.0f%@", labelVal, unitSuffix))
                    .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                context.draw(
                    context.resolve(labelText),
                    at: CGPoint(x: leftMargin - 6, y: y),
                    anchor: .trailing
                )
            }

            if let refY = referenceY, refY <= maxY {
                let norm = CGFloat(refY / maxY)
                let y = plotRect.maxY - norm * plotRect.height
                var refPath = Path()
                refPath.move(to: CGPoint(x: plotRect.minX, y: y))
                refPath.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                context.stroke(
                    refPath,
                    with: .color(referenceColor),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                )
            }
        }
    }
}

private struct SmoothChartCurveCanvas: View {
    let series: [ChartSeries]
    let maxY: Double
    let rightEdgeTime: TimeInterval
    let windowSeconds: TimeInterval
    let pulsePhase: Double
    let hoverLocation: CGPoint?
    let unitSuffix: String

    var body: some View {
        // Synchronous Canvas avoids macOS 14 async double-buffer ghosting/overlapping
        Canvas { context, size in
            let leftMargin: CGFloat = 34
            let topMargin: CGFloat = 6
            let bottomMargin: CGFloat = 6
            let rightMargin: CGFloat = 8
            let plotRect = CGRect(
                x: leftMargin,
                y: topMargin,
                width: max(10, size.width - leftMargin - rightMargin),
                height: max(10, size.height - topMargin - bottomMargin)
            )

            var hoverHits: [(y: CGFloat, value: Double, color: Color)] = []
            let activeHoverX: CGFloat? = {
                guard let loc = hoverLocation,
                      loc.x >= plotRect.minX && loc.x <= plotRect.maxX,
                      loc.y >= plotRect.minY - 8 && loc.y <= plotRect.maxY + 8 else { return nil }
                return loc.x
            }()

            context.drawLayer { layerCtx in
                layerCtx.clip(to: Path(plotRect.insetBy(dx: 0, dy: -6)))

                for item in series {
                    let rawPts = item.points
                    guard rawPts.count >= 2 else { continue }

                    let points: [CGPoint] = rawPts.map { pt in
                        let age = rightEdgeTime - pt.time
                        let x = plotRect.maxX - CGFloat(age / windowSeconds) * plotRect.width
                        let clamped = min(max(pt.value / maxY, 0), 1.0)
                        let y = plotRect.maxY - CGFloat(clamped) * plotRect.height
                        return CGPoint(x: x, y: y)
                    }

                    var linePath = Path()
                    linePath.move(to: points[0])
                    for i in 1..<points.count {
                        let prev = points[i - 1]
                        let curr = points[i]
                        let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                        linePath.addQuadCurve(to: mid, control: prev)
                    }
                    if let last = points.last {
                        linePath.addLine(to: last)
                    }

                    if item.fillGradient, let first = points.first, let last = points.last {
                        var areaPath = linePath
                        areaPath.addLine(to: CGPoint(x: last.x, y: plotRect.maxY))
                        areaPath.addLine(to: CGPoint(x: first.x, y: plotRect.maxY))
                        areaPath.closeSubpath()

                        let gradient = Gradient(stops: [
                            .init(color: item.color.opacity(0.30), location: 0.0),
                            .init(color: item.color.opacity(0.10), location: 0.55),
                            .init(color: item.color.opacity(0.01), location: 1.0)
                        ])
                        layerCtx.fill(
                            areaPath,
                            with: .linearGradient(
                                gradient,
                                startPoint: CGPoint(x: plotRect.midX, y: plotRect.minY),
                                endPoint: CGPoint(x: plotRect.midX, y: plotRect.maxY)
                            )
                        )
                    }

                    // Soft luminous under-glow pass for solid curves
                    if !item.dashed {
                        layerCtx.stroke(
                            linePath,
                            with: .color(item.color.opacity(0.24)),
                            style: StrokeStyle(lineWidth: item.lineWidth + 3.4, lineCap: .round, lineJoin: .round)
                        )
                    }

                    let style = item.dashed
                        ? StrokeStyle(lineWidth: item.lineWidth, lineCap: .round, lineJoin: .round, dash: [4, 3])
                        : StrokeStyle(lineWidth: item.lineWidth, lineCap: .round, lineJoin: .round)
                    layerCtx.stroke(linePath, with: .color(item.color), style: style)

                    // Interpolate live tip dot smoothly right on the right edge with breathing 60 FPS halo
                    if !item.dashed, let last = points.last {
                        let tipPoint: CGPoint = {
                            if last.x <= plotRect.maxX {
                                return last
                            }
                            for i in stride(from: points.count - 1, through: 1, by: -1) {
                                let p2 = points[i]
                                let p1 = points[i - 1]
                                if p1.x <= plotRect.maxX && p2.x >= plotRect.maxX && p2.x > p1.x {
                                    let t = (plotRect.maxX - p1.x) / (p2.x - p1.x)
                                    return CGPoint(x: plotRect.maxX, y: p1.y + (p2.y - p1.y) * t)
                                }
                            }
                            return CGPoint(x: plotRect.maxX, y: last.y)
                        }()

                        let haloRadius = CGFloat(4.8 + pulsePhase * 3.2)
                        let haloOpacity = 0.36 - pulsePhase * 0.22
                        let glowRect = CGRect(x: tipPoint.x - haloRadius, y: tipPoint.y - haloRadius, width: haloRadius * 2, height: haloRadius * 2)
                        layerCtx.fill(Path(ellipseIn: glowRect), with: .color(item.color.opacity(haloOpacity)))
                        let dotRect = CGRect(x: tipPoint.x - 2.8, y: tipPoint.y - 2.8, width: 5.6, height: 5.6)
                        layerCtx.fill(Path(ellipseIn: dotRect), with: .color(item.color))
                        let coreRect = CGRect(x: tipPoint.x - 1.2, y: tipPoint.y - 1.2, width: 2.4, height: 2.4)
                        layerCtx.fill(Path(ellipseIn: coreRect), with: .color(.white.opacity(0.85)))
                    }

                    // Hover crosshair interpolation
                    if let hx = activeHoverX {
                        for i in 1..<points.count {
                            let p1 = points[i - 1]
                            let p2 = points[i]
                            if p1.x <= hx && p2.x >= hx && p2.x > p1.x {
                                let t = (hx - p1.x) / (p2.x - p1.x)
                                let hy = p1.y + (p2.y - p1.y) * t
                                let hv = rawPts[i - 1].value + (rawPts[i].value - rawPts[i - 1].value) * Double(t)
                                hoverHits.append((hy, hv, item.color))
                                break
                            }
                        }
                    }
                }
            }

            // Draw interactive hover crosshair & floating readout pill
            if let hx = activeHoverX, !hoverHits.isEmpty {
                var hair = Path()
                hair.move(to: CGPoint(x: hx, y: plotRect.minY))
                hair.addLine(to: CGPoint(x: hx, y: plotRect.maxY))
                context.stroke(
                    hair,
                    with: .color(Color.primary.opacity(0.28)),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                )

                for hit in hoverHits {
                    let ring = CGRect(x: hx - 4.5, y: hit.y - 4.5, width: 9, height: 9)
                    context.fill(Path(ellipseIn: ring), with: .color(hit.color.opacity(0.28)))
                    let dot = CGRect(x: hx - 2.5, y: hit.y - 2.5, width: 5, height: 5)
                    context.fill(Path(ellipseIn: dot), with: .color(hit.color))
                }

                if let primary = hoverHits.last {
                    let formatted = primary.value >= 100
                        ? String(format: "%.0f%@", primary.value, unitSuffix)
                        : String(format: "%.1f%@", primary.value, unitSuffix)
                    let text = Text(formatted)
                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                    let resolved = context.resolve(text)
                    let textSize = resolved.measure(in: CGSize(width: 80, height: 24))
                    let pillW = textSize.width + 12
                    let pillH: CGFloat = 18
                    let pillX = min(max(hx - pillW / 2, plotRect.minX + 2), plotRect.maxX - pillW - 2)
                    let pillY = max(plotRect.minY + 2, primary.y - pillH - 8)
                    let pillRect = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)
                    context.fill(Path(roundedRect: pillRect, cornerRadius: 5), with: .color(primary.color.opacity(0.92)))
                    context.draw(resolved, at: CGPoint(x: pillRect.midX, y: pillRect.midY), anchor: .center)
                }
            }
        }
    }
}

private struct ZephiumChartCard<Content: View>: View {
    let title: String
    let legend: String
    let accent: Color
    @ViewBuilder let content: () -> Content
    @EnvironmentObject private var themeStore: ThemeStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    var body: some View {
        let dark = themeStore.isDarkMode
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 7) {
                    Circle()
                        .fill(accent)
                        .frame(width: 7, height: 7)
                        .shadow(color: accent.opacity(0.65), radius: isHovered ? 4 : 2)
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(themeStore.fg)
                }
                Spacer()
                Text(legend)
                    .font(.system(size: 10.5))
                    .foregroundStyle(themeStore.fg.opacity(0.52))
            }

            content()
                .frame(height: 155)
        }
        .padding(15)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(themeStore.cardSurface.opacity(dark ? 0.62 : 0.80))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isHovered
                                ? accent.opacity(dark ? 0.42 : 0.32)
                                : (dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)),
                            lineWidth: 1
                        )
                )
                .shadow(
                    color: isHovered ? accent.opacity(dark ? 0.14 : 0.08) : Color.black.opacity(dark ? 0.22 : 0.05),
                    radius: isHovered ? 10 : 6,
                    y: isHovered ? 3 : 2
                )
        )
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82), value: isHovered)
        .onHover { isHovered = $0 }
    }
}
