import SwiftUI
import WebKit
import UniformTypeIdentifiers

struct ContentView: View {
    @Binding var url: URL?
    @StateObject private var model = DocumentModel()
    @ObservedObject private var appearance = AppearanceSettings.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 180, ideal: 240, max: 420)
        } detail: {
            ZStack {
                WebContainer(model: model)
                if model.url == nil || model.errorMessage != nil { placeholder }
                if model.dropTargeted {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 3).padding(6)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if model.needsFolderAccess { AccessBanner(model: model) }
                    if model.fileMissing {
                        Label("This file was deleted or moved. Showing the last version; it reloads if the file returns.",
                              systemImage: "exclamationmark.triangle")
                            .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8).background(.bar)
                    }
                    if model.showFind { FindBar(model: model) }
                }
            }
        }
        .navigationTitle(url?.lastPathComponent ?? "MDViewer")
        .toolbar {
            ToolbarItemGroup {
                Button { model.beginFind() } label: { Label("Find", systemImage: "magnifyingglass") }
                    .disabled(model.url == nil)
                Button { model.exportPDF() } label: { Label("Export PDF", systemImage: "arrow.down.doc") }
                    .disabled(model.url == nil)
                Menu {
                    Picker("Appearance", selection: $appearance.mode) {
                        ForEach(AppearanceSettings.Mode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: { Label("Appearance", systemImage: "circle.lefthalf.filled") }
                .help("Appearance: System, Light or Dark")
            }
        }
        .focusedSceneObject(model)
        .background(WindowTabbing())
        .onOpenURL { OpenRouter.shared.open($0) }
        .onDrop(of: [UTType.fileURL], isTargeted: $model.dropTargeted, perform: handleDrop)
        .onAppear {
            model.webView.onDropFiles = { urls in
                // A blank window takes the first file; otherwise every dropped file opens as a new tab.
                var rest = urls[...]
                if url == nil, let first = rest.popFirst() { url = first }
                rest.forEach { OpenRouter.shared.open($0) }
            }
            model.webView.onDropTarget = { [weak model] in model?.dropTargeted = $0 }
            let router = OpenRouter.shared
            router.register { openWindow(value: $0) }
            if let url {
                model.open(url)
                router.documentWindowAppeared()
            } else {
                router.setEmptySlot(model.slotID, fill: { url = $0; model.reveal() }, close: { if let window = model.webView.window { window.close() } else { dismiss() } }, isSelected: {
                    // SwiftUI creates an extra blank window at launch that is never shown. Only a window that is
                    // actually ordered in, and is the front tab, counts as the one to fill. (isVisible stays true
                    // when another app's window covers it, unlike occlusionState.)
                    guard let window = model.webView.window else { return false }
                    return window.isVisible && window.tabGroup?.selectedWindow === window
                })
                // Cold launch from Finder: a blank window can race the document window; close it if so.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    if url == nil, router.shouldDismissBlankAtLaunch { dismiss() }
                }
            }
            DispatchQueue.main.async { router.flushPending() }   // files that arrived before any window existed
        }
        .onChange(of: url) { _, new in
            guard let new else { return }
            OpenRouter.shared.setEmptySlot(model.slotID)
            model.open(new)
        }
        .onDisappear { OpenRouter.shared.setEmptySlot(model.slotID) }
    }

    @ViewBuilder private var placeholder: some View {
        VStack(spacing: 10) {
            Image(systemName: model.errorMessage == nil ? "doc.text" : "exclamationmark.triangle")
                .font(.system(size: 40)).foregroundStyle(.secondary)
            Text(model.errorMessage ?? "Drop a Markdown file here")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Open…") { OpenRouter.shared.showOpenPanel() }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for p in providers where p.hasItemConformingToTypeIdentifier("public.file-url") {
            accepted = true
            p.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
                guard let data = item as? Data,
                      let u = URL(dataRepresentation: data, relativeTo: nil),
                      OpenRouter.markdownExtensions.contains(u.pathExtension.lowercased()) else { return }
                Task { @MainActor in
                    // a drop replaces this window's document if it is blank, otherwise opens a new tab
                    if self.url == nil { self.url = u } else { OpenRouter.shared.open(u) }
                }
            }
        }
        return accepted
    }
}

struct WebContainer: NSViewRepresentable {
    let model: DocumentModel
    func makeNSView(context: Context) -> WKWebView { model.webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct SidebarView: View {
    @ObservedObject var model: DocumentModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Sidebar", selection: $model.sidebarTab) {
                ForEach(DocumentModel.SidebarTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)
            switch model.sidebarTab {
            case .contents: TOCList(model: model)
            case .files: FilesList(model: model)
            }
        }
    }
}

struct FilesList: View {
    @ObservedObject var model: DocumentModel

    var body: some View {
        if let root = model.folderRoot {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text(root.lastPathComponent).font(.callout.weight(.medium)).lineLimit(1)
                    Spacer()
                    Button("Change…") { model.grantFolderAccess(showFiles: true) }
                        .buttonStyle(.link).font(.caption)
                }
                .padding(.horizontal, 10).padding(.bottom, 6)
                if model.tree.isEmpty {
                    Text("No Markdown files").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(model.tree, children: \.children) { node in
                        if node.isDirectory {
                            Label(node.name, systemImage: "folder").lineLimit(1)
                        } else {
                            Button { OpenRouter.shared.open(node.url) } label: {
                                Label(node.name, systemImage: "doc.text")
                                    .fontWeight(node.url == model.url ? .semibold : .regular)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "folder.badge.questionmark").font(.system(size: 32)).foregroundStyle(.secondary)
                Text("Allow read-only access to a folder to browse its Markdown files and show relative images and links.")
                    .font(.callout).multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("Choose Folder…") { model.grantFolderAccess(showFiles: true) }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct AccessBanner: View {
    @ObservedObject var model: DocumentModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled")
            Text("This document has local images or links. Allow read-only access to its folder to show them.")
                .font(.callout)
            Spacer()
            Button("Allow Folder Access…") { model.grantFolderAccess() }
            Button("Not Now") { model.dismissAccessBanner() }
        }
        .padding(8)
        .background(.bar)
    }
}

struct TOCList: View {
    @ObservedObject var model: DocumentModel
    var body: some View {
        if model.toc.isEmpty {
            Text("No headings").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(model.toc) { item in
                Button { model.scrollTo(item) } label: {
                    Text(item.text)
                        .font(item.level <= 2 ? .body.weight(.medium) : .callout)
                        .lineLimit(2)
                        .padding(.leading, CGFloat(max(item.level - 1, 0)) * 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct FindBar: View {
    @ObservedObject var model: DocumentModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("Find in page", text: $model.findText)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 300)
                .focused($focused)
                .onSubmit { model.find(forward: true) }
                .onChange(of: model.findText) { _, _ in model.find(forward: true) }
            Button { model.find(forward: false) } label: { Image(systemName: "chevron.up") }
            Button { model.find(forward: true) } label: { Image(systemName: "chevron.down") }
            if model.findMissed { Text("Not found").foregroundStyle(.red).font(.callout) }
            Spacer()
            Button("Done") { model.closeFind() }
        }
        .padding(8)
        .background(.bar)
        .onAppear { focused = true }
        .onChange(of: model.findFocusTick) { _, _ in focused = true }
        .onExitCommand { model.closeFind() }
    }
}



/// Opts the hosting window into native macOS tabbing so documents opened later join this window as tabs
/// (Window > Merge All Windows, drag a tab out, Ctrl-Tab to switch all come from AppKit).
struct WindowTabbing: NSViewRepresentable {
    final class Anchor: NSView {
        private var tokens: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
            guard let window else { return }
            window.tabbingMode = .preferred
            window.tabbingIdentifier = "MDViewerDocument"

            // macOS hides the tab bar (and its + button) whenever a window has a single tab. Keep it showing so the
            // document name and + are always in the same place. Re-check when tabs open or close; View > Hide Tab Bar
            // still works while there are several tabs.
            let nc = NotificationCenter.default
            let recheck: (Notification) -> Void = { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self?.showLoneTabBar() }
            }
            tokens = [nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main, using: recheck),
                      nc.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main, using: recheck)]
            for delay in [0.0, 0.5, 1.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.showLoneTabBar() }
            }
        }

        private func showLoneTabBar() {
            guard let window, window.isVisible, let group = window.tabGroup,
                  group.windows.count == 1, !group.isTabBarVisible else { return }
            window.toggleTabBar(nil)
        }

        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }
    func makeNSView(context: Context) -> NSView { Anchor() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
