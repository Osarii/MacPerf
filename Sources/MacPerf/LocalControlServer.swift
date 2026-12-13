import Foundation
import Network
import AppKit

/// Lightweight loopback-only HTTP control server (127.0.0.1:47621) used by the MacPerf MCP server
/// so AI agents can list apps, select a target app, press Record (launching HUD + target app),
/// stop recording, and retrieve the full explained JSON report.
@MainActor
final class LocalControlServer {
    static let shared = LocalControlServer()
    static let port: UInt16 = 47621
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.macperf.control.http", qos: .userInitiated)
    private weak var engine: TelemetryEngine?
    private weak var hudController: HUDPanelController?

    func start(engine: TelemetryEngine, hudController: HUDPanelController) {
        self.engine = engine
        self.hudController = hudController
        guard listener == nil else { return }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        if let nwListener = try? NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!) {
            nwListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }
            nwListener.start(queue: queue)
            self.listener = nwListener
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private nonisolated func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self, let data, let requestText = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }

            let (method, path, bodyData) = Self.parseHTTPRequest(requestText)
            Task { @MainActor in
                let (statusCode, responseData) = self.route(method: method, path: path, body: bodyData)
                let header = "HTTP/1.1 \(statusCode)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(responseData.count)\r\nConnection: close\r\n\r\n"
                var full = Data(header.utf8)
                full.append(responseData)
                connection.send(content: full, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
    }

    private nonisolated static func parseHTTPRequest(_ raw: String) -> (String, String, Data) {
        let parts = raw.components(separatedBy: "\r\n\r\n")
        let headerBlock = parts.first ?? ""
        let bodyString = parts.count > 1 ? parts.dropFirst().joined(separator: "\r\n\r\n") : ""
        let firstLine = headerBlock.components(separatedBy: "\r\n").first ?? ""
        let tokens = firstLine.split(separator: " ")
        let method = tokens.count > 0 ? String(tokens[0]) : "GET"
        let fullPath = tokens.count > 1 ? String(tokens[1]) : "/"
        let path = fullPath.components(separatedBy: "?").first ?? fullPath
        return (method, path, Data(bodyString.utf8))
    }

    private func route(method: String, path: String, body: Data) -> (String, Data) {
        guard let engine, let hudController else {
            return ("503 Service Unavailable", jsonBytes(["error": "MacPerf engine not ready"]))
        }

        let jsonBody = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]

        switch (method, path) {
        case ("GET", "/status"):
            return ("200 OK", jsonBytes(buildStatusPayload(engine: engine, hud: hudController)))

        case ("GET", "/apps"):
            engine.refreshRunningApps()
            let apps = engine.runningApps.map { app -> [String: Any] in
                [
                    "name": app.name,
                    "pid": app.pid,
                    "bundle_id": app.bundleIdentifier ?? "",
                    "cpu_pct": round(app.cpuPercent * 10) / 10,
                    "ram_mb": round(app.ramMB * 10) / 10
                ]
            }
            return ("200 OK", jsonBytes(["apps": apps, "count": apps.count]))

        case ("POST", "/select"):
            guard let target = resolveApp(from: jsonBody, engine: engine) else {
                return ("404 Not Found", jsonBytes(["error": "App no encontrada. Usa GET /apps para ver las apps activas."]))
            }
            engine.selectApp(target)
            return ("200 OK", jsonBytes([
                "ok": true,
                "selected_app": target.name,
                "pid": target.pid
            ]))

        case ("POST", "/record/start"):
            if jsonBody["app_name"] != nil || jsonBody["pid"] != nil {
                guard let target = resolveApp(from: jsonBody, engine: engine) else {
                    return ("404 Not Found", jsonBytes(["error": "App especificada no encontrada en ejecución."]))
                }
                engine.selectApp(target)
            }
            guard let activeApp = engine.selectedApp else {
                return ("400 Bad Request", jsonBytes(["error": "No hay ninguna app seleccionada para grabar."]))
            }
            let showHUD = (jsonBody["show_hud"] as? Bool) ?? true
            let activateApp = (jsonBody["activate_app"] as? Bool) ?? true
            if showHUD {
                hudController.show(engine: engine)
            }
            engine.startRecording(activateTargetApp: activateApp)
            return ("200 OK", jsonBytes([
                "ok": true,
                "recording": true,
                "app": activeApp.name,
                "pid": activeApp.pid,
                "hud_visible": hudController.isVisible,
                "auto_save_csv": engine.recordingAutoSaveURL?.path ?? ""
            ]))

        case ("POST", "/record/stop"):
            guard engine.isRecording else {
                return ("400 Bad Request", jsonBytes(["error": "No hay una grabación activa."]))
            }
            let showUI = (jsonBody["show_export_dialog"] as? Bool) ?? false
            engine.stopRecording(showExportPrompt: showUI)
            guard let summary = engine.completedSessions.first else {
                return ("500 Internal Server Error", jsonBytes(["error": "No se pudo finalizar la grabación."]))
            }
            do {
                let explainedJSON = try RecordingManager.buildJSON(from: summary)
                // Always save an explained JSON copy next to the auto-saved CSV
                let jsonAutoURL = summary.autoSavedURL.deletingPathExtension().appendingPathExtension("json")
                try? explainedJSON.write(to: jsonAutoURL, options: .atomic)

                var exportedPath = jsonAutoURL.path
                if let customPath = jsonBody["output_path"] as? String, !customPath.isEmpty {
                    let expanded = (customPath as NSString).expandingTildeInPath
                    let destURL = URL(fileURLWithPath: expanded)
                    try? FileManager.default.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? explainedJSON.write(to: destURL, options: .atomic)
                    exportedPath = destURL.path
                }

                if var dict = try JSONSerialization.jsonObject(with: explainedJSON) as? [String: Any] {
                    dict["archivo_json_guardado"] = exportedPath
                    dict["archivo_csv_respaldo"] = summary.autoSavedURL.path
                    return ("200 OK", jsonBytes(dict))
                }
                return ("200 OK", explainedJSON)
            } catch {
                return ("500 Internal Server Error", jsonBytes(["error": error.localizedDescription]))
            }

        case ("POST", "/hud"):
            let visible = (jsonBody["visible"] as? Bool) ?? !hudController.isVisible
            if visible {
                hudController.show(engine: engine)
            } else {
                hudController.hide()
            }
            return ("200 OK", jsonBytes(["ok": true, "hud_visible": hudController.isVisible]))

        default:
            return ("404 Not Found", jsonBytes(["error": "Ruta no encontrada: \(method) \(path)"]))
        }
    }

    private func resolveApp(from body: [String: Any], engine: TelemetryEngine) -> MonitoredApp? {
        engine.refreshRunningApps()
        if let pidNum = body["pid"] as? NSNumber {
            let pid = pid_t(pidNum.int32Value)
            if let exact = engine.runningApps.first(where: { $0.pid == pid }) {
                return exact
            }
        }
        if let name = (body["app_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            if let exact = engine.runningApps.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                return exact
            }
            if let partial = engine.runningApps.first(where: {
                $0.name.localizedCaseInsensitiveContains(name) ||
                ($0.bundleIdentifier?.localizedCaseInsensitiveContains(name) ?? false)
            }) {
                return partial
            }
        }
        return nil
    }

    private func buildStatusPayload(engine: TelemetryEngine, hud: HUDPanelController) -> [String: Any] {
        let s = engine.latestSample
        let cpuTempVal: Any = s?.cpuTempC.map { round($0 * 10) / 10 } ?? NSNull()
        let gpuTempVal: Any = s?.gpuTempC.map { round($0 * 10) / 10 } ?? NSNull()
        let metrics: [String: Any] = [
            "fps": round((s?.fps ?? 0) * 10) / 10,
            "frame_time_ms": round((s?.frameTimeMs ?? 0) * 100) / 100,
            "frame_time_p99_ms": round((s?.frameTimeP99Ms ?? 0) * 100) / 100,
            "cpu_app_pct": round((s?.cpuPercent ?? 0) * 10) / 10,
            "cpu_system_pct": round((s?.systemCpuPercent ?? 0) * 10) / 10,
            "ram_mb": round((s?.ramMB ?? 0) * 10) / 10,
            "gpu_pct": round((s?.gpuPercent ?? 0) * 10) / 10,
            "gpu_mem_mb": round((s?.gpuMemoryMB ?? 0) * 10) / 10,
            "cpu_temp_c": cpuTempVal,
            "gpu_temp_c": gpuTempVal
        ]
        return [
            "app": engine.selectedApp?.name ?? "",
            "pid": engine.selectedApp?.pid ?? 0,
            "gpu_device": engine.gpuDeviceName,
            "is_recording": engine.isRecording,
            "recording_elapsed_s": round(engine.recordingElapsedSeconds * 10) / 10,
            "recorded_samples": engine.recordedCount,
            "hud_visible": hud.isVisible,
            "screen_permission": engine.hasScreenPermission,
            "metrics": metrics
        ]
    }

    private func jsonBytes(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
    }
}
