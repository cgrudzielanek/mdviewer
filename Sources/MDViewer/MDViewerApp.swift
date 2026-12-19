import SwiftUI
import UniformTypeIdentifiers

/// Routes "open this file" requests (Finder, File > Open, drops) to a window.
@MainActor
final class OpenRouter {
    static let shared = OpenRouter()
    private var openWindow: ((URL) -> Void)?
    private var emptySlots: [UUID: (fill: (URL) -> Void, close: () -> Void, isSelected: () -> Bool)] = [:]

    func register(openWindow: @escaping (URL) -> Void) {
        self.openWindow = openWindow
    }
    /// Blank windows register here so a file open can reuse (or replace) them.
    func setEmptySlot(_ id: UUID, fill: ((URL) -> Void)? = nil, close: (() -> Void)? = nil,
                      isSelected: @escaping () -> Bool = { false }) {
        if let fill, let close { emptySlots[id] = (fill, close, isSelected) } else { emptySlots[id] = nil }
        // A cold launch can produce more than one blank window. Once it settles, keep a single one.
        if fill != nil, inLaunchWindow, !blankCleanupScheduled {
            blankCleanupScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.collapseBlanks() }
        }
    }

    private var blankCleanupScheduled = false
    private func collapseBlanks() {
        guard emptySlots.count > 1 else { return }
        let keep = emptySlots.first(where: { $0.value.isSelected() })?.key ?? emptySlots.keys.first
        for (id, slot) in emptySlots where id != keep { slot.close() }
        emptySlots = emptySlots.filter { $0.key == keep }
    }
    /// A document window opened by other means (cold launch from Finder): drop blank windows.
    func documentWindowAppeared() { if inLaunchWindow { emptySlots.values.forEach { $0.close() } } }

    /// The blank-window cleanup is for cold launches only; a Cmd+T tab made later is intentional and must stay.
    private let launchedAt = Date()
    private var inLaunchWindow: Bool { Date().timeIntervalSince(launchedAt) < 4 }
    var shouldDismissBlankAtLaunch: Bool {
        inLaunchWindow && (lastOpen.map { Date().timeIntervalSince($0.at) < 3 } ?? false)
    }
    private func key(_ url: URL) -> String { FolderAccess.canonical(url) }   // symlinked paths are the same file

    private var lastOpen: (url: URL, at: Date)?
    private var pendingURLs: [URL] = []

    private struct WeakDoc { weak var model: DocumentModel? }
    private var documents: [String: WeakDoc] = [:]

    /// Each window reports the file it shows, so opening the same file again switches to its tab.
    func track(_ model: DocumentModel, url: URL) {
        documents = documents.filter { $0.value.model != nil && $0.value.model !== model }
        documents[key(url)] = WeakDoc(model: model)
        RecentFiles.shared.note(url)
    }

    /// Called once the first window is registered; opens whatever arrived before it.
    func flushPending() {
        let urls = pendingURLs
        pendingURLs = []
        urls.forEach { open($0) }
    }

    private var anchors: [String: String] = [:]
    func takeAnchor(for url: URL) -> String? { anchors.removeValue(forKey: key(url)) }

    func open(_ url: URL, anchor: String? = nil) {
        guard url.isFileURL else { return }
        if let anchor, !anchor.isEmpty { anchors[key(url)] = anchor }
        // Cold launch: no window has registered yet. Hold the file until one has.
        if openWindow == nil { pendingURLs.append(url); return }
        // SwiftUI may deliver one Finder open event to several windows; handle it once.
        // (A link click carries an anchor and is deliberate, so only anchor-less repeats are filtered.)
        if anchor == nil, let last = lastOpen, last.url == url, Date().timeIntervalSince(last.at) < 0.5 { return }
        lastOpen = (url, Date())
        if let existing = documents[key(url)]?.model {
            existing.reveal()
            if let anchor = takeAnchor(for: url) { existing.scrollToAnchor(anchor) }
            return
        }
        // Reuse a blank tab, preferring the one in front. Claim it now, or the next file in a batch refills it.
        if let id = emptySlots.first(where: { $0.value.isSelected() })?.key ?? emptySlots.keys.first,
           let slot = emptySlots.removeValue(forKey: id) {
            slot.fill(url)
            if inLaunchWindow {                         // cold launch: leftover blanks are clutter. Later, a blank
                let extras = Array(emptySlots.values)   // tab from Cmd+T is intentional and stays.
                emptySlots.removeAll()
                extras.forEach { $0.close() }
            }
        } else {
            openWindow?(url)
        }
    }

    /// Cmd+T: a blank tab in the current window. A later open (Cmd+O, a drop, Finder) fills it.
    func newTab() {
        // If nothing in the responder chain handles it, fall back to the open panel.
        if !NSApp.sendAction(#selector(NSResponder.newWindowForTab(_:)), to: nil, from: nil) { showOpenPanel() }
    }

    /// Cmd+1...8 pick that tab, Cmd+9 the last one.
    func selectTab(_ number: Int) {
        guard let group = NSApp.keyWindow?.tabGroup, !group.windows.isEmpty else { return }
        let index = number >= 9 ? group.windows.count - 1 : number - 1
        guard group.windows.indices.contains(index) else { return }
        group.selectedWindow = group.windows[index]
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = Self.markdownTypes
        if panel.runModal() == .OK { panel.urls.forEach { open($0) } }
    }

    nonisolated static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "txt"]
    static let markdownTypes: [UTType] =
        (["md", "markdown", "mdown", "mkd"].compactMap { UTType(filenameExtension: $0) }) + [.plainText]
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { AppearanceSettings.shared.apply() }
    }

    /// SwiftUI's .onOpenURL only delivers the first file when Finder opens several at once; this gets them all.
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in urls.forEach { OpenRouter.shared.open($0) } }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct MDViewerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        // Restored windows would reopen file URLs the sandbox no longer grants access to.
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": false])
    }

    var body: some Scene {
        WindowGroup("MDViewer", for: URL.self) { $url in
            ContentView(url: $url)
        }
        .defaultSize(width: 1000, height: 760)
        .commands { AppCommands() }

        Settings { SettingsView() }
    }
}

struct AppCommands: Commands {
    @FocusedObject private var model: DocumentModel?
    @ObservedObject private var recents = RecentFiles.shared
    @ObservedObject private var appearance = AppearanceSettings.shared

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Tab") { OpenRouter.shared.newTab() }
                .keyboardShortcut("t")
            Button("Open…") { OpenRouter.shared.showOpenPanel() }
                .keyboardShortcut("o")
            Button("Open Folder…") { model?.grantFolderAccess(showFiles: true) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(model == nil)
            Menu("Open Recent") {
                ForEach(recents.urls, id: \.self) { url in
                    Button(url.lastPathComponent) { OpenRouter.shared.open(url) }
                }
                Divider()
                Button("Clear Menu") { recents.clear() }.disabled(recents.urls.isEmpty)
            }
        }
        CommandGroup(replacing: .printItem) {
            Button("Export as PDF…") { model?.exportPDF() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(model?.url == nil)
            Button("Print…") { model?.exportPDF() }
                .keyboardShortcut("p")
                .disabled(model?.url == nil)
        }
        CommandGroup(after: .toolbar) {
            Divider()
            Menu("Appearance") {
                Picker("Appearance", selection: $appearance.mode) {
                    ForEach(AppearanceSettings.Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Button("Zoom In") { PageZoom.change(by: PageZoom.step) }
                .keyboardShortcut("=")
            Button("Zoom Out") { PageZoom.change(by: -PageZoom.step) }
                .keyboardShortcut("-")
            Button("Actual Size") { PageZoom.reset() }
                .keyboardShortcut("0")
        }
        CommandGroup(before: .windowList) {
            ForEach(1...9, id: \.self) { n in
                Button(n == 9 ? "Last Tab" : "Tab \(n)") { OpenRouter.shared.selectTab(n) }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")))
            }
            Divider()
        }
        CommandGroup(after: .textEditing) {
            Divider()
            Button("Find…") { model?.beginFind() }
                .keyboardShortcut("f").disabled(model?.url == nil)
            Button("Find Next") { model?.find(forward: true) }
                .keyboardShortcut("g").disabled(model?.url == nil)
            Button("Find Previous") { model?.find(forward: false) }
                .keyboardShortcut("g", modifiers: [.command, .shift]).disabled(model?.url == nil)
        }
    }
}


/// Open Recent list. NSDocumentController keeps the sandbox access for files it lists.
@MainActor
final class RecentFiles: ObservableObject {
    static let shared = RecentFiles()
    @Published private(set) var urls: [URL] = NSDocumentController.shared.recentDocumentURLs

    func note(_ url: URL) {
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        urls = NSDocumentController.shared.recentDocumentURLs
    }
    func clear() {
        NSDocumentController.shared.clearRecentDocuments(nil)
        urls = []
    }
}


/// Text size for every document, shared so all tabs match and it survives relaunch.
@MainActor
enum PageZoom {
    static let step = 0.1
    static let key = "pageZoom"
    static let changed = Notification.Name("MDViewerPageZoomChanged")

    static var level: Double {
        let v = UserDefaults.standard.double(forKey: key)
        return v == 0 ? 1 : min(max(v, 0.5), 3)
    }
    static func change(by delta: Double) { set(level + delta) }
    static func reset() { set(1) }
    private static func set(_ value: Double) {
        UserDefaults.standard.set((min(max(value, 0.5), 3) * 100).rounded() / 100, forKey: key)
        NotificationCenter.default.post(name: changed, object: nil)
    }
}


/// System / Light / Dark. Overriding NSApp.appearance restyles the window chrome and flips the web view's
/// prefers-color-scheme, so the page CSS and the syntax theme follow without any JS.
@MainActor
final class AppearanceSettings: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    static let shared = AppearanceSettings()
    private static let key = "appearanceMode"

    @Published var mode: Mode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.key)
            apply()
        }
    }

    private init() {
        mode = UserDefaults.standard.string(forKey: Self.key).flatMap(Mode.init(rawValue:)) ?? .system
    }

    func apply() {
        switch mode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}


/// App menu > Settings… (Cmd+,)
struct SettingsView: View {
    @ObservedObject private var appearance = AppearanceSettings.shared

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance.mode) {
                ForEach(AppearanceSettings.Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text("System follows your Mac's light or dark setting.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 360)
    }
}
