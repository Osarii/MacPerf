# MacPerf 2.0

Monitor de rendimiento nativo para macOS (Apple Silicon + Intel) con interfaz estilo Zephium a **60 FPS**, gráficas en tiempo real, HUD flotante estilo MSI Afterburner y servidor MCP local.

## Características
- **FPS y Frame Time (ms / P99)** reales por ventana vía ScreenCaptureKit (hasta 120 FPS).
- **CPU, RAM y GPU** por aplicación y del sistema, con conmutador `APP ↔ MAC`.
- **Temperaturas CPU/GPU** vía AppleSMC (claves Apple Silicon M1–M6 e Intel).
- **Animaciones fluidas a 60 FPS**: gráficas estilo osciloscopio con crosshair interactivo, transiciones numéricas con física *spring* y HUD flotante con vidrio esmerilado nativo.
- **Grabación y exportación** de sesiones de telemetría (JSON / CSV).
- **Servidor MCP local** (`mcp-server/macperf_mcp.py`) en `127.0.0.1:47621`.

## Compilar en tu Mac (Apple Silicon o Intel)

Requisitos: macOS 14+ y Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/Osarii/MacPerf.git
cd MacPerf
./build_app.sh
open MacPerf.app
```

> `./build_app.sh` compila un binario **Universal (`arm64` + `x86_64`)**, genera el ícono, empaqueta `MacPerf.app` y lo firma localmente (*ad-hoc*).
