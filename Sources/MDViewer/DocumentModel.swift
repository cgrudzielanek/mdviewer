import SwiftUI
import WebKit

struct TOCItem: Identifiable, Hashable {
    let id: String
    let text: String
    let level: Int
}

/// One per window: owns the WKWebView, the file watcher and find state.
@MainActor
final class DocumentModel: NSObject, ObservableObject {
    @Published private(set) var url: URL?
    @Published private(set) var toc: [TOCItem] = []
    @Published private(set) var errorMessage: String?
    @Published var showFind = false
    @Published var findText = ""
    @Published private(set) var findMissed = false
    @Published private(set) var findFocusTick = 0
    @Published var dropTargeted = false
    @Published private(set) var folderRoot: URL?
    @Published private(set) var needsFolderAccess = false
    @Published private(set) var fileMissing = false
    private var isLoading = false
    private var loadGeneration = 0
    private var scanGeneration = 0
    nonisolated static let maxDocumentBytes = 20 * 1024 * 1024
    @Published private(set) var tree: [FileNode] = []
    @Published var sidebarTab: SidebarTab = .contents
    private var bannerDismissed = false
    private var pendingAnchor: String?

    enum SidebarTab: String, CaseIterable, Identifiable {
        case contents = "Contents", files = "Files"
        var id: String { rawValue }
    }

    /// Where relative resources resolve (the document's folder) and what they're confined to (the granted folder).
    var localContext: (docDir: URL, root: URL)? {
        guard let url, let folderRoot else { return nil }
        return (url.deletingLastPathComponent(), folderRoot)
    }
    let slotID = UUID()

    let webView: DropWebView
    private var pageReady = false
    private var pendingRender: (text: String, keepScroll: Bool)?
    private var stamp: FileStamp?
    private var timer: Timer?

    private struct FileStamp: Equatable {
        let modified: Date
        let size: Int
        init?(_ file: URL) {
            var url = file
            url.removeAllCachedResourceValues()
            guard let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let d = v.contentModificationDate else { return nil }
            modified = d; size = v.fileSize ?? 0
        }
    }

    override init() {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(BundleSchemeHandler(), forURLScheme: BundleSchemeHandler.scheme)
        let local = LocalFileSchemeHandler()
        config.setURLSchemeHandler(local, forURLScheme: LocalFileSchemeHandler.scheme)
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let proxy = MessageProxy()
        config.userContentController.add(proxy, name: "mdv")   // must precede WKWebView(): it copies config
        webView = DropWebView(frame: .zero, configuration: config)
        super.init()
        proxy.model = self
        local.model = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.underPageBackgroundColor = .textBackgroundColor
        webView.allowsLinkPreview = false      // Force Click would otherwise fetch http(s) link targets
        webView.pageZoom = PageZoom.level
        NotificationCenter.default.addObserver(forName: PageZoom.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.webView.pageZoom = PageZoom.level }
        }
        webView.load(URLRequest(url: BundleSchemeHandler.indexURL))
    }

    /// Brings this document's tab (or window) to the front.
    func reveal() {
        // Deferred: SwiftUI handles the same open event and would otherwise reselect the old tab.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let window = self?.webView.window else { return }
            window.tabGroup?.selectedWindow = window
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: Loading & live reload

    func open(_ newURL: URL) {
        guard newURL != url else { return }
        url = newURL
        OpenRouter.shared.track(self, url: newURL)
        bannerDismissed = false
        needsFolderAccess = false
        pendingAnchor = OpenRouter.shared.takeAnchor(for: newURL)
        if let root = FolderAccess.shared.root(covering: newURL) { setFolderRoot(root) }
        else if let current = folderRoot, !FolderAccess.canonical(newURL).hasPrefix(FolderAccess.canonical(current) + "/") {
            folderRoot = nil; tree = []
        }
        toc = []
        stamp = nil
        load(keepScroll: false)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                self.poll()
            }
        }
    }

    private enum LoadResult {
        case ok(String, FileStamp?)
        case tooLarge(Int)
        case failed(String, missing: Bool)
    }

    /// Reads off the main thread. The stamp is taken *before* the read: if the file changes meanwhile, the next poll
    /// sees a newer stamp and reloads, instead of pairing old bytes with a new stamp and never reloading.
    nonisolated private static func read(_ url: URL) -> LoadResult {
        let stamp = FileStamp(url)
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values.isRegularFile == false { return .failed("it isn't a regular file", missing: false) }
            if let size = values.fileSize, size > maxDocumentBytes { return .tooLarge(size) }
            return .ok(String(decoding: try Data(contentsOf: url), as: UTF8.self), stamp)
        } catch {
            let missing = (error as NSError).code == NSFileReadNoSuchFileError
            return .failed(error.localizedDescription, missing: missing)
        }
    }

    private func load(keepScroll: Bool) {
        guard let url else { return }
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) { Self.read(url) }.value
            guard let self, generation == self.loadGeneration, self.url == url else { return }   // superseded
            self.isLoading = false
            self.apply(result, url: url, keepScroll: keepScroll)
        }
    }

    private func apply(_ result: LoadResult, url: URL, keepScroll: Bool) {
        switch result {
        case let .ok(text, stamp):
            self.stamp = stamp
            errorMessage = nil
            fileMissing = false
            render(text, keepScroll: keepScroll)
        case let .tooLarge(size):
            stamp = FileStamp(url)
            if !keepScroll {
                errorMessage = "\(url.lastPathComponent) is \(size / 1_048_576) MB. MDViewer opens files up to "
                    + "\(Self.maxDocumentBytes / 1_048_576) MB."
            } else { fileMissing = false }
        case let .failed(message, missing):
            if keepScroll {
                if missing { fileMissing = true }          // keep showing the last version, and say so
            } else if missing {
                errorMessage = "\(url.lastPathComponent) doesn't exist any more."
            } else {
                errorMessage = "Couldn't read \(url.lastPathComponent): \(message)\n\nUse File > Open to grant access again."
            }
        }
    }

    /// Editors often save by replacing the file, so poll mtime/size instead of watching an fd.
    private func poll() {
        guard let url, !isLoading else { return }
        guard let now = FileStamp(url) else {
            if errorMessage == nil && stamp != nil { fileMissing = true }       // deleted or moved
            return
        }
        if fileMissing { fileMissing = false; stamp = nil }                     // it came back: reload it
        guard now != stamp else { return }
        load(keepScroll: true)
    }

    private func render(_ text: String, keepScroll: Bool) {
        guard pageReady else { pendingRender = (text, keepScroll); return }
        webView.callAsyncJavaScript("render(text, keep)", arguments: ["text": text, "keep": keepScroll],
                                    in: nil, in: .page, completionHandler: nil)
    }

    func scrollTo(_ item: TOCItem) {
        webView.callAsyncJavaScript("scrollToHeading(id)", arguments: ["id": item.id],
                                    in: nil, in: .page, completionHandler: nil)
    }

    // MARK: Folder access and relative links

    private func setFolderRoot(_ root: URL) {
        folderRoot = root
        needsFolderAccess = false
        scanGeneration += 1
        let generation = scanGeneration
        Task { @MainActor [weak self] in
            let nodes = await Task.detached { FolderScanner.scan(root) }.value
            guard let self, generation == self.scanGeneration else { return }   // a newer scan replaced this one
            self.tree = nodes
        }
    }

    /// Asks for a folder, then re-renders so images that were blocked now load.
    func grantFolderAccess(showFiles: Bool = false) {
        guard let root = FolderAccess.shared.requestGrant(near: url) else { return }
        setFolderRoot(root)
        if showFiles { sidebarTab = .files }
        if url != nil { load(keepScroll: true) }
    }

    func dismissAccessBanner() { bannerDismissed = true; needsFolderAccess = false }

    func noteLocalAccessDenied() { if folderRoot == nil && !bannerDismissed { needsFolderAccess = true } }

    /// A relative link clicked in the page. Only Markdown files inside the granted folder open (as tabs).
    private func openLocalLink(_ href: String) {
        guard let url else { return }
        var path = href
        var fragment: String?
        if let i = path.firstIndex(of: "#") { fragment = String(path[path.index(after: i)...]); path = String(path[..<i]) }
        if let i = path.firstIndex(of: "?") { path = String(path[..<i]) }
        path = path.removingPercentEncoding ?? path
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\0"),
              FolderScanner.markdownExtensions.contains((path as NSString).pathExtension.lowercased()) else { return }
        if folderRoot == nil {
            grantFolderAccess()
            guard folderRoot != nil else { return }
        }
        guard let root = folderRoot else { return }
        let target = url.deletingLastPathComponent().appendingPathComponent(path)
            .standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        guard target.path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/"),
              FolderScanner.markdownExtensions.contains(target.pathExtension.lowercased()),   // after symlinks resolve
              (try? target.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              FileManager.default.isReadableFile(atPath: target.path) else {
            errorMessage = "Couldn't open \(path): it's missing or outside the folder you allowed."
            return
        }
        let anchor = fragment.flatMap { $0.removingPercentEncoding ?? $0 }
        OpenRouter.shared.open(target, anchor: anchor)
    }

    func scrollToAnchor(_ anchor: String) {
        webView.callAsyncJavaScript("scrollToHeading(id)", arguments: ["id": anchor.lowercased()],
                                    in: nil, in: .page, completionHandler: nil)
    }

    // MARK: Find

    func beginFind() { showFind = true; findFocusTick += 1 }

    func closeFind() {
        showFind = false
        findMissed = false
        webView.evaluateJavaScript("getSelection().removeAllRanges()", completionHandler: nil)
    }

    func find(forward: Bool) {
        guard !findText.isEmpty else { findMissed = false; return }
        if !showFind { beginFind() }
        let cfg = WKFindConfiguration()
        cfg.backwards = !forward
        cfg.wraps = true
        cfg.caseSensitive = false
        webView.find(findText, configuration: cfg) { [weak self] result in
            Task { @MainActor in self?.findMissed = !result.matchFound }
        }
    }

    // MARK: PDF

    /// Opens the print panel; choose PDF > Save as PDF. (A sandbox with read-only file access can't
    /// write a file itself, but the system print service can.)
    func exportPDF() {
        guard let window = webView.window else { return }
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.topMargin = 48; info.bottomMargin = 48; info.leftMargin = 48; info.rightMargin = 48
        let op = webView.printOperation(with: info)
        op.jobTitle = url?.deletingPathExtension().lastPathComponent ?? "Document"
        op.view?.frame = webView.bounds
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    // MARK: Messages from the page

    fileprivate func handle(_ body: [String: Any]) {
        switch body["type"] as? String {
        case "ready":
            pageReady = true
            if let p = pendingRender { pendingRender = nil; render(p.text, keepScroll: p.keepScroll) }
        case "link":
            if let href = body["href"] as? String { openLocalLink(href) }
        case "local-refs":
            if (body["count"] as? Int ?? 0) > 0, folderRoot == nil, !bannerDismissed { needsFolderAccess = true }
        case "toc":
            let items = (body["items"] as? [[String: Any]]) ?? []
            toc = items.compactMap {
                guard let id = $0["id"] as? String, let text = $0["text"] as? String,
                      let level = $0["level"] as? Int else { return nil }
                return TOCItem(id: id, text: text, level: level)
            }
            if let anchor = pendingAnchor { pendingAnchor = nil; scrollToAnchor(anchor) }
        default: break
        }
    }

    nonisolated static func openExternally(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return }
        NSWorkspace.shared.open(url)
    }
}

/// WKUserContentController retains its handlers; this keeps the model out of that cycle.
private final class MessageProxy: NSObject, WKScriptMessageHandler {
    weak var model: DocumentModel?
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        // Only the page itself talks to the app. A diagram frame (sandboxed, runs Mermaid) must not.
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
        model?.handle(body)
    }
}

extension DocumentModel: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let target = action.request.url else { return decisionHandler(.cancel) }
        if target == BundleSchemeHandler.indexURL, action.navigationType == .other {
            return decisionHandler(.allow)               // our own page, nothing else
        }
        if target == BundleSchemeHandler.frameURL, action.targetFrame?.isMainFrame == false {
            return decisionHandler(.allow)               // the diagram frame, only ever as a sub-frame
        }
        if action.navigationType == .linkActivated { Self.openExternally(target) }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = action.request.url { Self.openExternally(u) }   // target=_blank etc.
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pageReady = false
        webView.load(URLRequest(url: BundleSchemeHandler.indexURL))
        load(keepScroll: false)
    }
}


/// WKWebView registers for drags itself and swallows file drops before SwiftUI's .onDrop sees them,
/// so Markdown files dropped over the preview are accepted here and forwarded to the window.
final class DropWebView: WKWebView {
    var onDropFiles: (([URL]) -> Void)?
    var onDropTarget: ((Bool) -> Void)?

    private func markdownURLs(_ sender: NSDraggingInfo) -> [URL] {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return (urls ?? []).filter { OpenRouter.markdownExtensions.contains($0.pathExtension.lowercased()) }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !markdownURLs(sender).isEmpty else { return [] }
        onDropTarget?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        markdownURLs(sender).isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { onDropTarget?(false) }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { !markdownURLs(sender).isEmpty }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDropTarget?(false)
        let urls = markdownURLs(sender)
        guard !urls.isEmpty else { return false }
        onDropFiles?(urls)
        return true
    }
}
