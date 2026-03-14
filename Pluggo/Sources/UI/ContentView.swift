import SwiftUI

struct ContentView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            TopBarView()

            HSplitView {
                PluginChainView()
                    .frame(minWidth: 200, maxWidth: 260)

                MainEditorView()
                    .frame(minWidth: 400, maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            BottomBarView()
        }
        .frame(minWidth: 700, minHeight: 500)
    }
}
