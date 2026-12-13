#!/usr/bin/env python3
"""
MacPerf MCP Server (Model Context Protocol - stdio JSON-RPC 2.0)
Zero external dependencies (Python 3 stdlib only).

Allows AI agents to control MacPerf.app:
- List running macOS apps
- Select a target app to measure
- Start recording (opens the target app + MSI Afterburner-style floating HUD)
- Stop recording and return the full explained JSON report
- Read live FPS, ms, CPU, RAM, GPU, and CPU/GPU temperatures
"""

import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request

BASE_URL = "http://127.0.0.1:47621"
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
DEFAULT_APP_PATHS = [
    "/Applications/MacPerf.app",
    os.path.abspath(os.path.join(SCRIPT_DIR, "..", "MacPerf.app")),
]


_NO_PROXY_OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def http_request(method: str, path: str, payload: dict | None = None, timeout: float = 5.0) -> dict:
    url = f"{BASE_URL}{path}"
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with _NO_PROXY_OPENER.open(req, timeout=timeout) as resp:
        raw = resp.read().decode("utf-8")
        return json.loads(raw) if raw else {}


def ensure_macperf_running() -> None:
    try:
        http_request("GET", "/status", timeout=1.0)
        return
    except Exception:
        pass

    app_path = next((p for p in DEFAULT_APP_PATHS if os.path.exists(p)), None)
    if app_path:
        subprocess.Popen(["open", app_path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(25):
            time.sleep(0.25)
            try:
                http_request("GET", "/status", timeout=1.0)
                return
            except Exception:
                continue
    raise RuntimeError(
        "No se pudo conectar con MacPerf.app en 127.0.0.1:47621. "
        "Abre MacPerf.app e inténtalo de nuevo."
    )


TOOLS = [
    {
        "name": "list_apps",
        "description": "Lista todas las aplicaciones abiertas actualmente en macOS con su nombre, PID, bundle_id, CPU % y RAM MB.",
        "inputSchema": {
            "type": "object",
            "properties": {},
            "additionalProperties": False,
        },
    },
    {
        "name": "select_app",
        "description": "Selecciona una aplicación en MacPerf para empezar a monitorear sus FPS, ms, CPU, RAM, GPU y temperatura.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "app_name": {
                    "type": "string",
                    "description": "Nombre (exacto o parcial) o bundle_id de la aplicación a medir, ej. 'Quimera', 'Safari', 'Chrome'.",
                },
                "pid": {
                    "type": "integer",
                    "description": "PID exacto del proceso (opcional si se pasa app_name).",
                },
            },
            "additionalProperties": False,
        },
    },
    {
        "name": "start_recording",
        "description": "Va a la aplicación indicada (si se pasa app_name o pid), abre la app en primer plano, activa el HUD movible estilo MSI Afterburner y pulsa el botón de Grabar en MacPerf.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "app_name": {
                    "type": "string",
                    "description": "Nombre de la app a medir y abrir antes de grabar (opcional si ya está seleccionada).",
                },
                "pid": {
                    "type": "integer",
                    "description": "PID de la app a medir (opcional).",
                },
                "show_hud": {
                    "type": "boolean",
                    "description": "Mostrar el overlay flotante estilo MSI Afterburner (por defecto true).",
                    "default": True,
                },
                "activate_app": {
                    "type": "boolean",
                    "description": "Traer la app destino al primer plano automáticamente (por defecto true).",
                    "default": True,
                },
            },
            "additionalProperties": False,
        },
    },
    {
        "name": "stop_recording",
        "description": "Detiene la grabación activa, guarda los datos y devuelve el reporte JSON completo y explicado (diagnóstico, FPS, ms, CPU, RAM, GPU, temperatura y muestras).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "output_path": {
                    "type": "string",
                    "description": "Ruta opcional donde guardar una copia del JSON explicado (ej. '~/Desktop/reporte.json').",
                },
                "show_export_dialog": {
                    "type": "boolean",
                    "description": "Abrir también la ventana de exportación en MacPerf (por defecto false para flujos automatizados).",
                    "default": False,
                },
            },
            "additionalProperties": False,
        },
    },
    {
        "name": "get_live_metrics",
        "description": "Obtiene una lectura instantánea en tiempo real de FPS, frame time (ms), CPU %, RAM MB, GPU %, temperatura CPU/GPU (°C) y estado de grabación.",
        "inputSchema": {
            "type": "object",
            "properties": {},
            "additionalProperties": False,
        },
    },
    {
        "name": "toggle_hud",
        "description": "Muestra u oculta el overlay flotante movible estilo MSI Afterburner.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "visible": {
                    "type": "boolean",
                    "description": "true para mostrar el HUD, false para ocultarlo.",
                }
            },
            "required": ["visible"],
            "additionalProperties": False,
        },
    },
]


def call_tool(name: str, arguments: dict) -> dict:
    ensure_macperf_running()
    if name == "list_apps":
        return http_request("GET", "/apps")
    if name == "select_app":
        return http_request("POST", "/select", arguments)
    if name == "start_recording":
        return http_request("POST", "/record/start", arguments)
    if name == "stop_recording":
        return http_request("POST", "/record/stop", arguments, timeout=10.0)
    if name == "get_live_metrics":
        return http_request("GET", "/status")
    if name == "toggle_hud":
        return http_request("POST", "/hud", arguments)
    raise ValueError(f"Herramienta desconocida: {name}")


def send_response(msg: dict) -> None:
    sys.stdout.write(json.dumps(msg, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def handle_message(msg: dict) -> None:
    req_id = msg.get("id")
    method = msg.get("method")
    params = msg.get("params") or {}

    if method == "notifications/initialized" or req_id is None:
        return

    if method == "initialize":
        send_response({
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "protocolVersion": "2024-11-05",
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "macperf-mcp", "version": "1.0.0"},
            },
        })
        return

    if method == "ping":
        send_response({"jsonrpc": "2.0", "id": req_id, "result": {}})
        return

    if method == "tools/list":
        send_response({"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS}})
        return

    if method == "tools/call":
        tool_name = params.get("name", "")
        arguments = params.get("arguments") or {}
        try:
            result = call_tool(tool_name, arguments)
            send_response({
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "content": [
                        {
                            "type": "text",
                            "text": json.dumps(result, ensure_ascii=False, indent=2),
                        }
                    ]
                },
            })
        except urllib.error.HTTPError as e:
            err_body = e.read().decode("utf-8", errors="replace")
            send_response({
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "isError": True,
                    "content": [{"type": "text", "text": f"Error HTTP {e.code}: {err_body}"}],
                },
            })
        except Exception as e:
            send_response({
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "isError": True,
                    "content": [{"type": "text", "text": str(e)}],
                },
            })
        return

    send_response({
        "jsonrpc": "2.0",
        "id": req_id,
        "error": {"code": -32601, "message": f"Method not found: {method}"},
    })


def main() -> None:
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except json.JSONDecodeError:
            continue
        handle_message(msg)


if __name__ == "__main__":
    main()
