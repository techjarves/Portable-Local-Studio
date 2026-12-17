import SwiftUI

@main
struct LocalStudioApp: App {
    @StateObject private var generator = ImageGenerator()
    @StateObject private var gallery = GalleryStore()

    var body: some Scene {
        WindowGroup {
            IOSRootView()
                .environmentObject(generator)
                .environmentObject(gallery)
        }
    }
}

struct IOSRootView: View {
    enum Tab: String { case create, studio }
    @AppStorage("ios.tab") private var tab: Tab = .create

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                CreateView(studioRoot: nil)
            }
            .tabItem { Label("Create", systemImage: "sparkles") }
            .tag(Tab.create)

            NavigationStack {
                RemoteStudioView()
            }
            .tabItem { Label("Mac Studio", systemImage: "desktopcomputer") }
            .tag(Tab.studio)
        }
    }
}
