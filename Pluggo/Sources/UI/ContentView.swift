import SwiftUI

struct ContentView: View {
    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "guitars")
                .font(.system(size: 64))
                .foregroundStyle(.primary)

            Text("Pluggo")
                .font(.largeTitle)
                .fontWeight(.bold)

            Text("Plugin chain goes here")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}
