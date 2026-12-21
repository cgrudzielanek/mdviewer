import Cocoa
import QuickLookUI
import WebKit

/// Finder / Spotlight / Open-dialog preview (press Space on a .md file). Reuses the app's page and sanitizer:
/// same CSP, no network. Relative images show a placeholder because a preview has no folder access.
@objc(MDVPreviewViewController)
final class PreviewViewController: NSViewController, QLPreviewingController, WKNavigationDelegate, WKScriptMessageHandler {
    private var webView: WKWebView!
    private var ready = false
    private var pendingText: String?
    private var requestID = 0
    private var waiting: (id: Int, continuation: CheckedContinuation<Void, Never>)?

    /// WKUserContentController retains its handlers; a weak hop keeps this controller from living forever.
    private final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?
        init(_ target: WKScriptMessageHandler) { self.target = target }
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(c, didReceive: message)
        }
    }

    override func loadView() {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(BundleSchemeHandler(), forURLScheme: BundleSchemeHandler.scheme)
        config.userContentController.add(WeakHandler(self), name: "mdv")
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        webView.navigationDelegate = self
        webView.allowsLinkPreview = false
        webView.setValue(false, forKey: "drawsBackground")
        view = webView
        webView.load(URLRequest(url: BundleSchemeHandler.indexURL))
    }

    func preparePreviewOfFile(at url: URL) async throws {
        _ = view                                              // make sure the web view exists
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let text = String(decoding: data.prefix(4 * 1024 * 1024), as: UTF8.self)   // cap huge files
        requestID += 1
        let id = requestID
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiting?.continuation.resume()                    // an older, overlapping request is superseded
            waiting = (id, continuation)
            show(text)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.finishWaiting(id) }   // never hold Finder hostage
        }
    }

    private func finishWaiting(_ id: Int? = nil) {
        guard let w = waiting, id == nil || w.id == id else { return }
        waiting = nil
        w.continuation.resume()
    }

    private func show(_ text: String) {
        guard ready else { pendingText = text; return }
        webView.callAsyncJavaScript("render(text, false)", arguments: ["text": text], in: nil, in: .page,
                                    completionHandler: nil)
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
        switch body["type"] as? String {
        case "ready":
            ready = true
            if let text = pendingText { pendingText = nil; show(text) }
        case "toc":
            finishWaiting()                                   // render() posts this when the page is built
        default: break
        }
    }

    // A preview never navigates anywhere; links are inert.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        let ownPage = url == BundleSchemeHandler.indexURL && action.navigationType == .other
        let diagramFrame = url == BundleSchemeHandler.frameURL && action.targetFrame?.isMainFrame == false
        decisionHandler(ownPage || diagramFrame ? .allow : .cancel)
    }
}
