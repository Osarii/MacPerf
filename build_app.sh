#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="MacPerf"
APP_BUNDLE="$PROJECT_DIR/$APP_NAME.app"

echo "🔨 Compilando $APP_NAME para Apple Silicon (arm64, release)..."
cd "$PROJECT_DIR"
swift build -c release --triple arm64-apple-macosx14.0
ARM64_BIN="$(swift build -c release --triple arm64-apple-macosx14.0 --show-bin-path)/$APP_NAME"

echo "🔨 Compilando $APP_NAME para Intel (x86_64, release)..."
swift build -c release --triple x86_64-apple-macosx14.0
X64_BIN="$(swift build -c release --triple x86_64-apple-macosx14.0 --show-bin-path)/$APP_NAME"

if [ ! -f "$ARM64_BIN" ] || [ ! -f "$X64_BIN" ]; then
    echo "❌ No se encontraron los binarios compilados ($ARM64_BIN / $X64_BIN)"
    exit 1
fi

BIN_PATH="$PROJECT_DIR/.build/${APP_NAME}_universal"
lipo -create "$ARM64_BIN" "$X64_BIN" -output "$BIN_PATH"
echo "🧬 Arquitecturas compiladas:"
lipo -info "$BIN_PATH"

echo "📦 Empaquetando $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

# Generate Info.plist
cat > "$APP_BUNDLE/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>es</string>
    <key>CFBundleExecutable</key>
    <string>MacPerf</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.macperf.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MacPerf</string>
    <key>CFBundleDisplayName</key>
    <string>MacPerf</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>MacPerf utiliza Grabación de Pantalla únicamente para medir los FPS y el frame time (ms) reales de las ventanas de tus aplicaciones.</string>
</dict>
</plist>
EOF

# Generate clean AppIcon.icns using Swift + AppKit
ICONSET_DIR="$PROJECT_DIR/.build/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" << 'SWIFT'
import AppKit

let outDir = CommandLine.arguments[1]
let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in sizes {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let s = CGFloat(px)
    let rect = NSRect(x: s * 0.06, y: s * 0.06, width: s * 0.88, height: s * 0.88)
    let path = NSBezierPath(roundedRect: rect, xRadius: s * 0.22, yRadius: s * 0.22)

    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.09, green: 0.11, blue: 0.16, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.09, alpha: 1.0)
    )!
    gradient.draw(in: path, angle: -90)

    NSColor(calibratedWhite: 1.0, alpha: 0.14).setStroke()
    path.lineWidth = max(1.0, s * 0.015)
    path.stroke()

    // Draw gauge arc
    let center = NSPoint(x: s * 0.5, y: s * 0.44)
    let radius = s * 0.28
    let bgArc = NSBezierPath()
    bgArc.appendArc(withCenter: center, radius: radius, startAngle: 205, endAngle: -25, clockwise: true)
    NSColor(calibratedWhite: 1.0, alpha: 0.16).setStroke()
    bgArc.lineWidth = max(1.5, s * 0.065)
    bgArc.lineCapStyle = .round
    bgArc.stroke()

    let fgArc = NSBezierPath()
    fgArc.appendArc(withCenter: center, radius: radius, startAngle: 205, endAngle: 25, clockwise: true)
    NSColor(calibratedRed: 0.20, green: 0.85, blue: 0.48, alpha: 1.0).setStroke()
    fgArc.lineWidth = max(1.5, s * 0.065)
    fgArc.lineCapStyle = .round
    fgArc.stroke()

    // Needle
    let needle = NSBezierPath()
    needle.move(to: center)
    let angle = 25.0 * Double.pi / 180.0
    needle.line(to: NSPoint(x: center.x + cos(angle) * radius * 0.85, y: center.y + sin(angle) * radius * 0.85))
    NSColor(calibratedRed: 0.22, green: 0.78, blue: 0.98, alpha: 1.0).setStroke()
    needle.lineWidth = max(1.2, s * 0.04)
    needle.lineCapStyle = .round
    needle.stroke()

    let dotR = s * 0.055
    let dot = NSBezierPath(ovalIn: NSRect(x: center.x - dotR, y: center.y - dotR, width: dotR * 2, height: dotR * 2))
    NSColor.white.setFill()
    dot.fill()

    NSGraphicsContext.restoreGraphicsState()

    if let data = rep.representation(using: .png, properties: [:]) {
        try? data.write(to: URL(fileURLWithPath: "\(outDir)/\(filename)"))
    }
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "🔏 Firmando ad-hoc $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "✅ Listo: $APP_BUNDLE"
