import SwiftUI

struct PluginChainView: View {
    @EnvironmentObject var state: AppState
    @State private var showingPluginBrowser = false
    @State private var draggingID: UUID? = nil
    @State private var dropTargetIndex: Int? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("CHAIN")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(1.5)
                Spacer()
                Button(action: { showingPluginBrowser = true }) {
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
                    VStack(spacing: 0) {
                        // Drop indicator above first item
                        DropIndicator(visible: dropTargetIndex == 0)

                        ForEach(Array(state.plugins.enumerated()), id: \.element.id) { index, plugin in
                            let binding = Binding(
                                get: {
                                    state.plugins.first(where: { $0.id == plugin.id }) ?? plugin
                                },
                                set: { newValue in
                                    if let i = state.plugins.firstIndex(where: { $0.id == plugin.id }) {
                                        state.plugins[i] = newValue
                                    }
                                }
                            )
                            PluginRowView(plugin: binding)
                                .opacity(draggingID == plugin.id ? 0.4 : 1)
                                .onTapGesture { state.selectedPluginID = plugin.id }
                                .onDrag {
                                    draggingID = plugin.id
                                    return NSItemProvider(
                                        item: plugin.id.uuidString as NSString,
                                        typeIdentifier: "public.plain-text"
                                    )
                                }
                                .onDrop(
                                    of: [.plainText],
                                    delegate: PluginDropDelegate(
                                        targetIndex: index,
                                        plugins: state.plugins,
                                        draggingID: $draggingID,
                                        dropTargetIndex: $dropTargetIndex,
                                        onMove: { from, to in
                                            state.movePlugins(from: IndexSet(integer: from), to: to)
                                        }
                                    )
                                )

                            // Drop indicator after each item
                            DropIndicator(visible: dropTargetIndex == index + 1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .sheet(isPresented: $showingPluginBrowser) {
            PluginBrowserView()
                .environmentObject(state)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "plus.circle.dashed")
                .font(.system(size: 32))
                .foregroundStyle(.tertiary)
            Text("No plugins loaded")
                .font(.callout)
                .foregroundStyle(.tertiary)
            Text("Click + to add a plugin")
                .font(.caption)
                .foregroundStyle(.quaternary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Drop indicator line

private struct DropIndicator: View {
    let visible: Bool
    var body: some View {
        Rectangle()
            .fill(Color.accentColor)
            .frame(height: visible ? 2 : 0)
            .animation(.easeInOut(duration: 0.12), value: visible)
    }
}

// MARK: - Drop delegate

private struct PluginDropDelegate: DropDelegate {
    let targetIndex: Int
    let plugins: [PluginSlot]
    @Binding var draggingID: UUID?
    @Binding var dropTargetIndex: Int?
    let onMove: (Int, Int) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragID = draggingID,
              let fromIndex = plugins.firstIndex(where: { $0.id == dragID })
        else { return }
        let insertIndex = targetIndex >= fromIndex ? targetIndex + 1 : targetIndex
        dropTargetIndex = insertIndex
    }

    func dropExited(info: DropInfo) {
        dropTargetIndex = nil
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let dragID = draggingID,
              let from = plugins.firstIndex(where: { $0.id == dragID }),
              let to = dropTargetIndex
        else {
            draggingID = nil
            dropTargetIndex = nil
            return false
        }

        draggingID = nil
        dropTargetIndex = nil

        guard from != to && from != to - 1 else { return true }
        onMove(from, to)
        return true
    }
}

// MARK: - Plugin Browser Sheet

struct PluginBrowserView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var selectedType = "All"

    private var scanner: AUPluginScanner { state.pluginScanner }

    private var typeFilters: [String] {
        let types = Set(scanner.plugins.map(\.typeName)).sorted()
        return ["All"] + types
    }

    private var filtered: [AUPluginDescription] {
        scanner.plugins.filter { plugin in
            let matchesType = selectedType == "All" || plugin.typeName == selectedType
            let matchesSearch = searchText.isEmpty
                || plugin.name.localizedCaseInsensitiveContains(searchText)
                || plugin.manufacturer.localizedCaseInsensitiveContains(searchText)
            return matchesType && matchesSearch
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Title bar
            HStack {
                Text("Add Plugin")
                    .font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.escape)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }

            // Search + type filter
            VStack(spacing: 8) {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search plugins…", text: $searchText)
                        .textFieldStyle(.plain)
                }
                .padding(8)
                .background(Color(NSColor.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(typeFilters, id: \.self) { type in
                            Button(type) { selectedType = type }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: selectedType == type ? .semibold : .regular))
                                .foregroundStyle(selectedType == type ? Color.accentColor : .secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    selectedType == type
                                        ? Color.accentColor.opacity(0.12)
                                        : Color.clear
                                )
                                .clipShape(Capsule())
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            // Plugin list
            if scanner.isScanning {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Scanning plugins…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text(searchText.isEmpty ? "No plugins found" : "No results for \"\(searchText)\"")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filtered) { plugin in
                    PluginBrowserRow(plugin: plugin) {
                        state.addPlugin(plugin)
                        dismiss()
                    }
                }
                .listStyle(.plain)
            }
        }
        .frame(width: 480, height: 520)
    }
}

struct PluginBrowserRow: View {
    let plugin: AUPluginDescription
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(plugin.name)
                    .font(.system(size: 13, weight: .medium))
                Text(plugin.manufacturer)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(plugin.typeName)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color(NSColor.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            Button("Add") { onAdd() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Supporting views

struct PluginRowView: View {
    @Binding var plugin: PluginSlot
    @EnvironmentObject var state: AppState

    var isSelected: Bool { state.selectedPluginID == plugin.id }

    var body: some View {
        HStack(spacing: 8) {
            // Drag handle
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 16)
                .padding(.leading, 8)

            // Enable toggle
            Circle()
                .fill(plugin.isEnabled ? Color.green : Color.secondary.opacity(0.3))
                .frame(width: 8, height: 8)
                .onTapGesture { state.setPluginEnabled(id: plugin.id, enabled: !plugin.isEnabled) }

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

            // Remove button
            Button(action: { state.removePlugin(id: plugin.id) }) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .opacity(isSelected ? 1 : 0.4)
            .padding(.trailing, 12)
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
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
