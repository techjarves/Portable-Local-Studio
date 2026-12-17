import Foundation
import AppKit

/// Starts and stops the studio's Node server (scripts/server/serve.cjs) and reports when it's reachable.
/// If a server is already running on the port (for example from ./mac.sh), the app just uses it.
@MainActor
final class StudioServer: ObservableObject {
    enum State: Equatable {
        case stopped
        case starting
        case running(external: Bool)
        case needsSetup(String)
        case failed(String)
    }

    @Published private(set) var state: State = .stopped
    @Published private(set) var log: [String] = []
    @Published var root: URL

    let port: Int
    private var process: Process?

    static let rootDefaultsKey = "studioRoot"

    init(port: Int = 1420) {
        self.port = port
        self.root = StudioServer.initialRoot()
    }

    var baseURL: URL { URL(string: "http://localhost:\(port)/")! }

    var webURL: URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "lang", value: AppLanguage.webQuery)]
        return components.url!
    }

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    // MARK: Studio folder

    static func isStudioRoot(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent("scripts/server/serve.cjs").path)
    }

    private static func initialRoot() -> URL {
        if let saved = UserDefaults.standard.string(forKey: rootDefaultsKey) {
            let url = URL(fileURLWithPath: saved, isDirectory: true)
            if isStudioRoot(url) { return url }
        }
        // Built from this repository: Info.plist carries $(SRCROOT)/..
        if let fromBuild = Bundle.main.object(forInfoDictionaryKey: "LSStudioRoot") as? String, !fromBuild.isEmpty {
            let url = URL(fileURLWithPath: fromBuild, isDirectory: true).standardizedFileURL
            if isStudioRoot(url) { return url }
        }
        // Next to the app (the app copied into the studio folder)
        let besideApp = Bundle.main.bundleURL.deletingLastPathComponent()
        if isStudioRoot(besideApp) { return besideApp }
        return besideApp
    }

    func setRoot(_ url: URL) {
        root = url.standardizedFileURL
        UserDefaults.standard.set(root.path, forKey: Self.rootDefaultsKey)
    }

    // MARK: Lifecycle

    func start() async {
        if case .starting = state { return }
        if await isHealthy() {
            state = .running(external: process == nil)
            return
        }
        guard Self.isStudioRoot(root) else {
            state = .needsSetup(String(localized: "Choose the Portable AI Studio folder in Settings (the folder that contains mac.sh)."))
            return
        }
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("app/dist/index.html").path) else {
            state = .needsSetup(String(localized: "The studio hasn't been set up on this Mac yet. Run the one-time setup, then start it again."))
            return
        }
        guard let node = findNode() else {
            state = .needsSetup(String(localized: "Node.js wasn't found. Run the one-time setup; it downloads a private copy."))
            return
        }

        state = .starting
        appendLog("Starting \(node.path) scripts/server/serve.cjs in \(root.path)")
        let proc = Process()
        proc.executableURL = node
        proc.arguments = [root.appendingPathComponent("scripts/server/serve.cjs").path]
        proc.currentDirectoryURL = root
        var env = ProcessInfo.processInfo.environment
        env["PORT"] = String(port)
        // GUI apps start with a bare PATH; add the usual tool locations the backends may need
        let extraPath = ["/opt/homebrew/bin", "/usr/local/bin", node.deletingLastPathComponent().path]
        env["PATH"] = (extraPath + [(env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")]).joined(separator: ":")
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.appendLog(text) }
        }
        proc.terminationHandler = { [weak self] finished in
            Task { @MainActor in
                guard let self, self.process === finished else { return }
                self.process = nil
                pipe.fileHandleForReading.readabilityHandler = nil
                if case .starting = self.state {
                    self.state = .failed(String(localized: "The studio server stopped while starting. See the log for details."))
                } else if case .running = self.state {
                    self.state = .stopped
                }
            }
        }

        do {
            try proc.run()
            process = proc
        } catch {
            state = .failed(error.localizedDescription)
            return
        }

        for _ in 0..<120 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard process != nil else { return }
            if await isHealthy() {
                state = .running(external: false)
                return
            }
        }
        state = .failed(String(localized: "The studio server didn't answer within a minute. See the log for details."))
    }

    /// Stops the server this app started (SIGTERM lets it shut its model backends down too)
    func stop() {
        guard let proc = process else {
            state = .stopped
            return
        }
        proc.terminate()
        process = nil
        state = .stopped
    }

    /// Blocking stop used when the app quits, so no server is left behind
    nonisolated func stopAndWait(_ proc: Process?) {
        guard let proc, proc.isRunning else { return }
        proc.terminate()
        let deadline = Date().addingTimeInterval(5)
        while proc.isRunning && Date() < deadline { usleep(100_000) }
        if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
    }

    var runningProcess: Process? { process }

    func restart() async {
        stop()
        try? await Task.sleep(nanoseconds: 800_000_000)
        await start()
    }

    /// Opens Terminal and runs ./mac.sh, which downloads Node, the engines and builds the interface
    func runSetupInTerminal() {
        let escaped = root.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "tell application \"Terminal\"\nactivate\ndo script \"cd \\\"\(escaped)\\\" && ./mac.sh\"\nend tell"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        try? proc.run()
    }

    // MARK: Helpers

    private func isHealthy() async -> Bool {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/health"))
        request.timeoutInterval = 1.5
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    private func findNode() -> URL? {
        let candidates = [
            root.appendingPathComponent("app/tools/node-mac/bin/node").path,
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
        ]
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return URL(fileURLWithPath: found)
        }
        // nvm installs
        let nvm = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nvm/versions/node")
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvm.path).sorted().reversed() {
            for version in versions {
                let path = nvm.appendingPathComponent(version).appendingPathComponent("bin/node").path
                if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
            }
        }
        return nil
    }

    private func appendLog(_ text: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        log.append(contentsOf: lines)
        if log.count > 800 { log.removeFirst(log.count - 800) }
    }
}
