import Foundation
import Darwin
import IOKit
import AppKit

final class SystemMonitor {
    private struct ProcCPUSample {
        let totalTimeNs: UInt64
        let timestamp: TimeInterval
    }

    private var prevProcSamples: [pid_t: ProcCPUSample] = [:]
    private var prevHostCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var prevAppGPUTime: (rootPID: pid_t, totalNs: UInt64, timestamp: TimeInterval, lastPct: Double)?
    private var cachedRelatedPIDs: (rootPID: pid_t, pids: [pid_t], updatedAt: TimeInterval)?
    private var cachedCPUKey: String?
    private var cachedGPUKey: String?
    private var smcConnection: io_connect_t = 0
    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64
    let totalMemoryMB: Double
    let coreCount: Int
    let chipName: String
    let isAppleSilicon: Bool

    init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        self.timebaseNumer = UInt64(info.numer)
        self.timebaseDenom = UInt64(max(info.denom, 1))
        self.totalMemoryMB = Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0)
        self.coreCount = ProcessInfo.processInfo.activeProcessorCount
        self.chipName = Self.detectChipName()
        #if arch(arm64)
        self.isAppleSilicon = true
        #else
        self.isAppleSilicon = false
        #endif
        self.smcConnection = Self.openSMC()
    }

    private static func detectChipName() -> String {
        var size: size_t = 0
        if sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 {
            var buffer = [CChar](repeating: 0, count: size)
            if sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 {
                let raw = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty { return raw }
            }
        }
        #if arch(arm64)
        return "Apple Silicon"
        #else
        return "Mac"
        #endif
    }

    deinit {
        if smcConnection != 0 {
            IOServiceClose(smcConnection)
        }
    }

    // MARK: - Process Tree Discovery

    /// Returns all PIDs belonging to a given app (cached for 4 seconds to minimize kernel syscalls and energy use).
    func relatedPIDs(for app: MonitoredApp) -> [pid_t] {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = cachedRelatedPIDs,
           cached.rootPID == app.pid,
           now - cached.updatedAt < 4.0 {
            return cached.pids
        }

        let allPIDs = listAllPIDs()
        var matched = Set<pid_t>([app.pid])
        let bundlePrefix = app.bundleURL?.path

        var parentMap: [pid_t: pid_t] = [:]
        for pid in allPIDs where pid > 0 {
            if let ppid = parentPID(of: pid) {
                parentMap[pid] = ppid
            }
            if let prefix = bundlePrefix, !prefix.isEmpty {
                if let path = executablePath(of: pid), path.hasPrefix(prefix) {
                    matched.insert(pid)
                }
            }
        }

        for _ in 0..<3 {
            var added = false
            for (pid, ppid) in parentMap {
                if matched.contains(ppid) && !matched.contains(pid) {
                    matched.insert(pid)
                    added = true
                }
            }
            if !added { break }
        }

        let result = Array(matched)
        cachedRelatedPIDs = (app.pid, result, now)
        return result
    }

    func invalidatePIDCache() {
        cachedRelatedPIDs = nil
        prevAppGPUTime = nil
    }

    // MARK: - Per-App CPU & RAM

    func measureApp(_ app: MonitoredApp) -> (cpuPercent: Double, ramMB: Double, processCount: Int) {
        let pids = relatedPIDs(for: app)
        let now = ProcessInfo.processInfo.systemUptime

        var totalCPU: Double = 0
        var totalRAMBytes: UInt64 = 0
        var aliveCount = 0

        for pid in pids {
            var taskInfo = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            let ret = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, size)
            guard ret == size else { continue }
            aliveCount += 1

            // CPU calculation using Mach timebase
            let rawTicks = taskInfo.pti_total_user &+ taskInfo.pti_total_system
            let totalNs = (rawTicks / timebaseDenom) * timebaseNumer

            if let prev = prevProcSamples[pid] {
                let dt = now - prev.timestamp
                if dt > 0.05 && totalNs >= prev.totalTimeNs {
                    let deltaNs = Double(totalNs - prev.totalTimeNs)
                    let cpuPct = (deltaNs / (dt * 1_000_000_000.0)) * 100.0
                    if cpuPct.isFinite && cpuPct >= 0 {
                        totalCPU += cpuPct
                    }
                }
            }
            prevProcSamples[pid] = ProcCPUSample(totalTimeNs: totalNs, timestamp: now)

            // RAM calculation: prefer physical footprint (matches Activity Monitor)
            if let footprint = physicalFootprintBytes(of: pid), footprint > 0 {
                totalRAMBytes &+= footprint
            } else {
                totalRAMBytes &+= taskInfo.pti_resident_size
            }
        }

        // Prune stale PIDs occasionally
        if prevProcSamples.count > 2000 {
            let activeSet = Set(listAllPIDs())
            prevProcSamples = prevProcSamples.filter { activeSet.contains($0.key) }
        }

        let ramMB = Double(totalRAMBytes) / (1024.0 * 1024.0)
        // Normalize across total logical cores so 0-100% matches CPU Mac and standard 0-100% gauges
        let normalizedCPU = totalCPU / Double(max(coreCount, 1))
        return (min(max(normalizedCPU, 0), 100.0), ramMB, max(aliveCount, 1))
    }

    /// Lightweight single-PID measurement for sidebar list badges.
    func quickMeasure(pid: pid_t) -> (cpuPercent: Double, ramMB: Double) {
        var taskInfo = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        let ret = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, size)
        guard ret == size else { return (0, 0) }

        let now = ProcessInfo.processInfo.systemUptime
        let rawTicks = taskInfo.pti_total_user &+ taskInfo.pti_total_system
        let totalNs = (rawTicks / timebaseDenom) * timebaseNumer
        var cpuPct = 0.0

        if let prev = prevProcSamples[pid] {
            let dt = now - prev.timestamp
            if dt > 0.1 && totalNs >= prev.totalTimeNs {
                let deltaNs = Double(totalNs - prev.totalTimeNs)
                cpuPct = (deltaNs / (dt * 1_000_000_000.0)) * 100.0
            }
        }
        prevProcSamples[pid] = ProcCPUSample(totalTimeNs: totalNs, timestamp: now)

        let bytes = physicalFootprintBytes(of: pid) ?? taskInfo.pti_resident_size
        let normalized = cpuPct / Double(max(coreCount, 1))
        return (min(max(0, normalized), 100.0), Double(bytes) / (1024.0 * 1024.0))
    }

    // MARK: - System-Wide CPU

    func systemCPUPercent() -> Double {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )
        guard result == KERN_SUCCESS, let info = cpuInfo else { return 0 }
        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0

        for i in 0..<Int(numCPUs) {
            let base = i * Int(CPU_STATE_MAX)
            user += UInt64(info[base + Int(CPU_STATE_USER)])
            system += UInt64(info[base + Int(CPU_STATE_SYSTEM)])
            idle += UInt64(info[base + Int(CPU_STATE_IDLE)])
            nice += UInt64(info[base + Int(CPU_STATE_NICE)])
        }

        defer {
            prevHostCPUTicks = (user, system, idle, nice)
        }

        guard let prev = prevHostCPUTicks else { return 0 }
        let dUser = user >= prev.user ? user - prev.user : 0
        let dSys = system >= prev.system ? system - prev.system : 0
        let dIdle = idle >= prev.idle ? idle - prev.idle : 0
        let dNice = nice >= prev.nice ? nice - prev.nice : 0

        let total = Double(dUser + dSys + dIdle + dNice)
        guard total > 0 else { return 0 }
        return (Double(dUser + dSys + dNice) / total) * 100.0
    }

    // MARK: - System-Wide RAM Used (matches Activity Monitor)

    func systemRAMUsedMB() -> Double {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }

        var pageSize: vm_size_t = 4096
        host_page_size(mach_host_self(), &pageSize)

        // Activity Monitor "Memory Used" = App Memory (internal - purgeable) + Wired + Compressed
        let internalPages = UInt64(vmStats.internal_page_count)
        let purgeablePages = UInt64(vmStats.purgeable_count)
        let appPages = internalPages > purgeablePages ? (internalPages - purgeablePages) : 0
        let wiredPages = UInt64(vmStats.wire_count)
        let compressedPages = UInt64(vmStats.compressor_page_count)

        let usedBytes = Double(appPages + wiredPages + compressedPages) * Double(pageSize)
        return usedBytes / (1024.0 * 1024.0)
    }

    // MARK: - GPU Utilization (Per-App via IOAccel accumulatedGPUTime + System via PerformanceStatistics)

    func measureGPU(for app: MonitoredApp) -> GPUSnapshot {
        let targetPIDs = Set(relatedPIDs(for: app))
        let now = ProcessInfo.processInfo.systemUptime

        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOAccelerator")
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else {
            return GPUSnapshot(appUtilizationPercent: 0, systemUtilizationPercent: 0, memoryUsedMB: 0, deviceName: "GPU")
        }
        defer { IOObjectRelease(iterator) }

        var bestSysUtil: Double = 0
        var bestMemMB: Double = 0
        var bestName: String = "GPU"
        var appTotalGPUNs: UInt64 = 0
        let maxReasonableMemBytes: Double = 128.0 * 1024 * 1024 * 1024

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }

            // 1. System GPU stats from PerformanceStatistics
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let props = propsRef?.takeRetainedValue() as? [String: Any] {

                var name = bestName
                if let modelData = props["model"] as? Data,
                   let modelStr = String(data: modelData, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters.union(.whitespaces)),
                   !modelStr.isEmpty {
                    name = modelStr
                } else if let modelStr = props["model"] as? String, !modelStr.isEmpty {
                    name = modelStr
                } else if let ioClass = props["IOClass"] as? String {
                    name = ioClass
                }

                if let stats = props["PerformanceStatistics"] as? [String: Any] {
                    let utilKeys = [
                        "Device Utilization %",
                        "Renderer Utilization %",
                        "Tiler Utilization %",
                        "Device Unit 0 Utilization %"
                    ]
                    var localUtil: Double = 0
                    for key in utilKeys {
                        if let num = stats[key] as? NSNumber {
                            let v = num.doubleValue
                            if v >= 0 && v <= 100 {
                                localUtil = max(localUtil, v)
                            }
                        }
                    }

                    let memKeys = [
                        "vramUsedBytes",
                        "inUseVidMemoryBytes",
                        "In use system memory",
                        "Alloc system memory",
                        "gartUsedBytes"
                    ]
                    var localMemMB: Double = 0
                    for key in memKeys {
                        if let num = stats[key] as? NSNumber {
                            let bytes = num.doubleValue
                            if bytes > 0 && bytes < maxReasonableMemBytes {
                                localMemMB = max(localMemMB, bytes / (1024.0 * 1024.0))
                                break
                            }
                        }
                    }

                    if localUtil >= bestSysUtil {
                        bestSysUtil = localUtil
                        bestName = name
                    }
                    bestMemMB = max(bestMemMB, localMemMB)
                }
            }

            // 2. Per-App GPU time from IOAccelerator children (faster on Apple Silicon, throttled on Intel)
            let gpuScanInterval: TimeInterval = isAppleSilicon ? 0.65 : 1.2
            let shouldScanChildren: Bool = {
                guard let prev = prevAppGPUTime, prev.rootPID == app.pid else { return true }
                return (now - prev.timestamp) >= gpuScanInterval
            }()

            if shouldScanChildren {
                var childIter: io_iterator_t = 0
                if IORegistryEntryGetChildIterator(service, kIOServicePlane, &childIter) == KERN_SUCCESS {
                    defer { IOObjectRelease(childIter) }
                    var child = IOIteratorNext(childIter)
                    while child != 0 {
                        defer {
                            IOObjectRelease(child)
                            child = IOIteratorNext(childIter)
                        }

                        // Skip Surfaces & SharedUserClients (80% of nodes) — they never hold accumulatedGPUTime
                        if let className = IOObjectCopyClass(child)?.takeRetainedValue() as String? {
                            if className.contains("Surface") || className.contains("Shared") {
                                continue
                            }
                        }

                        guard let creatorObj = IORegistryEntryCreateCFProperty(child, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
                              let pid = Self.parseCreatorPID(creatorObj),
                              targetPIDs.contains(pid) else {
                            continue
                        }

                        if let gpuTimeNum = IORegistryEntryCreateCFProperty(child, "accumulatedGPUTime" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber {
                            appTotalGPUNs &+= gpuTimeNum.uint64Value
                        }

                        if let appUsage = IORegistryEntryCreateCFProperty(child, "AppUsage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [[String: Any]] {
                            for entry in appUsage {
                                if let num = entry["accumulatedGPUTime"] as? NSNumber {
                                    appTotalGPUNs &+= num.uint64Value
                                }
                            }
                        }
                    }
                }
            }
        }

        // Convert accumulated GPU nanoseconds delta to 0-100% utilization
        let gpuScanInterval: TimeInterval = isAppleSilicon ? 0.65 : 1.2
        var appGPUUtil: Double = prevAppGPUTime?.rootPID == app.pid ? (prevAppGPUTime?.lastPct ?? 0) : 0
        let didScan = prevAppGPUTime == nil || prevAppGPUTime?.rootPID != app.pid || (now - (prevAppGPUTime?.timestamp ?? 0)) >= gpuScanInterval
        if didScan {
            if let prev = prevAppGPUTime, prev.rootPID == app.pid {
                let dt = now - prev.timestamp
                if dt > 0.1 && appTotalGPUNs >= prev.totalNs {
                    let deltaNs = Double(appTotalGPUNs - prev.totalNs)
                    let pct = (deltaNs / (dt * 1_000_000_000.0)) * 100.0
                    if pct.isFinite && pct >= 0 {
                        appGPUUtil = min(pct, 100.0)
                    }
                } else {
                    appGPUUtil = 0
                }
            }
            prevAppGPUTime = (app.pid, appTotalGPUNs, now, appGPUUtil)
        }

        return GPUSnapshot(
            appUtilizationPercent: appGPUUtil,
            systemUtilizationPercent: bestSysUtil,
            memoryUsedMB: bestMemMB,
            deviceName: bestName
        )
    }

    private static func parseCreatorPID(_ creator: String) -> pid_t? {
        // Format: "pid 156, WindowServer"
        guard creator.hasPrefix("pid ") else { return nil }
        let rest = creator.dropFirst(4)
        let digits = rest.prefix(while: { $0.isNumber })
        guard let val = Int32(digits) else { return nil }
        return pid_t(val)
    }

    // MARK: - CPU & GPU Temperature via AppleSMC

    private struct SMCKeyData {
        var key: UInt32 = 0
        var versMajor: UInt8 = 0
        var versMinor: UInt8 = 0
        var versBuild: UInt8 = 0
        var versReserved: UInt8 = 0
        var versRelease: UInt16 = 0
        var pad1: UInt16 = 0
        var pLimitVersion: UInt16 = 0
        var pLimitLength: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
        var pad2: (UInt8, UInt8, UInt8) = (0, 0, 0)
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var pad3: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
        ) = (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
    }

    private static func openSMC() -> io_connect_t {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return 0 }
        defer { IOObjectRelease(service) }
        var conn: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        return kr == KERN_SUCCESS ? conn : 0
    }

    private static func fourCC(_ s: String) -> UInt32 {
        var r: UInt32 = 0
        for b in s.utf8 { r = (r << 8) | UInt32(b) }
        return r
    }

    private func readSMCTemperature(_ key: String) -> Double? {
        guard smcConnection != 0 else { return nil }
        var inp = SMCKeyData()
        var out = SMCKeyData()
        inp.key = Self.fourCC(key)
        inp.data8 = 9 // kSMCGetKeyInfo
        var outSize = MemoryLayout<SMCKeyData>.stride
        guard IOConnectCallStructMethod(smcConnection, 2, &inp, MemoryLayout<SMCKeyData>.stride, &out, &outSize) == KERN_SUCCESS,
              out.dataSize > 0 else {
            return nil
        }

        let dataType = out.dataType
        inp.dataSize = out.dataSize
        inp.data8 = 5 // kSMCReadKey
        out = SMCKeyData()
        outSize = MemoryLayout<SMCKeyData>.stride
        guard IOConnectCallStructMethod(smcConnection, 2, &inp, MemoryLayout<SMCKeyData>.stride, &out, &outSize) == KERN_SUCCESS,
              out.result == 0 else {
            return nil
        }

        if dataType == Self.fourCC("sp78") {
            let b0 = Int(Int8(bitPattern: out.bytes.0))
            let b1 = Int(out.bytes.1)
            let val = Double(b0) + Double(b1) / 256.0
            return (val > 5 && val < 125) ? val : nil
        } else if dataType == Self.fourCC("flt ") {
            let bits = UInt32(out.bytes.0)
                | (UInt32(out.bytes.1) << 8)
                | (UInt32(out.bytes.2) << 16)
                | (UInt32(out.bytes.3) << 24)
            let val = Double(Float(bitPattern: bits))
            return (val > 5 && val < 125) ? val : nil
        }
        return nil
    }

    func measureTemperatures() -> ThermalSnapshot {
        var cpuTemp: Double?
        if let key = cachedCPUKey, let t = readSMCTemperature(key) {
            cpuTemp = t
        } else {
            // Covers Apple Silicon (M1–M6 P/E-core & die sensors) + Intel SMC keys
            let cpuKeys = isAppleSilicon
                ? ["Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b", "Tp0f", "Tp0j",
                   "Te05", "Te0L", "Te0P", "Te0S", "Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E",
                   "TC0E", "TC0F", "TC0D", "TC0P"]
                : ["TC0E", "TC0F", "TC0D", "TC0P", "TC1C", "Tp09", "Tp0T"]
            for key in cpuKeys {
                if let t = readSMCTemperature(key) {
                    cachedCPUKey = key
                    cpuTemp = t
                    break
                }
            }
        }

        var gpuTemp: Double?
        if let key = cachedGPUKey, let t = readSMCTemperature(key) {
            gpuTemp = t
        } else {
            let gpuKeys = isAppleSilicon
                ? ["Tg05", "Tg0D", "Tg0L", "Tg0T", "Tg0f", "Tg0j", "Tg1b", "Tg1f", "Tg1j",
                   "Tf14", "Tf18", "Tf19", "Tf1A", "Tf24", "Tf28", "Tf29", "Tf2A",
                   "TG0D", "TG0P", "TCGC"]
                : ["TG0D", "TG0P", "TCGC", "TGDD", "Tg05", "Tg0D"]
            for key in gpuKeys {
                if let t = readSMCTemperature(key) {
                    cachedGPUKey = key
                    gpuTemp = t
                    break
                }
            }
        }

        return ThermalSnapshot(cpuTempC: cpuTemp, gpuTempC: gpuTemp)
    }

    // MARK: - Low-level libproc helpers

    private func listAllPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let actualBytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard actualBytes > 0 else { return [] }
        let actualCount = Int(actualBytes) / MemoryLayout<pid_t>.stride
        return Array(pids.prefix(actualCount))
    }

    private func parentPID(of pid: pid_t) -> pid_t? {
        var bsdInfo = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, size) == size else {
            return nil
        }
        return pid_t(bsdInfo.pbi_ppid)
    }

    private func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard len > 0 else { return nil }
        return String(cString: buffer)
    }

    private func physicalFootprintBytes(of pid: pid_t) -> UInt64? {
        var rusage = rusage_info_v4()
        let ret = withUnsafeMutablePointer(to: &rusage) { ptr -> Int32 in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
            }
        }
        guard ret == 0 else { return nil }
        return rusage.ri_phys_footprint
    }
}
