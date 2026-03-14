import SwiftUI

struct MainEditorView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Group {
            if let selectedID = state.selectedPluginID,
               let plugin = state.plugins.first(where: { $0.id == selectedID }) {
                PluginEditorPlaceholder(plugin: plugin)
            } else {
                noSelectionView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.underPageBackgroundColor))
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

struct PluginEditorPlaceholder: View {
    let plugin: PluginSlot

    var body: some View {
        VStack(spacing: 0) {
            // Plugin header
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(plugin.name)
                        .font(.headline)
                    Text(plugin.manufacturer)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                // Bypass button
                Toggle(isOn: .constant(plugin.isEnabled)) {
                    Text("Active")
                        .font(.caption)
                }
                .toggleStyle(.button)
                .controlSize(.small)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }

            // Plugin editor area (will host NSView from AUv3 later)
            VStack(spacing: 12) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 36))
                    .foregroundStyle(.tertiary)
                Text("Plugin editor will appear here")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                Text("AU view hosting comes in a future step")
                    .font(.caption)
                    .foregroundStyle(.quaternary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
