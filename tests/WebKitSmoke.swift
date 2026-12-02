import Cocoa
import WebKit

@MainActor final class SmokeDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    var window: NSWindow!
    var web: WKWebView!
    var received = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent(); config.userContentController.add(self, name: "guanlan")
        config.userContentController.addUserScript(WKUserScript(source: "window.addEventListener('error', e => window.webkit.messageHandlers.guanlan.postMessage({action:'smokeError',error:e.message || e.target?.src || 'resource error'}),true);", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820), configuration: config); web.navigationDelegate = self
        window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false); window.contentView = web
        window.isRestorable = false
        let path = CommandLine.arguments[1]
        let root = URL(fileURLWithPath: path).appendingPathComponent("Contents/Resources/Web")
        web.loadFileURL(root.appendingPathComponent("index.html"), allowingReadAccessTo: root)
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { if !self.received { fputs("FAIL: WebKit did not execute production React bridge\n", stderr); exit(1) } }
    }
    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        Task { @MainActor in
            guard let body = message.body as? [String: Any] else { return }
            if body["action"] as? String == "smokeError" { print("WebKit resource error: \(body["error"] ?? "unknown")"); return }
            guard body["action"] as? String == "getState", let id = body["id"] as? String else { return }
            guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.isFileURL == true else { fputs("FAIL: invalid bridge frame\n", stderr); exit(1) }
            received = true
            let state = AppState(stocks: [], quotes: [:], indexes: [], settings: Settings(), hasAPIKey: false, alerts: [], analyses: [], marketStatus: "非交易时段", lastRefresh: nil, refreshing: false, error: nil, dataDirectory: "/tmp/guanlan-smoke", loginEnabled: false, notificationStatus: "未启用")
            let payload: [String: Any] = ["id": id, "result": jsonObject(state), "error": NSNull()]
            let data = try! JSONSerialization.data(withJSONObject: payload)
            web.evaluateJavaScript("window.__nativeReply(\(String(decoding: data, as: UTF8.self)))") { _, error in
                if let error { fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    self.web.evaluateJavaScript("document.querySelector('h1')?.textContent") { result, error in
                        guard error == nil, (result as? String)?.contains("市场有波澜") == true else { fputs("FAIL: React UI did not mount in WebKit\n", stderr); exit(1) }
                        print("PASS: packaged React assets load in macOS WebKit; native bridge request/reply and UI render succeeded")
                        NSApp.terminate(nil)
                    }
                }
            }
        }
    }
    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            print("WebKit file navigation finished")
            webView.evaluateJavaScript("JSON.stringify({ready:document.readyState,reply:typeof window.__nativeReply,title:document.title,text:document.body.innerText.slice(0,100)})") { result, error in print("WebKit document: \(result ?? error?.localizedDescription ?? "unknown")") }
        }
    }
}
@main struct WebKitSmoke {
    static func main() {
        let app = NSApplication.shared; let delegate = SmokeDelegate(); app.delegate = delegate
        app.setActivationPolicy(.prohibited)
        withExtendedLifetime(delegate) { app.run() }
    }
}
