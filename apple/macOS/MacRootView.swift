import SwiftUI
import AppKit

struct MacRootView: View {
    enum Tab: String { case studio, create }

    @EnvironmentObject private var server: StudioServer
    @EnvironmentObject private var gallery: GalleryStore
    @AppStorage("mac.tab") private var tab: Tab = .studio
    @AppStorage("mac.autoStart") private var autoStart = true
    @State private var reloadToken = 0

    var body: some View {
        TabView(selection: $tab) {
            studioTab
                .tabItem { Label("Studio", systemImage: "rectangle.3.group") }
                .tag(Tab.studio)
            CreateView(studioRoot: server.root)
                .tabItem { Label("Quick Create", systemImage: "sparkles") }
                .tag(Tab.create)
        }
        .task {
            useStudioOutputs()
            if autoStart { await server.start() }
        }
        .onChange(of: server.root) { _, _ in useStudioOutputs() }
        .onReceive(NotificationCenter.default.publisher(for: .reloadStudio)) { _ in reloadToken += 1 }
    }

    /// Native images go into the studio's gallery folder, so both interfaces share one history
    private func useStudioOutputs() {
        let outputs = server.root.appendingPathComponent("app/outputs", isDirectory: true)
        if StudioServer.isStudioRoot(server.root) { gallery.use(directory: outputs) }
    }

    @ViewBuilder
    private var studioTab: some View {
        switch server.state {
        case .running:
            StudioWebView(url: server.webURL, reloadToken: reloadToken)
        case .starting:
            VStack(spacing: 14) {
                ProgressView()
                Text("Starting the studio…").font(.title3)
                Text("This takes a few seconds.").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .stopped:
            ServerMessageView(
                icon: "power",
                title: "The studio is off",
                message: Text("Start it to chat, generate, transcribe and more. Quick Create works without it."),
                primary: ("Start Studio", { Task { await server.start() } })
            )
        case .needsSetup(let message):
            ServerMessageView(
                icon: "wrench.and.screwdriver",
                title: "One-time setup needed",
                message: Text(verbatim: message),
                primary: ("Run Setup in Terminal", { server.runSetupInTerminal() }),
                secondary: ("Try Again", { Task { await server.start() } })
            )
        case .failed(let message):
            ServerMessageView(
                icon: "exclamationmark.triangle",
                title: "The studio couldn't start",
                message: Text(verbatim: message),
                primary: ("Try Again", { Task { await server.start() } }),
                showLog: true
            )
        }
    }
}

private struct ServerMessageView: View {
    let icon: String
    let title: LocalizedStringKey
    let message: Text
    var primary: (LocalizedStringKey, () -> Void)
    var secondary: (LocalizedStringKey, () -> Void)? = nil
    var showLog = false
    @EnvironmentObject private var server: StudioServer

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon).font(.system(size: 40)).foregroundStyle(.secondary)
            Text(title).font(.title2.bold())
            message
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 460)
            HStack {
                Button(primary.0, action: primary.1).buttonStyle(.borderedProminent)
                if let secondary { Button(secondary.0, action: secondary.1) }
            }
            .controlSize(.large)
            if showLog, !server.log.isEmpty {
                ScrollView {
                    Text(verbatim: server.log.suffix(60).joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .environment(\.layoutDirection, .leftToRight)
                }
                .frame(maxWidth: 720, maxHeight: 220)
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MacSettingsView: View {
    @EnvironmentObject private var server: StudioServer
    @AppStorage("mac.autoStart") private var autoStart = true

    var body: some View {
        Form {
            Section("Studio folder") {
                LabeledContent("Folder") {
                    Text(verbatim: server.root.path)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                }
                if !StudioServer.isStudioRoot(server.root) {
                    Text("This folder doesn't contain the studio. Choose the folder that has mac.sh in it.")
                        .foregroundStyle(.orange)
                }
                HStack {
                    Button("Choose…") { chooseFolder() }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([server.root]) }
                    Button("Open Models Folder") {
                        NSWorkspace.shared.open(server.root.appendingPathComponent("app/models", isDirectory: true))
                    }
                }
            }
            Section("Server") {
                Toggle("Start the studio when the app opens", isOn: $autoStart)
                LabeledContent("Address") {
                    Text(verbatim: server.baseURL.absoluteString).textSelection(.enabled)
                }
                HStack {
                    if server.isRunning {
                        Button("Restart") { Task { await server.restart() } }
                        Button("Stop") { server.stop() }
                    } else {
                        Button("Start") { Task { await server.start() } }
                    }
                    Button("Run Setup in Terminal") { server.runSetupInTerminal() }
                }
                Text("To use the studio from your iPhone, run UAIS_HOST=0.0.0.0 ./mac.sh in Terminal and enter this Mac's address in the iPhone app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Language") {
                Text("The app follows your Mac's language. To use Arabic just for this app, go to System Settings › General › Language & Region › Applications.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = server.root
        panel.prompt = String(localized: "Use This Folder")
        if panel.runModal() == .OK, let url = panel.url {
            server.setRoot(url)
            Task { await server.restart() }
        }
    }
}
