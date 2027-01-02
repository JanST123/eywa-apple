import SwiftUI

@main
struct EywaApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(EywaAppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    #else
    @UIApplicationDelegateAdaptor(EywaAppDelegate.self) private var appDelegate
    #endif
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appState)
                .tint(EywaTheme.pink)
                .onOpenURL { url in
                    appState.handleIncomingURL(url)
                }
                #if os(macOS)
                .frame(minWidth: 760, minHeight: 520)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1080, height: 740)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("Über Eywa!") {
                    openWindow(id: "about")
                }
            }
        }
        #endif

        #if os(macOS)
        Window("Über Eywa!", id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
        #endif
    }
}
