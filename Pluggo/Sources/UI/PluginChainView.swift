import SwiftUI

struct PluginChainView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("CHAIN")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(1.5)
                Spacer()
                Button(action: { /* add plugin */ }) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            // Plugin slots
            if state.plugins.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach($state.plugins) { $plugin in
                            PluginRowView(plugin: $plugin)
                                .onTapGesture {
                                    state.selectedPluginID = plugin.id
                                }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Spacer()

            Divider()

            // Input/Output signal flow label
            HStack(spacing: 6) {
                SignalDot(color: .green)
                Text("IN")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Image(systemName: "arrow.right")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                Text("\(state.plugins.filter(\.isEnabled).count) plugins")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Image(systemName: "arrow.right")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                Text("OUT")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                SignalDot(color: .blue)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .frame(width: 220)
        .background(.background)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "plus.circle.dashed")
                .font(.system(size: 32))
                .foregroundStyle(.tertiary)
            Text("No plugins loaded")
                .font(.callout)
                .foregroundStyle(.tertiary)
            Text("Click + to add a plugin")
                .font(.caption)
                .foregroundStyle(.quaternary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

struct PluginRowView: View {
    @Binding var plugin: PluginSlot
    @EnvironmentObject var state: AppState

    var isSelected: Bool { state.selectedPluginID == plugin.id }

    var body: some View {
        HStack(spacing: 10) {
            // Enable toggle
            Circle()
                .fill(plugin.isEnabled ? Color.green : Color.secondary.opacity(0.3))
                .frame(width: 8, height: 8)
                .onTapGesture { plugin.isEnabled.toggle() }

            // Plugin info
            VStack(alignment: .leading, spacing: 2) {
                Text(plugin.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(plugin.isEnabled ? .primary : .secondary)
                Text(plugin.manufacturer)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            // Drag handle
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10))
                .foregroundStyle(.quaternary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        .contentShape(Rectangle())
    }
}

struct SignalDot: View {
    let color: Color
    var body: some View {
        Circle()
            .fill(color.opacity(0.8))
            .frame(width: 6, height: 6)
    }
}
