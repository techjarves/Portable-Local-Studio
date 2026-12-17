import SwiftUI
import WebKit

/// Shows the studio's web interface. On the Mac it is the local server; on iPhone/iPad, the Mac's address.
struct StudioWebView {
    let url: URL
    /// Bumped to force a reload (e.g. after the server restarts)
    var reloadToken: Int = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    fileprivate func makeWebView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        #if os(iOS)
        config.allowsInlineMediaPlayback = true
        #endif
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        #if DEBUG
        if #available(macOS 13.3, iOS 16.4, *) { webView.isInspectable = true }
        #endif
        context.coordinator.load(url, in: webView, token: reloadToken)
        return webView
    }

    fileprivate func update(_ webView: WKWebView, context: Context) {
        context.coordinator.load(url, in: webView, token: reloadToken)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        private var loadedURL: URL?
        private var loadedToken = -1

        func load(_ url: URL, in webView: WKWebView, token: Int) {
            guard url != loadedURL || token != loadedToken else { return }
            loadedURL = url
            loadedToken = token
            webView.load(URLRequest(url: url))
        }

        // The microphone (Transcribe screen) is the studio's own page asking; allow it
        @available(macOS 12.0, iOS 15.0, *)
        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            decisionHandler(.grant)
        }

        // Links that open a new window (docs, model pages) go to the default browser
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url { openExternally(url) }
            return nil
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if navigationAction.shouldPerformDownload {
                decisionHandler(.download)
                return
            }
            // Keep the studio inside the app; send other sites to the browser
            if let url = navigationAction.request.url, navigationAction.navigationType == .linkActivated,
               url.host != loadedURL?.host, ["http", "https"].contains(url.scheme ?? "") {
                openExternally(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        // Downloads (saved images, transcripts, audio) go to the Downloads folder, or Files on iPhone
        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
            let fm = FileManager.default
            #if os(iOS)
            let folder = fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Downloads", isDirectory: true)
            #else
            let folder = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            #endif
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var destination = folder.appendingPathComponent(suggestedFilename)
            var counter = 1
            let stem = destination.deletingPathExtension().lastPathComponent
            let ext = destination.pathExtension
            while fm.fileExists(atPath: destination.path) {
                destination = folder.appendingPathComponent("\(stem) \(counter)").appendingPathExtension(ext)
                counter += 1
            }
            completionHandler(destination)
        }

        #if os(macOS)
        // <input type="file"> (importing models, audio, images)
        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.canChooseFiles = true
            panel.begin { response in completionHandler(response == .OK ? panel.urls : nil) }
        }

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let alert = NSAlert()
            alert.messageText = message
            alert.runModal()
            completionHandler()
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: String(localized: "OK"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            completionHandler(alert.runModal() == .alertFirstButtonReturn)
        }
        #endif

        private func openExternally(_ url: URL) {
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #else
            UIApplication.shared.open(url)
            #endif
        }
    }
}

#if os(macOS)
extension StudioWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeWebView(context: context) }
    func updateNSView(_ nsView: WKWebView, context: Context) { update(nsView, context: context) }
}
#else
extension StudioWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeWebView(context: context) }
    func updateUIView(_ uiView: WKWebView, context: Context) { update(uiView, context: context) }
}
#endif

enum AppLanguage {
    /// "ar" when the app runs in Arabic, so the web studio opens in the same language
    static var webQuery: String {
        Bundle.main.preferredLocalizations.first?.hasPrefix("ar") == true ? "ar" : "en"
    }
}
