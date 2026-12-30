import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        NavigationSplitView {
            List {
                Section("Eywa! – powered by Matrix") {
                    Label("Rooms will appear here", systemImage: "bubble.left.and.bubble.right")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Eywa!")
            #if os(macOS)
            .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 360)
            #endif
        } detail: {
            ContentUnavailableView(
                "Eywa! – powered by Matrix",
                systemImage: "sparkles",
                description: Text("Homeserver: \(appState.homeserverURL)")
            )
        }
    }
}

#Preview {
    ContentView()
        .environment(AppState())
}
