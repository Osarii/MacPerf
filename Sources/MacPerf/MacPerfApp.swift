import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            for window in NSApp.windows where !(window is NSPanel) {
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                window.isOpaque = true
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct MacPerfApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var engine = TelemetryEngine()
    @StateObject private var hudController = HUDPanelController()
    @StateObject private var themeStore = ThemeStore()

    var body: some Scene {
        WindowGroup("MacPerf") {
            ContentView(engine: engine, hudController: hudController)
                .environmentObject(themeStore)
                .preferredColorScheme(themeStore.isDarkMode ? .dark : .light)
                .onAppear {
                    LocalControlServer.shared.start(engine: engine, hudController: hudController)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 740)
        .commands {
            CommandGroup(after: .windowSize) {
                Button("Mostrar / Ocultar HUD Flotante") {
                    hudController.toggle(engine: engine, themeStore: themeStore)
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            }
        }
    }
}
