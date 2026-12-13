import Foundation
import AppKit
import Combine

@MainActor
final class TelemetryEngine: ObservableObject {
    @Published var runningApps: [MonitoredApp] = []
    @Published var selectedApp: MonitoredApp?
    @Published var samples: [MetricSample] = []
    @Published var fpsStatus: FPSStatus = .idle
    @Published var gpuDeviceName: String = "GPU"
    @Published var isPaused: Bool = false
    @Published var isRecording: Bool = false
    @Published var recordedCount: Int = 0
    @Published var recordingElapsedSeconds: TimeInterval = 0
    @Published var recordingAutoSaveURL: URL?
    @Published var pendingExportSession: RecordingSessionSummary?
    @Published var completedSessions: [RecordingSessionSummary] = []
    @Published var hasScreenPermission: Bool = FPSMonitor.hasScreenRecordingPermission()
    @Published var activeProcessCount: Int = 1
    @Published var highFluidityMode: Bool = true {
        didSet {
            if !isSleepingInBackground && !isPaused {
                scheduleSampleTimer(interval: effectiveSampleInterval, tolerance: highFluidityMode ? 0.04 : 0.2)
            }
        }
    }

    private let systemMonitor = SystemMonitor()
    private let fpsMonitor = FPSMonitor()
    private let recordingManager = RecordingManager()
    private let samplerQueue = DispatchQueue(label: "com.macperf.telemetry.bg", qos: .userInitiated)
    private var isSamplingInFlight = false
    private var isMainWindowActive = true
    private var isHUDActive = false
    private var isSleepingInBackground = false
    private var sampleTimer: Timer?
    private var appsTimer: Timer?

    let maxHistorySamples = 180 // >60 seconds even at 0.4s high-fluidity cadence

    var totalMemoryMB: Double { systemMonitor.totalMemoryMB }
    var coreCount: Int { systemMonitor.coreCount }
    var chipName: String { systemMonitor.chipName }
    var isAppleSilicon: Bool { systemMonitor.isAppleSilicon }

    var effectiveSampleInterval: TimeInterval {
        if isRecording { return 0.4 }
        return highFluidityMode ? 0.4 : 1.0
    }

    var latestSample: MetricSample? { samples.last }

    var fpsStats: MetricStats {
        MetricStats.compute(from: samples.map(\.fps))
    }

    var frameTimeStats: MetricStats {
        MetricStats.compute(from: samples.map(\.frameTimeMs))
    }

    var cpuStats: MetricStats {
        MetricStats.compute(from: samples.map(\.cpuPercent))
    }

    var ramStats: MetricStats {
        MetricStats.compute(from: samples.map(\.ramMB))
    }

    var gpuStats: MetricStats {
        MetricStats.compute(from: samples.map(\.gpuPercent))
    }

    init() {
        fpsMonitor.onStatusChange = { [weak self] status in
            self?.fpsStatus = status
            if case .measuring = status {
                self?.hasScreenPermission = true
            } else if case .permissionRequired = status {
                self?.hasScreenPermission = false
            }
        }
        refreshRunningApps()
        startTimers()

        if selectedApp == nil {
            let myPID = ProcessInfo.processInfo.processIdentifier
            if let first = runningApps.first(where: { $0.pid != myPID }) ?? runningApps.first {
                selectApp(first)
            }
        }
    }

    deinit {
        sampleTimer?.invalidate()
        appsTimer?.invalidate()
        fpsMonitor.stop()
    }

    func selectApp(_ app: MonitoredApp) {
        if selectedApp?.pid == app.pid { return }
        if isRecording {
            stopRecording(showExportPrompt: true)
        }
        let monitor = systemMonitor
        samplerQueue.async {
            monitor.invalidatePIDCache()
        }
        selectedApp = app
        samples.removeAll()
        activeProcessCount = app.processCount
        hasScreenPermission = FPSMonitor.hasScreenRecordingPermission()
        fpsMonitor.startMonitoring(pid: app.pid)
        takeSample()
    }

    func recheckPermissionAndRestartFPS() {
        hasScreenPermission = FPSMonitor.hasScreenRecordingPermission()
        if !hasScreenPermission {
            FPSMonitor.requestScreenRecordingPermission()
            FPSMonitor.openScreenRecordingSettings()
        } else if let app = selectedApp {
            fpsMonitor.startMonitoring(pid: app.pid)
        }
    }

    /// Called when MacPerf gains/loses focus or the HUD opens/closes.
    /// Automatically puts MacPerf into 0% CPU / 0% GPU sleep when in the background (not recording & HUD closed).
    func setActivityState(windowActive: Bool? = nil, hudVisible: Bool? = nil) {
        if let windowActive { isMainWindowActive = windowActive }
        if let hudVisible { isHUDActive = hudVisible }
        evaluateBackgroundSleep()
    }

    private func evaluateBackgroundSleep() {
        let shouldWork = !isPaused && (isMainWindowActive || isHUDActive || isRecording)
        if !shouldWork {
            if !isSleepingInBackground {
                isSleepingInBackground = true
                sampleTimer?.invalidate()
                sampleTimer = nil
                appsTimer?.invalidate()
                appsTimer = nil
                fpsMonitor.stop()
            }
        } else if isSleepingInBackground {
            isSleepingInBackground = false
            startTimers(recording: isRecording)
            if let app = selectedApp {
                fpsMonitor.startMonitoring(pid: app.pid)
                takeSample()
            }
        }
    }

    func togglePause() {
        isPaused.toggle()
        evaluateBackgroundSleep()
    }

    func clearHistory() {
        samples.removeAll()
    }

    func toggleRecording() {
        if isRecording {
            stopRecording(showExportPrompt: true)
        } else {
            startRecording()
        }
    }

    func startRecording(activateTargetApp: Bool = false) {
        guard let app = selectedApp else { return }
        if isPaused { isPaused = false }
        let url = recordingManager.start(appName: app.name, pid: app.pid)
        recordingAutoSaveURL = url
        recordedCount = 0
        recordingElapsedSeconds = 0
        isRecording = true
        isSleepingInBackground = false
        startTimers(recording: true)

        if activateTargetApp {
            activateSelectedApp()
        }

        // Ensure FPS stream is attached (retries if window was just unhidden or permission granted)
        if case .measuring = fpsStatus {
            // already measuring
        } else {
            let pid = app.pid
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.fpsMonitor.startMonitoring(pid: pid)
            }
        }
    }

    func activateSelectedApp() {
        guard let app = selectedApp else { return }
        let myPID = ProcessInfo.processInfo.processIdentifier
        guard app.pid != myPID else { return }

        if let running = NSRunningApplication(processIdentifier: app.pid) {
            if running.isHidden {
                running.unhide()
            }
            running.activate()
        } else if let bundleURL = app.bundleURL {
            NSWorkspace.shared.openApplication(at: bundleURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func stopRecording(showExportPrompt: Bool = true) {
        guard isRecording else { return }
        isRecording = false
        if let summary = recordingManager.finish(gpuName: gpuDeviceName) {
            completedSessions.insert(summary, at: 0)
            if showExportPrompt {
                pendingExportSession = summary
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        recordingAutoSaveURL = nil
        if !isSleepingInBackground {
            scheduleSampleTimer(interval: effectiveSampleInterval, tolerance: highFluidityMode ? 0.04 : 0.2)
        }
        evaluateBackgroundSleep()
    }

    func openRecordingsFolder() {
        NSWorkspace.shared.open(RecordingManager.recordingsDirectory)
    }

    func refreshRunningApps() {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let workspaceApps = NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular &&
            !app.isTerminated &&
            app.processIdentifier > 0 &&
            app.processIdentifier != myPID
        }

        let snapshots: [(id: String, pid: pid_t, name: String, bundleId: String?, bundleURL: URL?, icon: NSImage)] = workspaceApps.map { nsApp in
            let pid = nsApp.processIdentifier
            let name = nsApp.localizedName ?? nsApp.bundleIdentifier ?? "PID \(pid)"
            let id = nsApp.bundleIdentifier ?? "pid-\(pid)"
            let icon = nsApp.icon ?? NSWorkspace.shared.icon(for: .applicationBundle)
            return (id, pid, name, nsApp.bundleIdentifier, nsApp.bundleURL, icon)
        }

        let monitor = systemMonitor
        samplerQueue.async { [weak self] in
            var measured: [(pid: pid_t, cpu: Double, ram: Double)] = []
            measured.reserveCapacity(snapshots.count)
            for item in snapshots {
                let q = monitor.quickMeasure(pid: item.pid)
                measured.append((item.pid, q.cpuPercent, q.ramMB))
            }
            let byPID = Dictionary(uniqueKeysWithValues: measured.map { ($0.pid, ($0.cpu, $0.ram)) })

            Task { @MainActor [weak self] in
                guard let self else { return }
                var updated = snapshots.map { item -> MonitoredApp in
                    let m = byPID[item.pid] ?? (0, 0)
                    return MonitoredApp(
                        id: item.id,
                        pid: item.pid,
                        name: item.name,
                        bundleIdentifier: item.bundleId,
                        bundleURL: item.bundleURL,
                        icon: item.icon,
                        cpuPercent: m.0,
                        ramMB: m.1,
                        processCount: 1
                    )
                }

                updated.sort { lhs, rhs in
                    if abs(lhs.ramMB - rhs.ramMB) > 50 {
                        return lhs.ramMB > rhs.ramMB
                    }
                    return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }

                self.runningApps = updated

                if let current = self.selectedApp,
                   !updated.contains(where: { $0.pid == current.pid }) {
                    if self.isRecording {
                        self.stopRecording(showExportPrompt: true)
                    }
                    self.fpsMonitor.stop()
                    self.selectedApp = updated.first
                    if let next = self.selectedApp {
                        self.fpsMonitor.startMonitoring(pid: next.pid)
                    }
                } else if self.selectedApp == nil {
                    let myPID = ProcessInfo.processInfo.processIdentifier
                    if let first = updated.first(where: { $0.pid != myPID }) ?? updated.first {
                        self.selectApp(first)
                    }
                }
            }
        }
    }

    private func scheduleSampleTimer(interval: TimeInterval, tolerance: TimeInterval) {
        sampleTimer?.invalidate()
        let sTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let engine = self else { return }
            Task { @MainActor in
                engine.takeSample()
            }
        }
        sTimer.tolerance = tolerance
        sampleTimer = sTimer
    }

    private func startTimers(recording: Bool = false) {
        let interval = recording ? 0.4 : (highFluidityMode ? 0.4 : 1.0)
        let tolerance = (recording || highFluidityMode) ? 0.04 : 0.2
        scheduleSampleTimer(interval: interval, tolerance: tolerance)

        appsTimer?.invalidate()
        let aTimer = Timer.scheduledTimer(withTimeInterval: highFluidityMode ? 5.0 : 8.0, repeats: true) { [weak self] _ in
            guard let engine = self else { return }
            Task { @MainActor in
                engine.refreshRunningApps()
            }
        }
        aTimer.tolerance = 2.0
        appsTimer = aTimer
    }

    private func takeSample() {
        guard !isPaused, !isSamplingInFlight, let app = selectedApp else { return }
        isSamplingInFlight = true

        let monitor = systemMonitor
        let fpsMon = fpsMonitor
        let targetApp = app

        samplerQueue.async { [weak self] in
            // All heavy IOKit, AppleSMC, and libproc syscalls run off the main UI thread
            let procMetrics = monitor.measureApp(targetApp)
            let sysCPU = monitor.systemCPUPercent()
            let sysRAM = monitor.systemRAMUsedMB()
            let gpu = monitor.measureGPU(for: targetApp)
            let thermal = monitor.measureTemperatures()
            let fpsData = fpsMon.readMetrics()

            let sample = MetricSample(
                timestamp: Date(),
                fps: fpsData.fps,
                frameTimeMs: fpsData.frameTimeMs,
                frameTimeP99Ms: fpsData.p99Ms,
                cpuPercent: procMetrics.cpuPercent,
                systemCpuPercent: sysCPU,
                ramMB: procMetrics.ramMB,
                systemRamMB: sysRAM,
                gpuPercent: gpu.appUtilizationPercent,
                systemGpuPercent: gpu.systemUtilizationPercent,
                gpuMemoryMB: gpu.memoryUsedMB,
                cpuTempC: thermal.cpuTempC,
                gpuTempC: thermal.gpuTempC
            )

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSamplingInFlight = false
                guard !self.isPaused, self.selectedApp?.pid == targetApp.pid else { return }

                self.gpuDeviceName = gpu.deviceName
                self.activeProcessCount = procMetrics.processCount

                self.samples.append(sample)
                if self.samples.count > self.maxHistorySamples {
                    self.samples.removeFirst(self.samples.count - self.maxHistorySamples)
                }

                if self.isRecording {
                    self.recordingManager.append(sample)
                    self.recordedCount = self.recordingManager.samples.count
                    if let started = self.recordingManager.startedAt {
                        self.recordingElapsedSeconds = Date().timeIntervalSince(started)
                    }
                }
            }
        }
    }
}
