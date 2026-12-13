import Foundation
import AppKit
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable {
    case json = "JSON (Explicado)"
    case csv = "CSV (Excel / Numbers)"
    case html = "Reporte HTML (Visual)"

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .csv: return "csv"
        case .json: return "json"
        case .html: return "html"
        }
    }

    var contentType: UTType {
        switch self {
        case .csv: return .commaSeparatedText
        case .json: return .json
        case .html: return .html
        }
    }
}

struct RecordingSessionSummary: Identifiable {
    let id = UUID()
    let appName: String
    let pid: pid_t
    let gpuName: String
    let startedAt: Date
    let endedAt: Date
    let autoSavedURL: URL
    let samples: [MetricSample]

    var durationSeconds: TimeInterval {
        max(0, endedAt.timeIntervalSince(startedAt))
    }

    var avgFPS: Double { average(\.fps) }
    var maxFPS: Double { samples.map(\.fps).max() ?? 0 }
    var avgFrameTimeMs: Double { average(\.frameTimeMs) }
    var p99FrameTimeMs: Double { samples.map(\.frameTimeP99Ms).max() ?? 0 }
    var avgCPU: Double { average(\.cpuPercent) }
    var maxCPU: Double { samples.map(\.cpuPercent).max() ?? 0 }
    var avgRAM: Double { average(\.ramMB) }
    var maxRAM: Double { samples.map(\.ramMB).max() ?? 0 }
    var avgGPU: Double { average(\.gpuPercent) }
    var maxGPU: Double { samples.map(\.gpuPercent).max() ?? 0 }
    var avgCPUTemp: Double? {
        let vals = samples.compactMap(\.cpuTempC)
        guard !vals.isEmpty else { return nil }
        return vals.reduce(0, +) / Double(vals.count)
    }
    var maxCPUTemp: Double? { samples.compactMap(\.cpuTempC).max() }
    var avgGPUTemp: Double? {
        let vals = samples.compactMap(\.gpuTempC)
        guard !vals.isEmpty else { return nil }
        return vals.reduce(0, +) / Double(vals.count)
    }
    var maxGPUTemp: Double? { samples.compactMap(\.gpuTempC).max() }

    private func average(_ keyPath: KeyPath<MetricSample, Double>) -> Double {
        guard !samples.isEmpty else { return 0 }
        return samples.reduce(0) { $0 + $1[keyPath: keyPath] } / Double(samples.count)
    }
}

final class RecordingManager {
    private var fileHandle: FileHandle?
    private(set) var currentFileURL: URL?
    private(set) var startedAt: Date?
    private(set) var appName: String = ""
    private(set) var appPID: pid_t = 0
    private(set) var samples: [MetricSample] = []
    private let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static var recordingsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("MacPerf/Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func start(appName: String, pid: pid_t) -> URL? {
        stopAndDiscardIfOpen()

        let now = Date()
        self.startedAt = now
        self.appName = appName
        self.appPID = pid
        self.samples = []

        let safeName = appName
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "_")

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let filename = "\(safeName.isEmpty ? "App" : safeName)_\(df.string(from: now)).csv"
        let url = Self.recordingsDirectory.appendingPathComponent(filename)

        let header = "timestamp,elapsed_s,fps,frame_time_ms,frame_time_p99_ms,cpu_app_pct,ram_app_mb,gpu_pct,cpu_temp_c,gpu_temp_c\n"
        do {
            try header.write(to: url, atomically: true, encoding: .utf8)
            let handle = try FileHandle(forWritingTo: url)
            try handle.seekToEnd()
            self.fileHandle = handle
            self.currentFileURL = url
            return url
        } catch {
            return nil
        }
    }

    func append(_ sample: MetricSample) {
        samples.append(sample)
        guard let handle = fileHandle, let start = startedAt else { return }
        let elapsed = max(0, sample.timestamp.timeIntervalSince(start))
        let cpuT = sample.cpuTempC.map { String(format: "%.1f", $0) } ?? ""
        let gpuT = sample.gpuTempC.map { String(format: "%.1f", $0) } ?? ""
        let row = String(
            format: "%@,%.2f,%.1f,%.2f,%.2f,%.2f,%.1f,%.1f,%@,%@\n",
            isoFormatter.string(from: sample.timestamp),
            elapsed,
            sample.fps,
            sample.frameTimeMs,
            sample.frameTimeP99Ms,
            sample.cpuPercent,
            sample.ramMB,
            sample.gpuPercent,
            cpuT,
            gpuT
        )
        if let data = row.data(using: .utf8) {
            try? handle.write(contentsOf: data)
            // Flush to disk every 10 samples (5s) instead of every tick to save SSD energy
            if samples.count % 10 == 0 {
                try? handle.synchronize()
            }
        }
    }

    func finish(gpuName: String) -> RecordingSessionSummary? {
        guard let url = currentFileURL, let start = startedAt else { return nil }
        try? fileHandle?.synchronize()
        try? fileHandle?.close()
        fileHandle = nil

        let summary = RecordingSessionSummary(
            appName: appName,
            pid: appPID,
            gpuName: gpuName,
            startedAt: start,
            endedAt: Date(),
            autoSavedURL: url,
            samples: samples
        )

        currentFileURL = nil
        startedAt = nil
        return summary
    }

    private func stopAndDiscardIfOpen() {
        try? fileHandle?.close()
        fileHandle = nil
    }

    // MARK: - Export Helpers

    @MainActor
    static func export(_ summary: RecordingSessionSummary, format: ExportFormat) -> URL? {
        let safeName = summary.appName
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "_")

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"

        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.contentType]
        panel.nameFieldStringValue = "\(safeName.isEmpty ? "MacPerf" : safeName)_\(df.string(from: summary.startedAt)).\(format.fileExtension)"
        panel.title = "Exportar grabación (\(format.rawValue))"

        guard panel.runModal() == .OK, let destURL = panel.url else { return nil }

        do {
            switch format {
            case .csv:
                let content = buildCSV(from: summary)
                try content.write(to: destURL, atomically: true, encoding: .utf8)
            case .json:
                let data = try buildJSON(from: summary)
                try data.write(to: destURL, options: .atomic)
            case .html:
                let html = buildHTMLReport(from: summary)
                try html.write(to: destURL, atomically: true, encoding: .utf8)
            }
            return destURL
        } catch {
            return nil
        }
    }

    static func buildCSV(from summary: RecordingSessionSummary) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines = ["timestamp,elapsed_s,fps,frame_time_ms,frame_time_p99_ms,cpu_app_pct,ram_app_mb,gpu_pct,cpu_temp_c,gpu_temp_c"]
        for s in summary.samples {
            let elapsed = max(0, s.timestamp.timeIntervalSince(summary.startedAt))
            let cpuT = s.cpuTempC.map { String(format: "%.1f", $0) } ?? ""
            let gpuT = s.gpuTempC.map { String(format: "%.1f", $0) } ?? ""
            lines.append(String(
                format: "%@,%.2f,%.1f,%.2f,%.2f,%.2f,%.1f,%.1f,%@,%@",
                iso.string(from: s.timestamp),
                elapsed,
                s.fps,
                s.frameTimeMs,
                s.frameTimeP99Ms,
                s.cpuPercent,
                s.ramMB,
                s.gpuPercent,
                cpuT,
                gpuT
            ))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func num(_ value: Double, decimals: Int = 1) -> NSDecimalNumber {
        let formatted = String(format: "%.\(decimals)f", value)
        return NSDecimalNumber(string: formatted)
    }

    static func buildJSON(from summary: RecordingSessionSummary) throws -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let minFPS = summary.samples.map(\.fps).filter { $0 > 0 }.min() ?? 0
        let avgFPS = summary.avgFPS
        let maxFPS = summary.maxFPS
        let avgMs = summary.avgFrameTimeMs
        let p99Ms = summary.p99FrameTimeMs
        let avgCPU = summary.avgCPU
        let maxCPU = summary.maxCPU
        let avgRAM = summary.avgRAM
        let maxRAM = summary.maxRAM
        let avgGPU = summary.avgGPU
        let maxGPU = summary.maxGPU

        let fpsVerdict: String = {
            if avgFPS >= 55 { return "Fluido (≥ 55 FPS)" }
            if avgFPS >= 30 { return "Aceptable (30–54 FPS)" }
            if avgFPS > 0 { return "Bajo (< 30 FPS)" }
            return "Sin fotogramas nuevos capturados (ventana estática o sin permiso de grabación de pantalla)"
        }()

        let thermalState: String = {
            let maxT = max(summary.maxCPUTemp ?? 0, summary.maxGPUTemp ?? 0)
            if maxT == 0 { return "Sin datos de sensor" }
            if maxT >= 90 { return "Alta (posible thermal throttling ≥ 90 °C)" }
            if maxT >= 78 { return "Moderada-Alta (78–89 °C)" }
            return "Normal (< 78 °C)"
        }()

        let tempSummaryText: String = {
            if let c = summary.avgCPUTemp {
                return String(format: "Temp CPU %.1f °C prom (máx %.1f °C).", c, summary.maxCPUTemp ?? c)
            }
            return "Sin lectura de temperatura."
        }()

        let diagnosticoGeneral = String(
            format: "%@ (solo esta app): %@ (%.1f FPS prom, %.1f ms). CPU app %.1f%% prom (pico %.1f%%), RAM app %.0f MB prom (pico %.0f MB), GPU %.0f%% (pico %.0f%%). %@",
            summary.appName,
            fpsVerdict,
            avgFPS,
            avgMs,
            avgCPU,
            maxCPU,
            avgRAM,
            maxRAM,
            avgGPU,
            maxGPU,
            tempSummaryText
        )

        let sesion: [String: Any] = [
            "aplicacion": summary.appName,
            "pid": summary.pid,
            "alcance": "Solo procesos y ventana de \(summary.appName) (sin métricas globales de CPU/RAM del resto del Mac)",
            "gpu_detectada": summary.gpuName,
            "inicio_iso": iso.string(from: summary.startedAt),
            "fin_iso": iso.string(from: summary.endedAt),
            "duracion_segundos": num(summary.durationSeconds, decimals: 2),
            "total_muestras": summary.samples.count,
            "frecuencia_muestreo_hz": 2
        ]

        let fpsInfo: [String: Any] = [
            "promedio": num(avgFPS, decimals: 1),
            "maximo": num(maxFPS, decimals: 1),
            "minimo_activo": num(minFPS, decimals: 1),
            "evaluacion": fpsVerdict,
            "descripcion": "Fotogramas por segundo reales renderizados exclusivamente en la ventana de \(summary.appName)."
        ]

        let frameTimeInfo: [String: Any] = [
            "promedio_ms": num(avgMs, decimals: 2),
            "p99_peor_1_porciento_ms": num(p99Ms, decimals: 2),
            "referencia_60fps_ms": num(16.67, decimals: 2),
            "descripcion": "Tiempo entre fotogramas de \(summary.appName) en ms. P99 muestra los picos de stutter/tirones."
        ]

        let cpuInfo: [String: Any] = [
            "promedio_porcentaje": num(avgCPU, decimals: 1),
            "pico_porcentaje": num(maxCPU, decimals: 1),
            "descripcion": "Consumo de CPU exclusivo de \(summary.appName) y sus procesos hijos/helpers (normalizado 0–100% del total de núcleos)."
        ]

        let ramInfo: [String: Any] = [
            "promedio_mb": num(avgRAM, decimals: 1),
            "pico_mb": num(maxRAM, decimals: 1),
            "promedio_gb": num(avgRAM / 1024.0, decimals: 2),
            "pico_gb": num(maxRAM / 1024.0, decimals: 2),
            "descripcion": "Memoria RAM física real (physical footprint) usada exclusivamente por \(summary.appName) y sus procesos hijos."
        ]

        let gpuInfo: [String: Any] = [
            "promedio_porcentaje": num(avgGPU, decimals: 1),
            "pico_porcentaje": num(maxGPU, decimals: 1),
            "descripcion": "Uso de GPU exclusivo de \(summary.appName) y sus procesos hijos medido por accumulatedGPUTime en IOKit."
        ]

        let cpuAvgT: Any = summary.avgCPUTemp.map { num($0, decimals: 1) } ?? NSNull()
        let cpuMaxT: Any = summary.maxCPUTemp.map { num($0, decimals: 1) } ?? NSNull()
        let gpuAvgT: Any = summary.avgGPUTemp.map { num($0, decimals: 1) } ?? NSNull()
        let gpuMaxT: Any = summary.maxGPUTemp.map { num($0, decimals: 1) } ?? NSNull()

        let tempInfo: [String: Any] = [
            "cpu_promedio_c": cpuAvgT,
            "cpu_maxima_c": cpuMaxT,
            "gpu_promedio_c": gpuAvgT,
            "gpu_maxima_c": gpuMaxT,
            "estado_termico": thermalState,
            "descripcion": "Temperaturas de los sensores SMC del chip (CPU/GPU en °C) durante la prueba."
        ]

        let resumenExplicado: [String: Any] = [
            "diagnostico_general": diagnosticoGeneral,
            "fps": fpsInfo,
            "frame_time_ms": frameTimeInfo,
            "cpu_app": cpuInfo,
            "ram_app": ramInfo,
            "gpu": gpuInfo,
            "temperatura": tempInfo
        ]

        let muestras: [[String: Any]] = summary.samples.map { s in
            let elapsed = max(0, s.timestamp.timeIntervalSince(summary.startedAt))
            let cT: Any = s.cpuTempC.map { num($0, decimals: 1) } ?? NSNull()
            let gT: Any = s.gpuTempC.map { num($0, decimals: 1) } ?? NSNull()
            return [
                "segundo": num(elapsed, decimals: 2),
                "timestamp": iso.string(from: s.timestamp),
                "fps": num(s.fps, decimals: 1),
                "frame_time_ms": num(s.frameTimeMs, decimals: 2),
                "frame_time_p99_ms": num(s.frameTimeP99Ms, decimals: 2),
                "cpu_app_porcentaje": num(s.cpuPercent, decimals: 1),
                "ram_app_mb": num(s.ramMB, decimals: 1),
                "gpu_app_porcentaje": num(s.gpuPercent, decimals: 1),
                "temperatura_cpu_c": cT,
                "temperatura_gpu_c": gT
            ]
        }

        let payload: [String: Any] = [
            "sesion": sesion,
            "resumen_explicado": resumenExplicado,
            "muestras": muestras
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
    }

    static func buildHTMLReport(from summary: RecordingSessionSummary) -> String {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .medium

        let rowsHTML = summary.samples.map { s -> String in
            let elapsed = max(0, s.timestamp.timeIntervalSince(summary.startedAt))
            let cpuT = s.cpuTempC.map { String(format: "%.0f°C", $0) } ?? "—"
            let gpuT = s.gpuTempC.map { String(format: "%.0f°C", $0) } ?? "—"
            return String(
                format: "<tr><td>%.1fs</td><td>%.0f</td><td>%.1f ms</td><td>%.1f ms</td><td>%.1f%%</td><td>%.0f MB</td><td>%.0f%%</td><td>%@ / %@</td></tr>",
                elapsed, s.fps, s.frameTimeMs, s.frameTimeP99Ms, s.cpuPercent, s.ramMB, s.gpuPercent, cpuT, gpuT
            )
        }.joined(separator: "\n")

        let cpuTempCardVal = summary.avgCPUTemp.map { String(format: "%.0f°C", $0) } ?? "—"
        let gpuTempCardSub = summary.avgGPUTemp.map { String(format: "GPU: %.0f°C", $0) } ?? "Sensor SMC"

        return """
        <!DOCTYPE html>
        <html lang="es">
        <head>
        <meta charset="utf-8" />
        <title>MacPerf Reporte — \(summary.appName)</title>
        <style>
          body { font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif; background: #0d1117; color: #e6edf3; margin: 32px; }
          h1 { margin: 0 0 6px; font-size: 24px; }
          .meta { color: #8b949e; font-size: 13px; margin-bottom: 24px; }
          .grid { display: grid; grid-template-columns: repeat(6, 1fr); gap: 12px; margin-bottom: 24px; }
          .card { background: #161b22; border: 1px solid #30363d; border-radius: 10px; padding: 14px; }
          .label { font-size: 11px; text-transform: uppercase; color: #8b949e; font-weight: 600; }
          .val { font-size: 22px; font-weight: 700; margin: 4px 0; font-variant-numeric: tabular-nums; }
          .sub { font-size: 11px; color: #8b949e; }
          table { width: 100%; border-collapse: collapse; background: #161b22; border: 1px solid #30363d; border-radius: 10px; overflow: hidden; font-size: 13px; font-variant-numeric: tabular-nums; }
          th, td { padding: 8px 12px; text-align: right; border-bottom: 1px solid #21262d; }
          th:first-child, td:first-child { text-align: left; }
          th { background: #1f242c; color: #8b949e; font-weight: 600; }
        </style>
        </head>
        <body>
          <h1>Reporte de Rendimiento: \(summary.appName)</h1>
          <div class="meta">Inicio: \(df.string(from: summary.startedAt)) · Duración: \(String(format: "%.1f s", summary.durationSeconds)) · Muestras: \(summary.samples.count) · GPU: \(summary.gpuName)</div>
          <div class="grid">
            <div class="card"><div class="label">FPS Promedio</div><div class="val" style="color:#3fb950">\(String(format: "%.1f", summary.avgFPS))</div><div class="sub">Máx: \(String(format: "%.0f", summary.maxFPS)) fps</div></div>
            <div class="card"><div class="label">Frame Time</div><div class="val" style="color:#39c5cf">\(String(format: "%.1f ms", summary.avgFrameTimeMs))</div><div class="sub">P99 máx: \(String(format: "%.1f ms", summary.p99FrameTimeMs))</div></div>
            <div class="card"><div class="label">CPU Promedio</div><div class="val" style="color:#58a6ff">\(String(format: "%.1f%%", summary.avgCPU))</div><div class="sub">Pico: \(String(format: "%.1f%%", summary.maxCPU))</div></div>
            <div class="card"><div class="label">RAM Promedio</div><div class="val" style="color:#bc8cff">\(String(format: "%.0f MB", summary.avgRAM))</div><div class="sub">Pico: \(String(format: "%.0f MB", summary.maxRAM))</div></div>
            <div class="card"><div class="label">GPU Promedio</div><div class="val" style="color:#f0883e">\(String(format: "%.0f%%", summary.avgGPU))</div><div class="sub">Pico: \(String(format: "%.0f%%", summary.maxGPU))</div></div>
            <div class="card"><div class="label">Temp CPU</div><div class="val" style="color:#f85149">\(cpuTempCardVal)</div><div class="sub">\(gpuTempCardSub)</div></div>
          </div>
          <table>
            <thead><tr><th>Tiempo</th><th>FPS</th><th>Frame Time</th><th>P99</th><th>CPU App</th><th>RAM</th><th>GPU</th><th>Temp CPU/GPU</th></tr></thead>
            <tbody>
            \(rowsHTML)
            </tbody>
          </table>
        </body>
        </html>
        """
    }
}
