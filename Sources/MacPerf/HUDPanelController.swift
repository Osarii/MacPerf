import SwiftUI
import AppKit

@MainActor
final class HUDPanelController: ObservableObject {
    @Published var isVisible: Bool = false
    private var panel: NSPanel?

    func toggle(engine: TelemetryEngine, themeStore: ThemeStore? = nil) {
        if isVisible {
            hide()
        } else {
            show(engine: engine, themeStore: themeStore)
        }
    }

    func show(engine: TelemetryEngine, themeStore: ThemeStore? = nil) {
        if let existing = panel {
            existing.alphaValue = 0
            existing.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                existing.animator().alphaValue = 1
            }
            isVisible = true
            return
        }

        let resolvedTheme = themeStore ?? ThemeStore()
        let hudView = HUDView(engine: engine, themeStore: resolvedTheme) { [weak self] in
            self?.hide()
        }

        let hosting = NSHostingView(rootView: hudView)
        let newPanel = NSPanel(
            contentRect: NSRect(x: 32, y: 760, width: 256, height: 184),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = true
        newPanel.isMovableByWindowBackground = true
        newPanel.contentView = hosting

        // Classic MSI Afterburner top-left corner position (user can drag anywhere)
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            let origin = NSPoint(x: frame.minX + 20, y: frame.maxY - 210)
            newPanel.setFrameOrigin(origin)
        }

        newPanel.alphaValue = 0
        newPanel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            newPanel.animator().alphaValue = 1
        }

        self.panel = newPanel
        self.isVisible = true
    }

    func hide() {
        guard let existing = panel else {
            isVisible = false
            return
        }
        isVisible = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            existing.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                if !self.isVisible {
                    existing.orderOut(nil)
                }
            }
        })
    }
}

/// Classic MSI Afterburner / RivaTuner OSD style pure telemetry overlay (draggable).
struct HUDView: View {
    @ObservedObject var engine: TelemetryEngine
    @ObservedObject var themeStore: ThemeStore
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulseRec: Bool = false

    var body: some View {
        let s = engine.latestSample
        let fps = s?.fps ?? 0
        let ms = s?.frameTimeMs ?? 0
        let cpu = s?.cpuPercent ?? 0
        let ram = s?.ramMB ?? 0
        let gpu = s?.gpuPercent ?? 0
        let cpuT = s?.cpuTempC
        let gpuT = s?.gpuTempC

        VStack(alignment: .leading, spacing: 6) {
            // Subtle top bar: app name + REC stop/start + close
            HStack(spacing: 6) {
                Text(engine.selectedApp?.name.uppercased() ?? "MACPERF")
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .lineLimit(1)

                Spacer()

                Button {
                    if engine.isRecording {
                        engine.stopRecording(showExportPrompt: true)
                    } else {
                        engine.startRecording(activateTargetApp: false)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(engine.isRecording ? Color.red : Color.white.opacity(0.45))
                            .frame(width: 6, height: 6)
                            .opacity(engine.isRecording && pulseRec && !reduceMotion ? 0.35 : 1.0)
                        Text(engine.isRecording ? "■ \(formatDuration(engine.recordingElapsedSeconds))" : "REC")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(engine.isRecording ? Color(red: 1.0, green: 0.35, blue: 0.35) : Color.white.opacity(0.75))
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(engine.isRecording ? Color.red.opacity(0.22) : Color.white.opacity(0.08))
                    )
                    .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: engine.isRecording)
                }
                .buttonStyle(.plain)
                .help(engine.isRecording ? "Detener grabación y exportar JSON" : "Iniciar grabación")

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
                .buttonStyle(.plain)
            }

            Divider().overlay(Color.white.opacity(0.12))

            // MSI Afterburner OSD Telemetry Rows
            VStack(alignment: .leading, spacing: 4) {
                osdRow(
                    label: "GPU",
                    labelColor: Color(red: 1.0, green: 0.58, blue: 0.16),
                    col1: gpuT.map { String(format: "%.0f°C", $0) } ?? "--°C",
                    col1Color: tempColor(gpuT),
                    col2: String(format: "%3.0f%%", gpu),
                    col2Color: .white
                )

                osdRow(
                    label: "CPU",
                    labelColor: Color(red: 0.35, green: 0.72, blue: 1.0),
                    col1: cpuT.map { String(format: "%.0f°C", $0) } ?? "--°C",
                    col1Color: tempColor(cpuT),
                    col2: String(format: "%4.1f%%", cpu),
                    col2Color: .white
                )

                osdRow(
                    label: "RAM",
                    labelColor: Color(red: 0.78, green: 0.52, blue: 1.0),
                    col1: formatRAM(ram),
                    col1Color: .white,
                    col2: "",
                    col2Color: .clear
                )

                if case .permissionRequired = engine.fpsStatus {
                    HStack(spacing: 8) {
                        Text("FPS")
                            .font(.system(size: 13, weight: .black, design: .monospaced))
                            .foregroundStyle(Color(red: 0.25, green: 0.92, blue: 0.45))
                            .frame(width: 34, alignment: .leading)
                        Button {
                            engine.recheckPermissionAndRestartFPS()
                        } label: {
                            Text("ACTIVAR PERMISO →")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(.orange)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                } else {
                    osdRow(
                        label: "FPS",
                        labelColor: Color(red: 0.25, green: 0.92, blue: 0.45),
                        col1: String(format: "%.0f", fps),
                        col1Color: fpsColor(fps),
                        col2: String(format: "%.1f ms", ms),
                        col2Color: Color(red: 0.35, green: 0.92, blue: 0.96)
                    )
                }
            }

            // Hardware-accelerated 60 FPS scrolling Canvas sparkline (RivaTuner + Apple Silicon Pro style)
            FrametimeSparkline(
                samples: Array(engine.samples.suffix(70)),
                sampleInterval: engine.effectiveSampleInterval,
                isAnimating: engine.highFluidityMode && !engine.isPaused
            )
            .frame(height: 28)
            .padding(.top, 2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 262)
        .background(
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow, isDark: true)
                themeStore.preset.bg(dark: true).opacity(0.68)
                LinearGradient(
                    colors: [Color.white.opacity(0.11), Color.clear],
                    startPoint: .top,
                    endPoint: .center
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(
                        engine.isRecording ? Color.red.opacity(0.72) : Color.white.opacity(0.24),
                        lineWidth: 1
                    )
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: engine.isRecording)
            )
        )
        .onChange(of: engine.isRecording) { _, recording in
            if recording && !reduceMotion {
                withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                    pulseRec = true
                }
            } else {
                withAnimation(.linear(duration: 0.1)) {
                    pulseRec = false
                }
            }
        }
    }

    private func osdRow(
        label: String,
        labelColor: Color,
        col1: String,
        col1Color: Color,
        col2: String,
        col2Color: Color
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 13, weight: .black, design: .monospaced))
                .foregroundStyle(labelColor)
                .frame(width: 34, alignment: .leading)

            Text(col1)
                .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(col1Color)
                .frame(minWidth: 64, alignment: .trailing)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85), value: col1)

            Spacer(minLength: 4)

            if !col2.isEmpty {
                Text(col2)
                    .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(col2Color)
                    .frame(minWidth: 68, alignment: .trailing)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85), value: col2)
            }
        }
    }

    private func fpsColor(_ fps: Double) -> Color {
        if fps >= 55 { return Color(red: 0.25, green: 0.95, blue: 0.45) }
        if fps >= 30 { return Color(red: 1.0, green: 0.85, blue: 0.2) }
        return fps > 0 ? Color(red: 1.0, green: 0.32, blue: 0.32) : .gray
    }

    private func tempColor(_ temp: Double?) -> Color {
        guard let t = temp else { return Color.white.opacity(0.5) }
        if t >= 88 { return Color(red: 1.0, green: 0.30, blue: 0.30) }
        if t >= 75 { return Color(red: 1.0, green: 0.72, blue: 0.22) }
        return Color(red: 0.95, green: 0.95, blue: 0.95)
    }

    private func formatRAM(_ mb: Double) -> String {
        if mb >= 1024 {
            return String(format: "%.2f GB", mb / 1024.0)
        }
        return String(format: "%.0f MB", mb)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// Smooth 60 FPS wall-clock Canvas sparkline for the floating OSD.
private struct FrametimeSparkline: View {
    let samples: [MetricSample]
    let sampleInterval: TimeInterval
    let isAnimating: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shouldPause = reduceMotion || !isAnimating || samples.count < 2
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: shouldPause)) { timeline in
            let nowRef = timeline.date.timeIntervalSinceReferenceDate
            let rightEdgeTime: TimeInterval = {
                if shouldPause, let latest = samples.last?.timestamp.timeIntervalSinceReferenceDate {
                    return latest
                }
                return nowRef - max(sampleInterval, 0.4)
            }()
            let pulse = shouldPause ? 0.5 : (sin(nowRef * 4.5) * 0.5 + 0.5)

            Canvas { context, size in
                let bgRect = CGRect(origin: .zero, size: size)
                context.fill(
                    Path(roundedRect: bgRect, cornerRadius: 5),
                    with: .color(Color.white.opacity(0.06))
                )

                var maxMs: Double = 35.0
                for s in samples {
                    let candidate = s.frameTimeMs * 1.15
                    if candidate > maxMs { maxMs = candidate }
                }

                // Subtle 16.67ms (60 FPS) reference line
                let refY = size.height - (CGFloat(min(16.67 / maxMs, 1.0)) * (size.height - 6)) - 3
                var refPath = Path()
                refPath.move(to: CGPoint(x: 2, y: refY))
                refPath.addLine(to: CGPoint(x: size.width - 2, y: refY))
                context.stroke(
                    refPath,
                    with: .color(Color.white.opacity(0.14)),
                    style: StrokeStyle(lineWidth: 0.75, dash: [2, 2])
                )

                guard samples.count >= 2 else { return }

                let windowSeconds: TimeInterval = 24.0
                let plotWidth = size.width - 6
                let points: [CGPoint] = samples.map { s in
                    let age = rightEdgeTime - s.timestamp.timeIntervalSinceReferenceDate
                    let x = (size.width - 3) - CGFloat(age / windowSeconds) * plotWidth
                    let norm = min(max(s.frameTimeMs / maxMs, 0), 1)
                    let y = size.height - (CGFloat(norm) * (size.height - 6)) - 3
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

                let lineColor = Color(red: 0.25, green: 0.94, blue: 0.48)

                if let first = points.first, let last = points.last {
                    var areaPath = linePath
                    areaPath.addLine(to: CGPoint(x: last.x, y: size.height))
                    areaPath.addLine(to: CGPoint(x: first.x, y: size.height))
                    areaPath.closeSubpath()
                    context.fill(
                        areaPath,
                        with: .linearGradient(
                            Gradient(colors: [lineColor.opacity(0.28), lineColor.opacity(0.01)]),
                            startPoint: CGPoint(x: size.width / 2, y: 0),
                            endPoint: CGPoint(x: size.width / 2, y: size.height)
                        )
                    )
                }

                // Soft under-glow + crisp curve
                context.stroke(
                    linePath,
                    with: .color(lineColor.opacity(0.28)),
                    style: StrokeStyle(lineWidth: 3.8, lineCap: .round, lineJoin: .round)
                )
                context.stroke(
                    linePath,
                    with: .color(lineColor),
                    style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
                )

                // Breathing live tip dot on right edge
                if let last = points.last {
                    let rightX = size.width - 3
                    let tip: CGPoint = {
                        if last.x <= rightX { return last }
                        for i in stride(from: points.count - 1, through: 1, by: -1) {
                            let p2 = points[i]
                            let p1 = points[i - 1]
                            if p1.x <= rightX && p2.x >= rightX && p2.x > p1.x {
                                let t = (rightX - p1.x) / (p2.x - p1.x)
                                return CGPoint(x: rightX, y: p1.y + (p2.y - p1.y) * t)
                            }
                        }
                        return CGPoint(x: rightX, y: last.y)
                    }()

                    let r = CGFloat(3.2 + pulse * 2.2)
                    context.fill(
                        Path(ellipseIn: CGRect(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2)),
                        with: .color(lineColor.opacity(0.42 - pulse * 0.25))
                    )
                    context.fill(
                        Path(ellipseIn: CGRect(x: tip.x - 2.0, y: tip.y - 2.0, width: 4.0, height: 4.0)),
                        with: .color(lineColor)
                    )
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}
