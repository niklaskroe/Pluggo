import SwiftUI

@main
struct PluggoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup("Pluggo") {
            ContentView()
                .environmentObject(appState)
                .onAppear {
                    // Give the delegate a reference so menu actions can reach the engine
                    appDelegate.appState = appState
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 800, height: 600)

        // Registers "Settings…" in the Pluggo app menu and handles ⌘,
        Settings {
            SettingsView()
                .environmentObject(appState)
        }
    }
}
