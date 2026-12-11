import AppKit
import Combine
import TidyCore

@MainActor
final class UninstallerModel: ObservableObject {
    enum Sort: String, CaseIterable, Identifiable {
        case name = "Name"
        case lastOpened = "Last Opened"

        var id: Self { self }
    }

    /// What the list on the left shows, as in AppCleaner. Switching it leaves the right side as it is.
    enum Kind: String, CaseIterable, Identifiable {
        case applications = "Applications"
        case widgets = "Widgets"
        case plugins = "Plugins"

        var id: Self { self }
    }

    /// One kind of plug-in and what's installed of it.
    struct PluginGroup: Identifiable, Sendable {
        let kind: PluginInventory.Kind
        let items: [InstalledApp]

        var id: String { kind.id }
    }

    enum Phase {
        case empty
        case scanning
        case results
        case removing
        case done(CleanResult, homebrew: String?)
    }

    @Published private(set) var apps: [InstalledApp] = []
    @Published private(set) var plugins: [PluginGroup] = []
    @Published private(set) var widgets: [InstalledApp] = []
    @Published var kind: Kind = .applications
    @Published private(set) var isLoadingApps = false
    @Published var search = ""
    @Published var sort: Sort = .name
    /// When each app was last opened, by app id; missing when there's no record.
    @Published private(set) var lastOpened: [String: Date] = [:]
    @Published var selection: InstalledApp? {
        didSet {
            guard selection != oldValue else { return }
            if let dropped, selection?.id != dropped.id { self.dropped = nil }
            notice = nil
            scanSelection()
        }
    }
    @Published private(set) var phase: Phase = .empty
    @Published private(set) var items: [ScanItem] = []
    @Published private(set) var isRunning = false
    @Published var errorMessage: String?
    /// An app or plug-in dragged in from somewhere the lists don't cover (the Desktop, a disk); it stays until you pick another.
    @Published private(set) var dropped: InstalledApp?
    /// Why an app dragged in was refused, shown on the screen instead of an alert.
    @Published var notice: String?
    /// Which apps Homebrew installed, read in the background when the list loads.
    @Published private(set) var homebrew = HomebrewCasks()
    private var homebrewTask: Task<Void, Never>?
    private var askedHomebrew = false
    private var listedPaths: Set<String> = []

    let store: QuarantineStore
    let finder: LeftoverFinder
    private var installedBundleIDs: Set<String> = []
    private var loadTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private let watcher = FolderWatcher()

    init(store: QuarantineStore = QuarantineStore(root: QuarantineStore.defaultRoot), finder: LeftoverFinder = LeftoverFinder()) {
        self.store = store
        self.finder = finder
        // Whenever an app is added to or removed from Applications, the list follows.
        watcher.onChange = { [weak self] in self?.loadApps() }
    }

    /// Shows an app or plug-in dragged in from Finder as if you had picked it in the list, and the list it's
    /// in. Only its path is checked first, so one in Downloads is never opened.
    @discardableResult
    func open(dropped urls: [URL]) -> Bool {
        if case .removing = phase { return false }
        func removable(_ url: URL) -> Bool {
            let kind = url.pathExtension.lowercased()
            return url.isFileURL && (kind == "app" || PluginInventory.extensions.contains(kind))
        }
        guard let url = urls.first(where: removable) ?? urls.first else { return false }
        switch DroppedApp.check(url) {
        case .refused(let reason):
            notice = reason
            return false
        case .accepted(let path):
            notice = nil
            func same(_ item: InstalledApp) -> Bool { item.url.path.caseInsensitiveCompare(path.path) == .orderedSame }
            if let listed = apps.first(where: same) {
                show(listed, in: .applications)
            } else if let listed = plugins.flatMap(\.items).first(where: same) {
                show(listed, in: .plugins)
            } else if let listed = widgets.first(where: same) {
                show(listed, in: .widgets)
            } else if let item = InstalledApp(bundleURL: path) ?? InstalledApp(pluginURL: path) {
                dropped = item
                selection = item
            } else {
                notice = "Tidy can't read \(path.lastPathComponent)."
                return false
            }
            return true
        }
    }

    private func show(_ item: InstalledApp, in list: Kind) {
        dropped = nil
        kind = list
        selection = item
    }

    /// The Homebrew cask behind the selected app, if Homebrew installed it. Plug-ins are never matched to one.
    var homebrewCask: String? {
        selection.flatMap { $0.isApp ? homebrew.token(for: $0.url) : nil }
    }

    /// The apps in your own Applications folder, as AppCleaner's User Applications.
    var userApps: [InstalledApp] { ordered(matching(apps.filter(isUserApp))) }

    /// The apps in the Applications folder all users share. Apple's own aren't listed at all.
    var systemApps: [InstalledApp] { ordered(matching(apps.filter { !isUserApp($0) })) }

    var filteredPlugins: [PluginGroup] {
        plugins.map { PluginGroup(kind: $0.kind, items: matching($0.items)) }.filter { !$0.items.isEmpty }
    }

    var filteredWidgets: [InstalledApp] { matching(widgets) }

    private let userApplications = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path + "/"

    private func isUserApp(_ app: InstalledApp) -> Bool {
        app.url.path.hasPrefix(userApplications)
    }

    private func matching(_ items: [InstalledApp]) -> [InstalledApp] {
        search.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    private func ordered(_ shown: [InstalledApp]) -> [InstalledApp] {
        guard sort == .lastOpened else { return shown }
        // Longest unused first, and apps never opened before all of them.
        return shown.sorted { a, b in
            let first = lastOpened[a.id] ?? .distantPast, second = lastOpened[b.id] ?? .distantPast
            return first != second ? first < second : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    func usageText(_ app: InstalledApp) -> String {
        AppUsage.text(lastOpened: lastOpened[app.id], now: Date())
    }

    func isUnused(_ app: InstalledApp) -> Bool {
        AppUsage.isUnused(lastOpened: lastOpened[app.id], now: Date())
    }

    var selectedItems: [ScanItem] { items.filter(\.isSelected) }

    func loadApps() {
        loadTask?.cancel()
        isLoadingApps = true
        loadTask = Task {
            let (apps, plugins, widgets, ids, usage) = await Task.detached {
                () -> ([InstalledApp], [PluginGroup], [InstalledApp], Set<String>, [String: Date]) in
                let apps = AppInventory.apps(in: AppInventory.defaultFolders())
                let system = AppInventory.apps(in: AppInventory.systemFolders)
                let plugins = PluginInventory.plugins.map { PluginGroup(kind: $0, items: PluginInventory.items(of: $0)) }
                let widgets = PluginInventory.items(of: PluginInventory.widgets)
                var usage: [String: Date] = [:]
                for app in apps {
                    usage[app.id] = AppUsage.lastOpened(app.url)
                }
                let ids = (apps + system + plugins.flatMap(\.items) + widgets).map(\.bundleID).filter { !$0.isEmpty }
                return (apps, plugins, widgets, Set(ids), usage)
            }.value
            guard !Task.isCancelled else { return }
            self.apps = apps
            self.plugins = plugins
            self.widgets = widgets
            self.installedBundleIDs = ids
            self.lastOpened = usage
            let everything = apps + plugins.flatMap(\.items) + widgets
            if let selection = self.selection,
               let refreshedSelection = everything.first(where: { $0.id == selection.id }) {
                self.selection = refreshedSelection
            } else if case .done = self.phase {
                // The result of a removal stays on screen, with its Undo, until you click Done.
            } else if let selection = self.selection, selection.id == self.dropped?.id {
                // Dragged in from outside the app folders: stays until you pick something else.
            } else if self.selection != nil {
                self.selection = nil
            }
            self.isLoadingApps = false
            watcher.watch(AppInventory.foldersHoldingApps(AppInventory.defaultFolders()) + PluginInventory.folders())
            // Homebrew is asked once, and again only when the apps change.
            let paths = Set(apps.map(\.url.path))
            if !self.askedHomebrew || paths != self.listedPaths { self.refreshHomebrew() }
            self.listedPaths = paths
        }
    }

    /// Reads which apps Homebrew installed. It runs on its own, so a slow or busy Homebrew never holds up the list.
    private func refreshHomebrew() {
        guard Homebrew.executable != nil else { return }
        homebrewTask?.cancel()
        homebrewTask = Task {
            // Homebrew busy with an update answers nothing; the last answer stays.
            guard let answer = await HomebrewCasks.installed(), !Task.isCancelled else { return }
            homebrew = answer
            askedHomebrew = true
        }
    }

    private func makeScanner(for app: InstalledApp) -> UninstallScanner {
        UninstallScanner(app: app, finder: finder, systemFinder: .system, packages: .system, installedBundleIDs: installedBundleIDs)
    }

    func scanSelection() {
        scanTask?.cancel()
        items = []
        guard let selection else {
            phase = .empty
            return
        }
        phase = .scanning
        refreshRunning()
        let scanner = makeScanner(for: selection)
        scanTask = Task {
            do {
                let found = try await scanner.scan { _ in }
                items = Self.ticked(found)
                phase = .results
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
                phase = .empty
            }
        }
    }

    /// Removing an app takes everything found, except other apps that came with the same installer.
    private static func ticked(_ found: [ScanItem]) -> [ScanItem] {
        found.map { item in
            var item = item
            item.isSelected = item.category != "Apps from the same installer"
            return item
        }
    }

    /// Clears the screen again, leaving the app alone.
    func close() {
        selection = nil
    }

    func refreshRunning() {
        guard let app = selection else {
            isRunning = false
            return
        }
        isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
    }

    func quitSelectedApp() {
        guard let app = selection else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).forEach { $0.terminate() }
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            refreshRunning()
        }
    }

    func remove(_ chosen: [ScanItem]) {
        guard let selection else { return }
        let safePaths = makeScanner(for: selection).safePaths
        let cask = homebrewCask
        phase = .removing
        scanTask = Task {
            do {
                let result = try await AdminAwareCleaner.forApp(store: store, safePaths: safePaths).clean(chosen, dryRun: false)
                dropRemoved()
                // Once the app is out of Applications, Homebrew is told so, or it keeps listing and updating it.
                var brewNote: String?
                if let cask {
                    if FileManager.default.fileExists(atPath: selection.url.path) {
                        brewNote = "The app wasn't moved, so Homebrew still lists \(cask)."
                    } else if HomebrewCasks.isInstalled(cask) {
                        do {
                            try await HomebrewCasks.uninstall(cask)
                            brewNote = "Homebrew no longer lists \(cask)."
                        } catch {
                            brewNote = "Homebrew still lists \(cask): \(error.localizedDescription)\nTo finish, run this in Terminal: "
                                + HomebrewCasks.terminalCommand(cask)
                        }
                    }
                }
                phase = .done(result, homebrew: brewNote)
            } catch {
                errorMessage = error.localizedDescription
                phase = .results
            }
        }
    }

    /// Takes what was just moved out of the lists, before they're read again.
    private func dropRemoved() {
        func exists(_ item: InstalledApp) -> Bool { FileManager.default.fileExists(atPath: item.url.path) }
        apps = apps.filter(exists)
        plugins = plugins.map { PluginGroup(kind: $0.kind, items: $0.items.filter(exists)) }
        widgets = widgets.filter(exists)
    }

    func undo(_ batch: QuarantineBatch) {
        let cleaner = AdminAwareCleaner.forApp(store: store, safePaths: SafePaths(allowedRoots: []))
        Task {
            do {
                _ = try await cleaner.undo(batchID: batch.id)
            } catch {
                errorMessage = error.localizedDescription
            }
            loadApps()
            scanSelection()
        }
    }

    func finish() {
        selection = nil
    }
}

/// Calls `onChange` shortly after anything is added to, removed from or renamed in the folders it watches.
@MainActor
final class FolderWatcher {
    var onChange: (() -> Void)?
    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var pending: DispatchWorkItem?

    /// Watches exactly these folders from now on.
    func watch(_ folders: [URL]) {
        let paths = Set(folders.map(\.path))
        for (path, source) in sources where !paths.contains(path) {
            source.cancel()
            sources[path] = nil
        }
        for path in paths where sources[path] == nil {
            let descriptor = open(path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in
                Task { @MainActor in self?.changed() }
            }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            sources[path] = source
        }
    }

    /// Installers copy an app in many steps; wait until they've settled before reading the folder again.
    private func changed() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onChange?() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    deinit {
        sources.values.forEach { $0.cancel() }
    }
}
