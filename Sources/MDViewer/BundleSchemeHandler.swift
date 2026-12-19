import WebKit
import UniformTypeIdentifiers

/// Serves the bundled web/ folder under mdv://app/. Using our own scheme (instead of file://)
/// gives the page a real origin, lets us attach a CSP response header, and keeps the page
/// from ever touching the filesystem.
final class BundleSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "mdv"
    static let indexURL = URL(string: "mdv://app/index.html")!

    static let csp = "default-src 'none'; script-src mdv:; style-src mdv:; img-src data: mdvlocal:; font-src 'none'; "
        + "connect-src 'none'; media-src 'none'; object-src 'none'; frame-src 'none'; "
        + "form-action 'none'; base-uri 'none'"

    private let root = Bundle.main.resourceURL!.appendingPathComponent("web", isDirectory: true)

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.host == "app",
              url.pathComponents.count == 2 else { return task.didFailWithError(URLError(.badURL)) }
        let file = root.appendingPathComponent(url.lastPathComponent)   // flat dir: no traversal
        guard let data = try? Data(contentsOf: file) else {
            return task.didFailWithError(URLError(.fileDoesNotExist))
        }
        let mime: String
        switch file.pathExtension {
        case "html": mime = "text/html; charset=utf-8"
        case "js": mime = "text/javascript; charset=utf-8"
        case "css": mime = "text/css; charset=utf-8"
        default: return task.didFailWithError(URLError(.unsupportedURL))
        }
        let headers = ["Content-Type": mime,
                       "Content-Length": String(data.count),
                       "Content-Security-Policy": Self.csp,
                       "X-Content-Type-Options": "nosniff",
                       "Cache-Control": "no-store"]
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
