import Foundation
import ScreenCaptureKit
import CoreMedia
import CoreGraphics
import QuartzCore
import AppKit

final class FPSMonitor: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let sampleQueue = DispatchQueue(label: "com.macperf.fps.queue", qos: .userInteractive)
    private let lock = NSLock()

    // Timestamps (CACurrentMediaTime) of delivered complete frames within rolling window
    private var frameTimestamps: [CFTimeInterval] = []
    private var frameDeltasMs: [Double] = []
    private var lastFrameTime: CFTimeInterval?
    private var currentPID: pid_t?

    var onStatusChange: ((FPSStatus) -> Void)?

    static func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestScreenRecordingPermission() {
        _ = CGRequestScreenCaptureAccess()
    }

    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func startMonitoring(pid: pid_t) {
        stop()
        // Never capture MacPerf itself — self-capture creates a 100% GPU WindowServer feedback loop!
        guard pid != ProcessInfo.processInfo.processIdentifier else {
            notifyStatus(.idle)
            return
        }
        currentPID = pid

        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)

                // Find the largest normal window belonging to this PID
                let matchingWindows = content.windows.filter { window in
                    window.owningApplication?.processID == pid &&
                    window.frame.width >= 50 &&
                    window.frame.height >= 50 &&
                    window.windowLayer == 0
                }

                guard let targetWindow = matchingWindows.max(by: {
                    ($0.frame.width * $0.frame.height) < ($1.frame.width * $1.frame.height)
                }) else {
                    notifyStatus(.noWindowFound)
                    return
                }

                // Ensure we weren't switched to another PID while awaiting
                guard currentPID == pid else { return }

                let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
                let config = SCStreamConfiguration()
                // Lightweight NV12 capture up to 120 FPS (ProMotion / high-refresh displays on Apple Silicon)
                config.width = 64
                config.height = 64
                config.scalesToFit = true
                config.minimumFrameInterval = CMTime(value: 1, timescale: 120)
                config.queueDepth = 3
                config.showsCursor = false
                config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

                let newStream = SCStream(filter: filter, configuration: config, delegate: self)
                try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
                try await newStream.startCapture()

                self.stream = newStream
                let title = targetWindow.title?.isEmpty == false ? targetWindow.title! : (targetWindow.owningApplication?.applicationName ?? "Ventana")
                notifyStatus(.measuring(windowTitle: title))
            } catch {
                let msg = error.localizedDescription.lowercased()
                if !Self.hasScreenRecordingPermission() || msg.contains("declined") || msg.contains("permission") || msg.contains("tcc") || msg.contains("not permitted") {
                    notifyStatus(.permissionRequired)
                } else {
                    notifyStatus(.error(error.localizedDescription))
                }
            }
        }
    }

    func stop() {
        currentPID = nil
        let existing = stream
        stream = nil
        if let existing {
            Task {
                try? await existing.stopCapture()
            }
        }
        lock.lock()
        frameTimestamps.removeAll()
        frameDeltasMs.removeAll()
        lastFrameTime = nil
        lock.unlock()
        notifyStatus(.idle)
    }

    /// Reads current FPS, average frame time (ms), and P99 / worst frame time (ms).
    func readMetrics() -> (fps: Double, frameTimeMs: Double, p99Ms: Double) {
        let now = CACurrentMediaTime()
        let windowSeconds: CFTimeInterval = 1.0

        lock.lock()
        // Keep only frames within the last 1.0 second
        frameTimestamps.removeAll { now - $0 > windowSeconds }
        let count = frameTimestamps.count

        // If no frames in the last 1.2s, clear deltas
        if let last = lastFrameTime, now - last > 1.2 {
            frameDeltasMs.removeAll()
        }
        let deltas = frameDeltasMs
        lock.unlock()

        guard count > 0 else {
            return (0, 0, 0)
        }

        let fps = Double(count) / windowSeconds
        let avgMs: Double
        let p99Ms: Double

        if !deltas.isEmpty {
            avgMs = deltas.reduce(0, +) / Double(deltas.count)
            let sorted = deltas.sorted()
            let p99Idx = min(sorted.count - 1, Int(Double(sorted.count) * 0.99))
            p99Ms = sorted[p99Idx]
        } else {
            avgMs = 1000.0 / max(fps, 1.0)
            p99Ms = avgMs
        }

        return (fps, avgMs, p99Ms)
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }

        // Only count complete newly rendered frames (ignore idle/blank/suspended frames)
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let first = attachments.first,
           let statusRaw = first[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw) {
            guard status == .complete else { return }
        }

        let now = CACurrentMediaTime()
        lock.lock()
        if let prev = lastFrameTime {
            let deltaMs = (now - prev) * 1000.0
            if deltaMs > 0.5 && deltaMs < 2000.0 {
                frameDeltasMs.append(deltaMs)
                if frameDeltasMs.count > 240 {
                    frameDeltasMs.removeFirst(frameDeltasMs.count - 240)
                }
            }
        }
        lastFrameTime = now
        frameTimestamps.append(now)
        lock.unlock()
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        notifyStatus(.error(error.localizedDescription))
    }

    private func notifyStatus(_ status: FPSStatus) {
        DispatchQueue.main.async { [weak self] in
            self?.onStatusChange?(status)
        }
    }
}
