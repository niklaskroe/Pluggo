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
    @State private var preferredSize: CGSize = .zero

    var body: some View {
        Group {
            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let vc = viewController {
                AUViewControllerHost(viewController: vc) { size in
                    preferredSize = size
                }
                .frame(
                    width:  preferredSize.width  > 0 ? preferredSize.width  : nil,
                    height: preferredSize.height > 0 ? preferredSize.height : nil
                )
            } else {
                GenericAUEditorView(audioUnit: avUnit.auAudioUnit)
            }
        }
        .task(id: ObjectIdentifier(avUnit)) {
            await loadViewController()
        }
    }

    private func loadViewController() async {
        isLoading = true
        viewController = nil
        preferredSize = .zero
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

// MARK: - NSViewRepresentable wrapper

/// Hosts the AU-supplied NSViewController's view inside a plain NSView container.
///
/// Using NSViewRepresentable (not NSViewControllerRepresentable) gives us direct
/// control over the plugin NSView's frame and hit-testing, which fixes:
///   - View cut-off: we drive the SwiftUI frame from preferredContentSize via KVO
///   - Not interactable: no SwiftUI VC container intercepts events
private struct AUViewControllerHost: NSViewRepresentable {
    let viewController: NSViewController
    let onSizeChange: (CGSize) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSizeChange: onSizeChange) }

    func makeNSView(context: Context) -> NSView {
        let container = AUContainerView()
        context.coordinator.attach(viewController: viewController, to: container)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    // MARK: Container view

    /// A plain NSView that reports its intrinsicContentSize from the hosted plugin view.
    /// This drives SwiftUI's layout without relying on .frame() modifiers.
    final class AUContainerView: NSView {
        var pluginView: NSView? {
            didSet { invalidateIntrinsicContentSize() }
        }

        override var intrinsicContentSize: NSSize {
            pluginView?.frame.size ?? NSSize(width: NSView.noIntrinsicMetric,
                                             height: NSView.noIntrinsicMetric)
        }

        override func layout() {
            super.layout()
            pluginView?.frame = bounds
        }
    }

    // MARK: Coordinator / KVO

    // Swift 6 forbids typed KVO key paths to @MainActor properties, so we use
    // plain NSObject KVO (string-based) which has no actor restrictions.
    class Coordinator: NSObject, @unchecked Sendable {
        private weak var observed: NSViewController?
        private nonisolated(unsafe) static var kvoContext = 0
        let onSizeChange: (CGSize) -> Void

        init(onSizeChange: @escaping (CGSize) -> Void) {
            self.onSizeChange = onSizeChange
        }

        @MainActor
        func attach(viewController vc: NSViewController, to container: AUContainerView) {
            observed = vc

            // Load the view so preferredContentSize is populated before we read it.
            _ = vc.view

            // Add plugin view as a plain subview — no VC containment needed here.
            // VC containment would require a parent VC we don't easily have.
            container.addSubview(vc.view)
            vc.view.autoresizingMask = [.width, .height]
            container.pluginView = vc.view

            // Seed initial size if already known.
            let initial = vc.preferredContentSize
            if initial.width > 0 && initial.height > 0 {
                onSizeChange(initial)
            }

            vc.addObserver(self, forKeyPath: "preferredContentSize",
                           options: [.new], context: &Coordinator.kvoContext)
        }

        deinit {
            observed?.removeObserver(self, forKeyPath: "preferredContentSize",
                                     context: &Coordinator.kvoContext)
        }

        override func observeValue(forKeyPath keyPath: String?,
                                   of object: Any?,
                                   change: [NSKeyValueChangeKey: Any]?,
                                   context: UnsafeMutableRawPointer?) {
            guard context == &Coordinator.kvoContext,
                  keyPath == "preferredContentSize",
                  let sizeValue = change?[.newKey] as? NSValue else {
                super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
                return
            }
            let size = sizeValue.sizeValue
            guard size.width > 0 && size.height > 0 else { return }
            DispatchQueue.main.async { [weak self] in self?.onSizeChange(size) }
        }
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
