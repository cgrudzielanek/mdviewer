import AppKit
import WebKit

/// Read-only access to folders the user chose. The sandbox only grants the one file that was opened, so relative
/// images and links need an explicit folder grant. Grants are remembered as security-scoped bookmarks.
@MainActor
final class FolderAccess {
    static let shared = FolderAccess()
    private let key = "folderBookmarks"
    private var started: Set<String> = []

    /// One spelling per location (/tmp vs /private/tmp, symlinked folders) so prefix checks agree.
    static func canonical(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }

    private var bookmarks: [String: Data] {
        get { UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// The most specific previously granted folder that contains `file`, with access started.
    func root(covering file: URL) -> URL? {
        let path = Self.canonical(file)
        let candidates = bookmarks.keys
            .filter { path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
            .sorted { $0.count > $1.count }
        for candidate in candidates { if let url = resolve(candidate) { return url } }
        return nil
    }

    private func resolve(_ path: String) -> URL? {
        guard let data = bookmarks[path] else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else {
            forget(path)        // folder moved or deleted
            return nil
        }
        if !started.contains(path), url.startAccessingSecurityScopedResource() { started.insert(path) }   // retry if it failed
        if stale { store(url) }
        return url
    }

    private func store(_ url: URL) {
        guard let data = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                               includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        var all = bookmarks
        all[Self.canonical(url)] = data
        bookmarks = all
    }

    private func forget(_ path: String) {
        var all = bookmarks
        all[path] = nil
        bookmarks = all
    }

    /// Asks the user to pick a folder (starting near `file`) and remembers the grant.
    func requestGrant(near file: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = file?.deletingLastPathComponent()
        panel.prompt = "Allow Access"
        panel.message = "Choose a folder. MDViewer gets read-only access to it and its subfolders so relative "
            + "images and links in your documents work."
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        store(url)
        started.insert(Self.canonical(url))
        _ = url.startAccessingSecurityScopedResource()
        return url
    }
}

/// Serves images for relative paths in a document: mdvlocal://doc/?p=<relative path>.
/// The path travels in a query item because URL parsing would collapse "..". Requests are confined to the granted
/// folder (after resolving symlinks) and to image types, so a document can read nothing else.
final class LocalFileSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "mdvlocal"
    weak var model: DocumentModel?

    static let imageTypes: [String: String] = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
        "webp": "image/webp", "svg": "image/svg+xml", "bmp": "image/bmp", "ico": "image/x-icon",
    ]
    static let maxBytes = 30 * 1024 * 1024

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        MainActor.assumeIsolated {
            guard let url = task.request.url,
                  let relative = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                      .queryItems?.first(where: { $0.name == "p" })?.value,
                  !relative.isEmpty, !relative.contains("\0"), !relative.hasPrefix("/") else {
                return task.didFailWithError(URLError(.badURL))
            }
            guard let context = model?.localContext else {
                model?.noteLocalAccessDenied()
                return task.didFailWithError(URLError(.noPermissionsToReadFile))
            }
            let file = context.docDir.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
            let rootPath = context.root.standardizedFileURL.resolvingSymlinksInPath().path
            let boundary = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            guard file.path.hasPrefix(boundary),
                  let mime = Self.imageTypes[file.pathExtension.lowercased()],
                  let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.maxBytes,
                  let data = try? Data(contentsOf: file) else {
                return task.didFailWithError(URLError(.fileDoesNotExist))
            }
            let headers = ["Content-Type": mime, "Content-Length": String(data.count),
                           "X-Content-Type-Options": "nosniff", "Cache-Control": "no-store"]
            task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
            task.didReceive(data)
            task.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

struct FileNode: Identifiable, Hashable {
    let url: URL
    let name: String
    let isDirectory: Bool
    var children: [FileNode]?
    var id: URL { url }
}

/// Builds the Files sidebar: Markdown files only, folders without any are pruned. Capped so a huge tree can't hang.
enum FolderScanner {
    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    static let skipped: Set<String> = ["node_modules", "build", "dist", "target", "Pods", "DerivedData", "vendor"]

    nonisolated static func scan(_ root: URL, maxDepth: Int = 8, limit: Int = 4000) -> [FileNode] {
        var visited = 0
        return list(root, depth: 0, maxDepth: maxDepth, limit: limit, visited: &visited)
    }

    private nonisolated static func list(_ dir: URL, depth: Int, maxDepth: Int, limit: Int,
                                         visited: inout Int) -> [FileNode] {
        guard depth <= maxDepth, visited < limit,
              let entries = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]) else { return [] }
        var nodes: [FileNode] = []
        for entry in entries.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            visited += 1
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true { continue }          // no loops, no escaping the folder
            if values?.isDirectory == true {
                if skipped.contains(entry.lastPathComponent) { continue }
                let kids = list(entry, depth: depth + 1, maxDepth: maxDepth, limit: limit, visited: &visited)
                if !kids.isEmpty {
                    nodes.append(FileNode(url: entry, name: entry.lastPathComponent, isDirectory: true, children: kids))
                }
            } else if markdownExtensions.contains(entry.pathExtension.lowercased()) {
                nodes.append(FileNode(url: entry, name: entry.lastPathComponent, isDirectory: false, children: nil))
            }
        }
        // folders first
        return nodes.filter { $0.isDirectory } + nodes.filter { !$0.isDirectory }
    }
}
