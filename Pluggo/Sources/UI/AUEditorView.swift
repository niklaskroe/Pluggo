import AppKit
import AVFoundation
import CoreAudioKit
import SwiftUI

/// Wraps an AUv3 / AUv2 plugin's native NSViewController in SwiftUI.
///
/// Flow:
///   1. On appear (or when `avUnit` changes), call `auAudioUnit.requestViewController`.
///   2. If a view controller is returned, display it via NSViewControllerRepresentable.
///   3. Observe `preferredContentSize` to let the view drive its own size.
///   4. If no view controller is returned, show a generic parameter fallback.
struct AUEditorView: View {
    let avUnit: AVAudioUnit

    @State private var viewController: NSViewController? = nil
    @State private var isLoading = true

    var body: some View {
        Group {
            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let vc = viewController {
                AUViewControllerHost(viewController: vc)
            } else {
                GenericAUEditorView(audioUnit: avUnit.auAudioUnit)
            }
        }
        .task(id: avUnit.auAudioUnit.description) {
            await loadViewController()
        }
    }

    private func loadViewController() async {
        isLoading = true
        viewController = nil
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            avUnit.auAudioUnit.requestViewController { vc in
                DispatchQueue.main.async {
                    self.viewController = vc
                    self.isLoading = false
                    cont.resume()
                }
            }
        }
    }
}

// MARK: - NSViewControllerRepresentable wrapper

/// Hosts the AU-supplied NSViewController inside SwiftUI.
/// Observes `preferredContentSize` to resize the SwiftUI frame accordingly.
private struct AUViewControllerHost: NSViewControllerRepresentable {
    let viewController: NSViewController

    func makeNSViewController(context: Context) -> NSViewController {
        return viewController
    }

    func updateNSViewController(_ nsViewController: NSViewController, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: NSViewController, context: Context) -> CGSize? {
        let pref = nsViewController.preferredContentSize
        if pref.width > 0 && pref.height > 0 { return pref }
        return nil
    }
}

// MARK: - Generic fallback editor

/// Shown when an AU provides no custom view controller.
/// Displays all parameters as sliders.
private struct GenericAUEditorView: View {
    let audioUnit: AUAudioUnit

    private var parameterTree: AUParameterTree? { audioUnit.parameterTree }

    var body: some View {
        if let tree = parameterTree, !tree.children.isEmpty {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(flattenParameters(tree.children), id: \.address) { param in
                        GenericParameterRow(parameter: param)
                        Divider().padding(.leading, 16)
                    }
                }
                .padding(.vertical, 8)
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 32))
                    .foregroundStyle(.tertiary)
                Text("No parameters")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func flattenParameters(_ nodes: [AUParameterNode]) -> [AUParameter] {
        nodes.flatMap { node -> [AUParameter] in
            if let param = node as? AUParameter { return [param] }
            if let group = node as? AUParameterGroup { return flattenParameters(group.children) }
            return []
        }
    }
}

private struct GenericParameterRow: View {
    let parameter: AUParameter
    @State private var value: Float

    init(parameter: AUParameter) {
        self.parameter = parameter
        _value = State(initialValue: parameter.value)
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(parameter.displayName)
                .font(.system(size: 12))
                .frame(width: 140, alignment: .leading)
                .lineLimit(1)
            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { newVal in
                        value = Float(newVal)
                        parameter.value = Float(newVal)
                    }
                ),
                in: Double(parameter.minValue)...Double(parameter.maxValue)
            )
            Text(parameter.string(fromValue: nil))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
