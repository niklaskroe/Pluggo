import AVFoundation
import SwiftUI

struct MainEditorView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ZStack {
            if state.plugins.isEmpty {
                noSelectionView
            } else {
                // Keep ALL plugin editors alive in the view hierarchy simultaneously.
                // Only the selected one is visible; the rest are hidden but not destroyed.
                // This prevents SwiftUI from tearing down the NSView / XPC remote view
                // bridge for out-of-process AUv3 plugins when the selection changes.
                ForEach(state.plugins) { plugin in
                    if let avUnit = state.engine.pluginNode(for: plugin.id) {
                        PluginEditorView(plugin: plugin, avUnit: avUnit)
                            .opacity(state.selectedPluginID == plugin.id ? 1 : 0)
                            .allowsHitTesting(state.selectedPluginID == plugin.id)
                    }
                }

                if state.selectedPluginID == nil {
                    noSelectionView
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.windowBackgroundColor))
    }

    private var noSelectionView: some View {
        VStack(spacing: 16) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text("Select a plugin to edit")
                .font(.title3)
                .foregroundStyle(.tertiary)
            Text("Or add a plugin to the chain using the + button")
                .font(.callout)
                .foregroundStyle(.quaternary)
        }
    }
}

// MARK: - Plugin editor with header + AU view

struct PluginEditorView: View {
    let plugin: PluginSlot
    let avUnit: AVAudioUnit
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            // Header bar
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(plugin.name)
                        .font(.headline)
                    Text(plugin.manufacturer)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(
                    plugin.isEnabled ? "Active" : "Bypassed",
                    isOn: Binding(
                        get: { plugin.isEnabled },
                        set: { state.setPluginEnabled(id: plugin.id, enabled: $0) }
                    )
                )
                .toggleStyle(.button)
                .controlSize(.small)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }

            // AU native editor
            ScrollView([.horizontal, .vertical]) {
                AUEditorView(avUnit: avUnit)
                    .padding(8)
            }
        }
    }
}
