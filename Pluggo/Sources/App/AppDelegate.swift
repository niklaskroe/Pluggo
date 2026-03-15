import AppKit
import AVFoundation
import os.log
import SwiftUI

private let logger = Logger(subsystem: "dev.pluggo", category: "AppDelegate")

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?

    // Hold a reference to AppState so the menu actions can reach the engine
    var appState: AppState?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenuBar()
        requestMicPermissionThenStart()
    }

    // MARK: - Mic permission + engine start

    private func requestMicPermissionThenStart() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            logger.debug("mic permission already granted, starting engine")
            startEngineDeferred()
        case .notDetermined:
            logger.debug("mic permission not determined, requesting...")
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        logger.debug("mic permission granted, starting engine")
                        self?.startEngineDeferred()
                    } else {
                        logger.error("mic permission denied")
                    }
                }
            }
        case .denied, .restricted:
            logger.error("mic permission denied/restricted — engine will not start")
        @unknown default:
            break
        }
    }

    private func startEngineDeferred() {
        // Small delay to let CoreAudio fully initialise after permission grant
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            logger.debug("calling startEngine()")
            self?.appState?.startEngine()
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

        // Settings
        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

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

    @objc private func openSettings() {
        // Delegate to SwiftUI's Settings scene which owns the window lifecycle.
        // This is the same action that "Settings…" in the app menu triggers.
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
