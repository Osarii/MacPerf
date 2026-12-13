import Foundation
import AppKit

struct MonitoredApp: Identifiable, Hashable {
    let id: String // bundleIdentifier or "pid-\(pid)"
    let pid: pid_t
    let name: String
    let bundleIdentifier: String?
    let bundleURL: URL?
    let icon: NSImage
    var cpuPercent: Double = 0
    var ramMB: Double = 0
    var processCount: Int = 1

    static func == (lhs: MonitoredApp, rhs: MonitoredApp) -> Bool {
        lhs.id == rhs.id && lhs.pid == rhs.pid
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(pid)
    }
}

struct MetricSample: Identifiable {
    let id = UUID()
    let timestamp: Date
    let fps: Double
    let frameTimeMs: Double
    let frameTimeP99Ms: Double
    let cpuPercent: Double
    let systemCpuPercent: Double
    let ramMB: Double
    let systemRamMB: Double
    let gpuPercent: Double
    let systemGpuPercent: Double
    let gpuMemoryMB: Double
    let cpuTempC: Double?
    let gpuTempC: Double?
}

struct ThermalSnapshot {
    let cpuTempC: Double?
    let gpuTempC: Double?
}

struct MetricStats {
    var current: Double = 0
    var avg: Double = 0
    var min: Double = 0
    var max: Double = 0

    static func compute(from values: [Double]) -> MetricStats {
        guard let last = values.last else { return MetricStats() }
        let sum = values.reduce(0, +)
        let avg = sum / Double(values.count)
        let minVal = values.min() ?? 0
        let maxVal = values.max() ?? 0
        return MetricStats(current: last, avg: avg, min: minVal, max: maxVal)
    }
}

struct GPUSnapshot {
    let appUtilizationPercent: Double
    let systemUtilizationPercent: Double
    let memoryUsedMB: Double
    let deviceName: String
}

enum FPSStatus: Equatable {
    case idle
    case measuring(windowTitle: String)
    case permissionRequired
    case noWindowFound
    case error(String)
}
