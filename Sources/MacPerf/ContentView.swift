import SwiftUI
import AppKit

private enum SidebarTab: String, CaseIterable {
    case monitor = "Monitor"
    case sessions = "Sesiones"
}

struct ContentView: View {
    @ObservedObject var engine: TelemetryEngine
    @ObservedObject var hudController: HUDPanelController
    @EnvironmentObject private var themeStore: ThemeStore

    @State private var searchText: String = ""
    @State private var sidebarTab: SidebarTab = .monitor
    @State private var isRecordHovered: Bool = false
    @State private var showSystemCPU: Bool = false
    @State private var showSystemRAM: Bool = false
    @State private var showSystemGPU: Bool = false
    @State private var isWindowActive: Bool = true
    @State private var livePulse: Bool = false
    @Namespace private var sidebarAnim
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDark: Bool { themeStore.isDarkMode }

    private var filteredApps: [MonitoredApp] {
        if searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            return engine.runningApps
        }
        return engine.runningApps.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            ($0.bundleIdentifier?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            // Translucent frosted glass ONLY on the static 248pt sidebar (never re-blurred by chart redraws!)
            ZStack {
                VisualEffectView(material: .sidebar, blendingMode: .behindWindow, isDark: isDark)
                    .ignoresSafeArea()
                themeStore.bg.opacity(isDark ? 0.20 : 0.25)
                    .ignoresSafeArea()
                zephiumSidebar
            }
            .frame(width: 248)

            // Opaque outer gutter + inset canvas so chart updates NEVER trigger expensive behind-window blur
            ZStack {
                themeStore.bg
                    .ignoresSafeArea()
                zephiumMainCanvas
                    .padding(.top, 8)
                    .padding(.trailing, 8)
                    .padding(.bottom, 8)
                    .padding(.leading, 2)
            }
        }
        .frame(minWidth: 1020, minHeight: 650)
        .sheet(item: $engine.pendingExportSession) { session in
            ExportRecordingSheet(session: session) {
                engine.pendingExportSession = nil
            }
            .environmentObject(themeStore)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isWindowActive = true
            engine.setActivityState(windowActive: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            isWindowActive = false
            engine.setActivityState(windowActive: false)
        }
        .onChange(of: hudController.isVisible) { _, visible in
            engine.setActivityState(hudVisible: visible)
        }
        .onAppear {
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                    livePulse = true
                }
            }
        }
    }

    // MARK: - Zephium Translucent Sidebar

    private var zephiumSidebar: some View {
        VStack(spacing: 10) {
            // Top bar aligned with macOS traffic lights
            HStack(spacing: 6) {
                Spacer()
                sidebarIconButton(
                    icon: engine.highFluidityMode ? "hare.fill" : "leaf.fill",
                    active: engine.highFluidityMode,
                    help: engine.highFluidityMode ? "Modo Fluido 60 FPS activo (clic para Modo Eco)" : "Modo Eco activo (clic para 60 FPS fluido)"
                ) {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.72)) {
                        engine.highFluidityMode.toggle()
                    }
                }

                sidebarIconButton(
                    icon: hudController.isVisible ? "pip.exit" : "pip.enter",
                    active: hudController.isVisible,
                    help: "Mostrar u ocultar HUD flotante (⌘⇧H)"
                ) {
                    hudController.toggle(engine: engine, themeStore: themeStore)
                }

                sidebarIconButton(
                    icon: engine.isPaused ? "play.fill" : "pause.fill",
                    active: engine.isPaused,
                    help: engine.isPaused ? "Reanudar telemetría" : "Pausar telemetría"
                ) {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                        engine.togglePause()
                    }
                }

                sidebarIconButton(
                    icon: "arrow.clockwise",
                    active: false,
                    help: "Actualizar lista de apps"
                ) {
                    engine.refreshRunningApps()
                }
            }
            .padding(.top, 10)
            .padding(.horizontal, 12)

            // Zephium "Browse | Work" style segmented glass switch with fluid matchedGeometryEffect pill
            HStack(spacing: 3) {
                ForEach(SidebarTab.allCases, id: \.self) { tab in
                    let isSelected = sidebarTab == tab
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.78)) {
                            sidebarTab = tab
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab == .monitor ? "gauge.with.dots.needle.67percent" : "tray.full")
                                .font(.system(size: 11, weight: .semibold))
                            Text(tab == .sessions && !engine.completedSessions.isEmpty
                                 ? "\(tab.rawValue) (\(engine.completedSessions.count))"
                                 : tab.rawValue)
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(isSelected ? themeStore.fg : themeStore.fg.opacity(0.55))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(themeStore.selectedPillFill)
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(themeStore.borderColor, lineWidth: 0.7)
                                    )
                                    .shadow(color: !isDark ? Color.black.opacity(0.07) : Color.black.opacity(0.22), radius: 4, y: 1.5)
                                    .matchedGeometryEffect(id: "sidebarTabPill", in: sidebarAnim)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(isDark ? Color.black.opacity(0.22) : Color.black.opacity(0.06), in: Capsule())
            .overlay(Capsule().strokeBorder(themeStore.borderColor, lineWidth: 0.8))
            .padding(.horizontal, 12)

            if sidebarTab == .monitor {
                // Zephium frosted address/search pill
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(themeStore.fg.opacity(0.45))
                    TextField("Buscar app abierta...", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(themeStore.fg)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(themeStore.fg.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(themeStore.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(themeStore.borderColor, lineWidth: 0.8)
                )
                .padding(.horizontal, 12)

                HStack {
                    Text("Apps activas")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(themeStore.fg.opacity(0.52))
                    Spacer()
                    Text("\(filteredApps.count)")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(themeStore.fg.opacity(0.42))
                }
                .padding(.horizontal, 14)
                .padding(.top, 2)

                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(filteredApps) { app in
                            ZephiumAppRow(
                                app: app,
                                isSelected: engine.selectedApp?.pid == app.pid,
                                themeStore: themeStore,
                                selectionNamespace: sidebarAnim
                            ) {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                                    engine.selectApp(app)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                }
            } else {
                // Recorded sessions list inside sidebar
                ScrollView {
                    if engine.completedSessions.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 22))
                                .foregroundStyle(themeStore.fg.opacity(0.35))
                            Text("Sin grabaciones aún")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(themeStore.fg.opacity(0.65))
                            Text("Pulsa Grabar para guardar datos en JSON explicado.")
                                .font(.system(size: 11))
                                .foregroundStyle(themeStore.fg.opacity(0.45))
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 40)
                        .padding(.horizontal, 18)
                    } else {
                        LazyVStack(spacing: 6) {
                            ForEach(engine.completedSessions) { session in
                                Button {
                                    engine.pendingExportSession = session
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack {
                                            Text(session.appName)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(themeStore.fg)
                                                .lineLimit(1)
                                            Spacer()
                                            Text(formatDuration(session.durationSeconds))
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(themeStore.accent)
                                        }
                                        Text(String(format: "%.0f FPS · %.0f MB · %d muestras", session.avgFPS, session.avgRAM, session.samples.count))
                                            .font(.system(size: 10.5))
                                            .monospacedDigit()
                                            .foregroundStyle(themeStore.fg.opacity(0.55))
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(themeStore.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(themeStore.borderColor, lineWidth: 0.7)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 10)
                    }
                }
            }

            Spacer(minLength: 0)

            // Zephium bottom squircle utility dock (with smooth Light/Dark mode toggle)
            HStack(spacing: 7) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) {
                        themeStore.isDarkMode.toggle()
                    }
                } label: {
                    dockPillIcon(isDark ? "sun.max.fill" : "moon.fill", tint: isDark ? .yellow : themeStore.accent)
                }
                .buttonStyle(.plain)
                .help(isDark ? "Cambiar a Modo Claro Zephium" : "Cambiar a Modo Oscuro Zephium")

                Menu {
                    ForEach(ZephiumPreset.allCases) { preset in
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) {
                                themeStore.preset = preset
                            }
                        } label: {
                            HStack {
                                Text(preset.rawValue)
                                if themeStore.preset == preset {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    dockPillIcon("paintpalette.fill", tint: themeStore.accent)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Tema visual Zephium (\(themeStore.preset.rawValue))")

                Button {
                    engine.openRecordingsFolder()
                } label: {
                    dockPillIcon("folder.fill", tint: themeStore.fg.opacity(0.75))
                }
                .buttonStyle(.plain)
                .help("Abrir carpeta de grabaciones en Finder")

                Button {
                    engine.clearHistory()
                } label: {
                    dockPillIcon("trash", tint: themeStore.fg.opacity(0.75))
                }
                .buttonStyle(.plain)
                .help("Limpiar historial de gráficas")

                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Zephium Inset Main Canvas

    private var zephiumMainCanvas: some View {
        ZStack {
            // Opaque Zephium canvas (zero behind-window blur overhead on GPU)
            themeStore.ground
            LinearGradient(
                colors: [
                    themeStore.skyGlow.opacity(isDark ? 0.24 : 0.16),
                    themeStore.skyGlow.opacity(isDark ? 0.05 : 0.03),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: .center
            )
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let app = engine.selectedApp {
                            headerBanner(for: app)

                            if engine.isRecording {
                                recordingLiveBanner
                                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                            }

                            if case .permissionRequired = engine.fpsStatus {
                                permissionBanner
                                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                            } else if case .noWindowFound = engine.fpsStatus {
                                infoBanner(
                                    icon: "macwindow.badge.plus",
                                    color: .yellow,
                                    text: "Esta app no tiene una ventana visible activa en pantalla. CPU, RAM y GPU siguen midiendo; abre una ventana de la app para medir FPS y ms."
                                )
                            } else if case .error(let msg) = engine.fpsStatus {
                                infoBanner(
                                    icon: "exclamationmark.triangle.fill",
                                    color: .orange,
                                    text: "Captura de FPS pausada: \(msg)"
                                )
                            }

                            kpiGrid

                            FPSAndFrameTimeChart(
                                samples: engine.samples,
                                sampleInterval: engine.effectiveSampleInterval,
                                isWindowActive: engine.highFluidityMode && isWindowActive && !engine.isPaused
                            )

                            CPUGPUAndRAMCharts(
                                samples: engine.samples,
                                totalMemoryMB: engine.totalMemoryMB,
                                showSystemCPU: showSystemCPU,
                                showSystemRAM: showSystemRAM,
                                showSystemGPU: showSystemGPU,
                                sampleInterval: engine.effectiveSampleInterval,
                                isWindowActive: engine.highFluidityMode && isWindowActive && !engine.isPaused
                            )
                        } else {
                            VStack(spacing: 12) {
                                Text("M A C P E R F")
                                    .font(.system(size: 26, weight: .bold, design: .rounded))
                                    .tracking(6)
                                    .foregroundStyle(themeStore.fg.opacity(0.85))
                                Text("Selecciona una aplicación en la barra lateral para comenzar.")
                                    .font(.system(size: 13))
                                    .foregroundStyle(themeStore.fg.opacity(0.5))
                            }
                            .frame(maxWidth: .infinity, minHeight: 460)
                        }
                    }
                    .padding(22)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.26), value: engine.isRecording)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.26), value: engine.fpsStatus)
                }

                // Zephium bottom floating foot-pill bar
                zephiumFooterBar
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            isDark ? Color.white.opacity(0.24) : Color.white.opacity(0.90),
                            isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.08)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(isDark ? 0.25 : 0.08), radius: 14, x: 0, y: 4)
    }

    // MARK: - Header & Banners

    private func toggleRecordingWithHUD() {
        if engine.isRecording {
            engine.stopRecording(showExportPrompt: true)
        } else {
            hudController.show(engine: engine, themeStore: themeStore)
            engine.startRecording(activateTargetApp: true)
        }
    }

    private func headerBanner(for app: MonitoredApp) -> some View {
        HStack(spacing: 14) {
            Image(nsImage: app.icon)
                .resizable()
                .frame(width: 42, height: 42)
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(app.name)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(themeStore.fg)

                    Text("PID \(String(app.pid))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(themeStore.fg.opacity(0.75))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(themeStore.subtleFill, in: Capsule())
                        .overlay(Capsule().strokeBorder(themeStore.borderColor, lineWidth: 0.7))

                    Button {
                        toggleRecordingWithHUD()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: engine.isRecording ? "stop.fill" : "record.circle.fill")
                                .font(.system(size: 11))
                            Text(engine.isRecording ? "Detener" : "Grabar")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4.5)
                        .foregroundStyle(.white)
                        .background(engine.isRecording ? Color.orange : Color.red, in: Capsule())
                        .shadow(color: (engine.isRecording ? Color.orange : Color.red).opacity(0.35), radius: 6, y: 2)
                        .scaleEffect(isRecordHovered && !reduceMotion ? 1.04 : 1.0)
                        .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: isRecordHovered)
                        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: engine.isRecording)
                    }
                    .buttonStyle(.plain)
                    .onHover { isRecordHovered = $0 }
                    .help("Inicia la grabación, abre \(app.name) y muestra el overlay movible estilo MSI Afterburner")

                    if engine.activeProcessCount > 1 {
                        Text("\(engine.activeProcessCount) procesos")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(themeStore.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(themeStore.accent.opacity(0.12), in: Capsule())
                    }
                }

                HStack(spacing: 8) {
                    fpsStatusPill
                    Text("·")
                        .foregroundStyle(themeStore.fg.opacity(0.35))
                    Text(engine.gpuDeviceName)
                        .font(.system(size: 11.5))
                        .foregroundStyle(themeStore.fg.opacity(0.55))
                        .lineLimit(1)
                }
            }

            Spacer()

            if engine.isPaused {
                Label("Pausado", systemImage: "pause.circle.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.12), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.orange.opacity(0.25), lineWidth: 0.8))
            } else {
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(Color.green.opacity(livePulse && !reduceMotion ? 0.0 : 0.45))
                            .frame(width: 7, height: 7)
                            .scaleEffect(livePulse && !reduceMotion ? 2.1 : 1.0)
                        Circle()
                            .fill(Color.green)
                            .frame(width: 7, height: 7)
                            .shadow(color: .green.opacity(0.75), radius: 3)
                    }
                    Text(engine.highFluidityMode ? "60 FPS" : "En vivo")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(themeStore.fg.opacity(0.85))
                        .contentTransition(.interpolate)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(themeStore.subtleFill, in: Capsule())
                .overlay(Capsule().strokeBorder(themeStore.borderColor, lineWidth: 0.8))
            }
        }
    }

    private var recordingLiveBanner: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.red)
                .frame(width: 9, height: 9)
                .shadow(color: .red.opacity(0.7), radius: 4)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("Grabando consumo de \(engine.selectedApp?.name ?? "app")")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(themeStore.fg)
                    Text(formatDuration(engine.recordingElapsedSeconds))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(.red)
                    Text("· \(engine.recordedCount) muestras")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(themeStore.fg.opacity(0.6))
                }
                if let file = engine.recordingAutoSaveURL?.lastPathComponent {
                    Text("Respaldo en vivo: \(file)")
                        .font(.system(size: 11))
                        .foregroundStyle(themeStore.fg.opacity(0.5))
                        .lineLimit(1)
                }
            }

            Spacer()

            Button {
                engine.stopRecording(showExportPrompt: true)
            } label: {
                Label("Detener y Exportar", systemImage: "square.and.arrow.up")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.red.opacity(0.11))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.red.opacity(0.35), lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private var fpsStatusPill: some View {
        switch engine.fpsStatus {
        case .measuring(let title):
            HStack(spacing: 5) {
                Image(systemName: "video.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.green)
                Text("Ventana: \(title)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(themeStore.fg.opacity(0.6))
                    .lineLimit(1)
            }
        case .permissionRequired:
            HStack(spacing: 5) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                Text("FPS requiere permiso de Grabación de Pantalla")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
            }
        case .noWindowFound:
            Text("Sin ventana visible para FPS")
                .font(.system(size: 11.5))
                .foregroundStyle(themeStore.fg.opacity(0.5))
        case .idle:
            Text("Iniciando captura de FPS...")
                .font(.system(size: 11.5))
                .foregroundStyle(themeStore.fg.opacity(0.5))
        case .error:
            Text("FPS no disponible")
                .font(.system(size: 11.5))
                .foregroundStyle(.orange)
        }
    }

    private var permissionBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "rectangle.dashed.badge.record")
                .font(.system(size: 18))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Activa 'Grabación de pantalla' para medir FPS y ms reales")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(themeStore.fg)
                Text("CPU, RAM, GPU y temperatura ya están midiendo en vivo.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(themeStore.fg.opacity(0.6))
            }
            Spacer()
            Button("Conceder permiso") {
                engine.recheckPermissionAndRestartFPS()
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.11))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
                )
        )
    }

    private func infoBanner(icon: String, color: Color, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(themeStore.fg.opacity(0.7))
            Spacer()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(color.opacity(0.09))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(color.opacity(0.2), lineWidth: 0.8)
                )
        )
    }

    // MARK: - KPI Grid

    private var kpiGrid: some View {
        let latest = engine.latestSample
        let fps = latest?.fps ?? 0
        let ms = latest?.frameTimeMs ?? 0
        let p99 = latest?.frameTimeP99Ms ?? 0
        let cpu = latest?.cpuPercent ?? 0
        let sysCpu = latest?.systemCpuPercent ?? 0
        let ram = latest?.ramMB ?? 0
        let sysRam = latest?.systemRamMB ?? 0
        let gpu = latest?.gpuPercent ?? 0
        let sysGpu = latest?.systemGpuPercent ?? 0
        let gpuMem = latest?.gpuMemoryMB ?? 0
        let cpuTemp = latest?.cpuTempC
        let gpuTemp = latest?.gpuTempC

        let shownCPU = showSystemCPU ? sysCpu : cpu
        let shownCPUProgress = min(shownCPU / 100.0, 1.0)

        let shownRAM = showSystemRAM ? sysRam : ram
        let shownRAMPct = engine.totalMemoryMB > 0 ? (shownRAM / engine.totalMemoryMB) : 0

        let shownGPU = showSystemGPU ? sysGpu : gpu
        let fpsColor: Color = fps >= 55 ? .green : (fps >= 30 ? .yellow : (fps > 0 ? .red : .secondary))
        let tempColor: Color = {
            let maxT = max(cpuTemp ?? 0, gpuTemp ?? 0)
            if maxT >= 88 { return .red }
            if maxT >= 75 { return .orange }
            return .pink
        }()

        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 6),
            spacing: 12
        ) {
            KPICard(
                title: "FPS",
                value: String(format: "%.0f", fps),
                unit: "fps",
                subtitle: String(format: "Avg %.0f · Max %.0f", engine.fpsStats.avg, engine.fpsStats.max),
                icon: "speedometer",
                accentColor: fpsColor,
                progress: min(fps / 120.0, 1.0)
            )

            KPICard(
                title: "Frame Time",
                value: String(format: "%.1f", ms),
                unit: "ms",
                subtitle: String(format: "P99 %.1f · Avg %.1f", p99, engine.frameTimeStats.avg),
                icon: "timer",
                accentColor: .cyan,
                progress: min(ms / 33.3, 1.0)
            )

            KPICard(
                title: showSystemCPU ? "CPU Mac" : "CPU App",
                value: String(format: "%.1f", shownCPU),
                unit: "%",
                subtitle: showSystemCPU
                    ? String(format: "App: %.1f%% · %d cores", cpu, engine.coreCount)
                    : String(format: "Mac: %.0f%% · %d cores", sysCpu, engine.coreCount),
                icon: "cpu",
                accentColor: themeStore.accent,
                progress: shownCPUProgress,
                scopeBadge: showSystemCPU ? "MAC" : "APP",
                onTap: {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                        showSystemCPU.toggle()
                    }
                }
            )
            .help("Haz clic para alternar entre el CPU de esta app y el CPU total del Mac")

            KPICard(
                title: showSystemRAM ? "RAM Mac" : "RAM App",
                value: shownRAM >= 1024 ? String(format: "%.2f", shownRAM / 1024.0) : String(format: "%.0f", shownRAM),
                unit: shownRAM >= 1024 ? "GB" : "MB",
                subtitle: showSystemRAM
                    ? String(format: "%.0f%% · App: %.0f MB", shownRAMPct * 100.0, ram)
                    : String(format: "%.1f%% · Mac: %.1f GB", shownRAMPct * 100.0, sysRam / 1024.0),
                icon: "memorychip",
                accentColor: .purple,
                progress: shownRAMPct,
                scopeBadge: showSystemRAM ? "MAC" : "APP",
                onTap: {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                        showSystemRAM.toggle()
                    }
                }
            )
            .help("Haz clic para alternar entre la RAM de esta app y la RAM total del Mac")

            KPICard(
                title: showSystemGPU ? "GPU Mac" : "GPU App",
                value: String(format: "%.1f", shownGPU),
                unit: "%",
                subtitle: showSystemGPU
                    ? (gpuMem > 0 ? String(format: "App: %.1f%% · Mem: %.0f MB", gpu, gpuMem) : String(format: "App: %.1f%%", gpu))
                    : String(format: "Mac: %.0f%% · Avg %.1f%%", sysGpu, engine.gpuStats.avg),
                icon: "display",
                accentColor: .orange,
                progress: min(shownGPU / 100.0, 1.0),
                scopeBadge: showSystemGPU ? "MAC" : "APP",
                onTap: {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                        showSystemGPU.toggle()
                    }
                }
            )
            .help("Haz clic para alternar entre la GPU de esta app y la GPU total del Mac")

            KPICard(
                title: "Temperatura",
                value: cpuTemp.map { String(format: "%.0f", $0) } ?? "--",
                unit: "°C",
                subtitle: gpuTemp.map { String(format: "GPU: %.0f°C · SMC", $0) } ?? "CPU SMC",
                icon: "thermometer.medium",
                accentColor: tempColor,
                progress: min((cpuTemp ?? 0) / 105.0, 1.0)
            )
        }
    }

    // MARK: - Zephium Floating Footer Pills

    private var zephiumFooterBar: some View {
        HStack(spacing: 10) {
            Spacer()
            footerPill(
                icon: "cpu.fill",
                label: "Chip",
                value: engine.chipName
            )
            footerPill(
                icon: "cpu",
                label: "Núcleos",
                value: "\(engine.coreCount) hilos"
            )
            footerPill(
                icon: "memorychip",
                label: "Memoria",
                value: String(format: "%.0f GB", engine.totalMemoryMB / 1024.0)
            )
            footerPill(
                icon: "bolt.horizontal.circle",
                label: "MCP",
                value: "127.0.0.1:47621"
            )
            Spacer()
        }
    }

    private func footerPill(icon: String, label: String, value: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10.5))
                .foregroundStyle(themeStore.fg.opacity(0.5))
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(themeStore.fg.opacity(0.55))
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(themeStore.fg.opacity(0.9))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(themeStore.subtleFill, in: Capsule())
        .overlay(Capsule().strokeBorder(themeStore.borderColor, lineWidth: 0.7))
    }

    // MARK: - Small UI Helpers

    private func sidebarIconButton(icon: String, active: Bool, help: String, action: @escaping () -> Void) -> some View {
        HoverScaleIconButton(icon: icon, active: active, accent: themeStore.accent, fg: themeStore.fg, help: help, action: action)
    }

    private func dockPillIcon(_ systemName: String, tint: Color) -> some View {
        HoverDockPill(systemName: systemName, tint: tint, subtleFill: themeStore.subtleFill, borderColor: themeStore.borderColor)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

// MARK: - Tactile Hover Buttons

private struct HoverScaleIconButton: View {
    let icon: String
    let active: Bool
    let accent: Color
    let fg: Color
    let help: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(active ? accent : fg.opacity(isHovered ? 0.92 : 0.65))
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(active ? accent.opacity(0.18) : (isHovered ? fg.opacity(0.08) : Color.clear))
                )
                .scaleEffect(isHovered && !reduceMotion ? 1.08 : 1.0)
                .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.72), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
    }
}

private struct HoverDockPill: View {
    let systemName: String
    let tint: Color
    let subtleFill: Color
    let borderColor: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 30, height: 30)
            .background(subtleFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isHovered ? tint.opacity(0.45) : borderColor, lineWidth: 0.8)
            )
            .scaleEffect(isHovered && !reduceMotion ? 1.08 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

// MARK: - Zephium Sidebar App Row

private struct ZephiumAppRow: View {
    let app: MonitoredApp
    let isSelected: Bool
    @ObservedObject var themeStore: ThemeStore
    let selectionNamespace: Namespace.ID
    let onSelect: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 9) {
                Image(nsImage: app.icon)
                    .resizable()
                    .frame(width: 20, height: 20)
                    .scaleEffect(isHovered && !reduceMotion ? 1.08 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.74), value: isHovered)

                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? themeStore.fg : themeStore.fg.opacity(0.82))
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Text(String(format: "%.0f%%", app.cpuPercent))
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(themeStore.fg.opacity(0.48))
                        Text("·")
                            .font(.system(size: 10))
                            .foregroundStyle(themeStore.fg.opacity(0.32))
                        Text(app.ramMB >= 1024 ? String(format: "%.1f GB", app.ramMB / 1024.0) : String(format: "%.0f MB", app.ramMB))
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(themeStore.fg.opacity(0.48))
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(themeStore.selectedPillFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(themeStore.borderColor, lineWidth: 0.7)
                        )
                        .shadow(color: !themeStore.isDarkMode ? Color.black.opacity(0.06) : Color.black.opacity(0.20), radius: 4, y: 1)
                        .matchedGeometryEffect(id: "sidebarSelectedApp", in: selectionNamespace)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(themeStore.hoverPillFill)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isHovered)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Export Sheet

struct ExportRecordingSheet: View {
    let session: RecordingSessionSummary
    let onClose: () -> Void

    @EnvironmentObject private var themeStore: ThemeStore
    @State private var selectedFormat: ExportFormat = .json
    @State private var lastExportedURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Grabación finalizada")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(themeStore.fg)
                    Text("\(session.appName) · \(session.samples.count) muestras · \(String(format: "%.1f s", session.durationSeconds))")
                        .font(.system(size: 12.5))
                        .foregroundStyle(themeStore.fg.opacity(0.6))
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(themeStore.fg.opacity(0.5))
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                miniStat("FPS Prom", String(format: "%.1f", session.avgFPS), "Máx \(String(format: "%.0f", session.maxFPS))", .green)
                miniStat("Frame Time", String(format: "%.1f ms", session.avgFrameTimeMs), "P99 \(String(format: "%.1f", session.p99FrameTimeMs))", .cyan)
                miniStat("CPU Prom", String(format: "%.1f%%", session.avgCPU), "Pico \(String(format: "%.0f%%", session.maxCPU))", themeStore.accent)
                miniStat("RAM Prom", String(format: "%.0f MB", session.avgRAM), "Pico \(String(format: "%.0f MB", session.maxRAM))", .purple)
                miniStat("GPU Prom", String(format: "%.0f%%", session.avgGPU), "Pico \(String(format: "%.0f%%", session.maxGPU))", .orange)
                miniStat("Temp CPU", session.avgCPUTemp.map { String(format: "%.0f°C", $0) } ?? "--", session.avgGPUTemp.map { String(format: "GPU %.0f°C", $0) } ?? "SMC", .pink)
            }

            Divider().overlay(themeStore.borderColor)

            VStack(alignment: .leading, spacing: 8) {
                Text("Formato de exportación")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(themeStore.fg.opacity(0.6))

                Picker("Formato", selection: $selectedFormat) {
                    ForEach(ExportFormat.allCases) { format in
                        Text(format.rawValue).tag(format)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if let exported = lastExportedURL {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Exportado: \(exported.lastPathComponent)")
                        .font(.system(size: 12))
                        .foregroundStyle(themeStore.fg)
                        .lineLimit(1)
                    Spacer()
                    Button("Ver en Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([exported])
                    }
                    .buttonStyle(.link)
                }
                .padding(10)
                .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }

            HStack {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([session.autoSavedURL])
                } label: {
                    Label("Ver respaldo automático", systemImage: "folder")
                }

                Spacer()

                Button("Cerrar") {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)

                Button {
                    if let url = RecordingManager.export(session, format: selectedFormat) {
                        lastExportedURL = url
                    }
                } label: {
                    Label("Exportar \(selectedFormat.fileExtension.uppercased())...", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 580)
        .background(themeStore.ground)
    }

    private func miniStat(_ title: String, _ value: String, _ sub: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(sub)
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(themeStore.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(themeStore.borderColor, lineWidth: 0.7))
    }
}
