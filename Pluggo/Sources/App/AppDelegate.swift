import AppKit
import SwiftUI

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?

    // Hold a reference to AppState so the menu actions can reach the engine
    var appState: AppState?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenuBar()
        // Defer engine start slightly to ensure CoreAudio is fully ready
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.appState?.startEngine()
        }
    }

    // MARK: - Menubar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "guitars", accessibilityDescription: "Pluggo")
            button.action = #selector(statusItemClicked)
            button.target = self
            // Allow right-click too
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func statusItemClicked() {
        showActionMenu()
    }

    private func showActionMenu() {
        let menu = NSMenu()

        // Mute toggle
        let isMuted = appState?.isMuted ?? false
        let muteItem = NSMenuItem(
            title: isMuted ? "Unmute" : "Mute",
            action: #selector(toggleMute),
            keyEquivalent: ""
        )
        muteItem.target = self
        menu.addItem(muteItem)

        menu.addItem(.separator())

        // Restart engine
        let restartItem = NSMenuItem(
            title: "Restart Audio Engine",
            action: #selector(restartEngine),
            keyEquivalent: ""
        )
        restartItem.target = self
        menu.addItem(restartItem)

        // Open main window
        let openItem = NSMenuItem(
            title: "Open Pluggo",
            action: #selector(openMainWindow),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(.separator())

        // Quit
        let quitItem = NSMenuItem(
            title: "Quit Pluggo",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        menu.addItem(quitItem)

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        // Clear the menu after it dismisses so next click re-evaluates state
        DispatchQueue.main.async { [weak self] in
            self?.statusItem?.menu = nil
        }
    }

    // MARK: - Menu actions

    @objc private func toggleMute() {
        appState?.isMuted.toggle()
    }

    @objc private func restartEngine() {
        appState?.stopEngine()
        appState?.startEngine()
    }

    @objc private func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.isKind(of: NSWindow.self) })?.makeKeyAndOrderFront(nil)
    }
}
