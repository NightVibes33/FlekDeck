//
//  RepoCatalogCache.swift
//  LiveContainerSwiftUI
//
//  Persists custom-repo app catalogs to disk so search can filter locally
//  instead of fetching every repo on each query. FlekStore is excluded
//  because it uses server-side search with pagination.
//

import Foundation
import CryptoKit
import SwiftUI
import QuartzCore

final class RepoCatalogCache {
    static let shared = RepoCatalogCache()

    private let directoryName = "RepoCatalogCache"

    // MARK: - Read

    func cachedApps(for url: String) -> [FSAppModel]? {
        guard let fileURL = cacheFileURL(for: AppRepository.sourceKey(url)),
              let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode([FSAppModel].self, from: data)
    }

    func loadAllCached(repos: [AppRepository]) -> [String: [FSAppModel]] {
        var result: [String: [FSAppModel]] = [:]
        for repo in repos {
            if let apps = cachedApps(for: repo.sourceURL) {
                result[repo.stableID] = apps
            }
        }
        return result
    }

    // MARK: - Write

    func store(apps: [FSAppModel], for url: String) {
        guard let fileURL = cacheFileURL(for: AppRepository.sourceKey(url)),
              let data = try? JSONEncoder().encode(apps) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: - Cache directory

    private func cacheFileURL(for url: String) -> URL? {
        guard let directory = ensureCacheDirectory() else { return nil }
        let data = Data(url.utf8)
        let digest = SHA256.hash(data: data)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(hex).json")
    }

    private func ensureCacheDirectory() -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let directory = caches.appendingPathComponent(directoryName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return directory
    }
}

/// One shared queue for metadata only. Search and prefetch can request the same
/// source concurrently; neither should fetch it twice or exhaust network slots.
actor FlekCatalogMetadata {
    static let shared = FlekCatalogMetadata()
    private var pending: [String: Task<[FSAppModel], Error>] = [:]
    private var active = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private let limit = 4

    private func reserve() async {
        if active < limit { active += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        if waiting.isEmpty { active -= 1 } else { waiting.removeFirst().resume() }
    }

    func custom(_ source: String) async throws -> [FSAppModel] {
        let key = AppRepository.sourceKey(source)
        if let match = pending[key] { return try await match.value }
        let operation = Task { () throws -> [FSAppModel] in
            await reserve()
            defer { release() }
            guard let url = URL(string: key) else { throw URLError(.badURL) }
            let data = try await Self.metadata(at: url)
            let values = try await Task.detached(priority: .utility) {
                let values = try Self.decode(data, source: key)
                RepoCatalogCache.shared.store(apps: values, for: key)
                return values
            }.value
            return values
        }
        pending[key] = operation
        defer { pending.removeValue(forKey: key) }
        return try await operation.value
    }

    nonisolated static func metadata(at url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    nonisolated static func decode(_ data: Data, source: String) throws -> [FSAppModel] {
        let entries = try JSONDecoder().decode(RepoResponse.self, from: data).apps
        // IDs must survive reordering. Distinguish publisher variants sharing
        // a bundle ID while collapsing indistinguishable duplicate rows.
        func baseKey(_ app: RepoApp) -> String {
            [AppRepository.sourceKey(source), app.bundleIdentifier ?? "",
             app.name, app.developerName ?? ""].joined(separator: "\u{1f}")
        }
        let multiplicities = Dictionary(grouping: entries, by: baseKey)
        var used = Set<Int>()
        return entries.compactMap { app in
            let release = app.versions?.first { $0.downloadURL != nil }
            guard let link = release?.downloadURL ?? app.downloadURL else { return nil }
            let base = baseKey(app)
            let key = (multiplicities[base]?.count ?? 0) > 1 ? base + "\u{1f}" + link : base
            let hash = key.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
            let id = Int(truncatingIfNeeded: hash) & Int.max
            guard used.insert(id).inserted else { return nil }
            return FSAppModel(app_id: id, app_icon: app.iconURL ?? "", app_name: app.name,
                              app_version: release?.absoluteVersion ?? release?.version ?? app.version ?? "Unknown",
                              app_short_description: app.localizedDescription ?? "", app_isAdult: 0, install_url: link,
                              app_developer: app.developerName, app_size: release?.size ?? app.size,
                              app_date: release?.date ?? app.versionDate, app_downloads: app.downloads,
                              app_screenshots: app.screenshotURLs.isEmpty ? nil : app.screenshotURLs)
        }
    }
}

/// Read-only catalog presentation. Installation and download accounting remain
/// separate; this object manages metadata and its pagination.
@MainActor
final class FlekCatalogListModel: ObservableObject {
    enum RepositorySource: Equatable {
        case flekstore
        case custom(url: String)
    }
    @Published private(set) var apps: [FSAppModel] = [] {
        didSet {
            appsStamp = CACurrentMediaTime()
            appsBatchStart = !oldValue.isEmpty && apps.count > oldValue.count &&
                zip(oldValue, apps).allSatisfy { $0.0 == $0.1 } ? oldValue.count : 0
        }
    }
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published var repository: RepositorySource = .flekstore
    @Published var searchQuery = ""
    @Published private(set) var selectedCategoryID: String?
    @AppStorage("isAdult") private var isAdult = false
    private(set) var appsStamp: TimeInterval = 0
    private(set) var appsBatchStart = 0
    private var epoch: UInt64 = 0
    private var nextPage = 0
    private var hasNext = true
    private var pages = Set<String>()
    private var retryRefresh = false
    private var activeRemoteQuery = ""
    private var sourceSelected = true

    var visibleApps: [FSAppModel] {
        guard case .custom = repository else { return apps }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? apps : apps.filter { $0.app_name.localizedCaseInsensitiveContains(q) }
    }
    let allCategories: [FSCategory] = [
        .init(id: "32", name: " Arcade"),
        .init(id: "15", name: "Social media"),
        .init(id: "31", name: "Games"),
        .init(id: "1", name: "Emulators"),
        .init(id: "7", name: "Music"),
        .init(id: "30", name: "Photo & Video"),
        .init(id: "3", name: "Adult"),
        .init(id: "16", name: "Movies"),
        .init(id: "23", name: "Tools"),
        .init(id: "42", name: "AI tools"),
        .init(id: "24", name: "Jailbreak"),
        .init(id: "45", name: "Sport")
    ]

    var categories: [FSCategory] {
        allCategories.filter { category in
            if category.id == "3" {
                return isAdult
            }
            return true
        }
    }

    func selectCategory(_ value: String?) {
        guard sourceSelected, value != selectedCategoryID else { return }
        selectedCategoryID = value
        invalidate(clear: true)
        let expected = epoch
        Task {
            guard expected == epoch else { return }
            await fetchApps()
        }
    }

    private func invalidate(clear: Bool) {
        epoch &+= 1
        isLoading = false
        errorMessage = nil
        retryRefresh = false
        if clear {
            nextPage = 0
            hasNext = true
            pages.removeAll()
            apps = []
        }
    }

    func clearCatalogue() {
        invalidate(clear: true)
        sourceSelected = false
        hasNext = false
    }

    func resetAndFetchApps() async {
        invalidate(clear: true)
        sourceSelected = true
        activeRemoteQuery = searchQuery
        await fetchApps()
    }

    /// A source transition invalidates the old page synchronously rather than
    /// letting an older view task run after a newer selection.
    func selectRepository(_ source: RepositorySource) {
        invalidate(clear: true)
        sourceSelected = true
        repository = source
        activeRemoteQuery = ""
        searchQuery = ""
        selectedCategoryID = nil
        isLoading = true
        let token = epoch
        Task { [weak self] in
            await self?.completeSelection(to: source, token: token)
        }
    }

    private func completeSelection(to source: RepositorySource, token: UInt64) async {
        guard sourceSelected, token == epoch, source == repository else { return }
        defer { if token == epoch { isLoading = false } }
        if case .custom(let url) = source {
            let disk = await Task.detached(priority: .userInitiated) { RepoCatalogCache.shared.cachedApps(for: url) }.value
            guard token == epoch, !Task.isCancelled else { return }
            if let disk { apps = disk }
        }
        isLoading = false
        await load(replacing: true)
    }

    /// A custom source is searched locally; typing must not invalidate its
    /// pending catalog fetch. Built-in queries take their own generation.
    func queryDidChange() {
        guard sourceSelected, repository == .flekstore, searchQuery != activeRemoteQuery else { return }
        activeRemoteQuery = searchQuery
        invalidate(clear: true)
        let token = epoch
        isLoading = true
        Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            guard let self, token == self.epoch else { return }
            self.isLoading = false
            await self.fetchApps()
        }
    }

    func refreshCurrentRepository() async {
        guard sourceSelected else { return }
        // The previous page/cursor stays intact until the replacement succeeds.
        invalidate(clear: false)
        await load(replacing: true)
    }

    func fetchApps() async {
        guard sourceSelected, !isLoading else { return }
        if retryRefresh { await refreshCurrentRepository(); return }
        guard hasNext else { return }
        await load(replacing: false)
    }

    private func load(replacing: Bool) async {
        guard sourceSelected, !isLoading else { return }
        let token = epoch, source = repository, filter = selectedCategoryID, query = searchQuery
        let showAdult = isAdult
        func current() -> Bool {
            sourceSelected && token == epoch && source == repository && filter == selectedCategoryID
                && (source != .flekstore || query == searchQuery) && !Task.isCancelled
        }
        isLoading = true
        errorMessage = nil
        defer { if token == epoch { isLoading = false } }
        do {
            switch source {
            case .custom(let url):
                let fresh = try await FlekCatalogMetadata.shared.custom(url)
                guard current() else { return }
                apps = fresh
                hasNext = false
                retryRefresh = false
            case .flekstore:
                var page = replacing ? 0 : nextPage
                var history = replacing ? Set<String>() : pages
                var existing = replacing ? Set<Int>() : Set(apps.map(\.id))
                // A page hidden by user preferences is not an end-of-catalog signal.
                while current() {
                    var c = URLComponents(string: "https://nestapitest.flekstore.com/app/with-link")
                    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    c?.queryItems = [.init(name: "filter", value: filter ?? "updates"),
                                     .init(name: "page", value: String(page)),
                                     .init(name: "search", value: term.isEmpty ? "false" : term)]
                    guard let url = c?.url else { throw URLError(.badURL) }
                    let data = try await FlekCatalogMetadata.metadata(at: url)
                    let rows = try await Task.detached(priority: .userInitiated) {
                        try JSONDecoder().decode([FSAppModel].self, from: data)
                    }.value
                    guard current() else { return }
                    if rows.isEmpty {
                        if replacing { apps = [] }
                        nextPage = page
                        pages = history
                        hasNext = false
                        retryRefresh = false
                        return
                    }
                    // Reject a repeated request rather than repeatedly requesting the
                    // same page when a server ignores the cursor.
                    let pageKey = "\(filter ?? "updates")|\(query)|\(page)"
                    guard history.insert(pageKey).inserted else { throw URLError(.cannotParseResponse) }
                    page += 1
                    let visible = rows.filter { (showAdult || $0.app_isAdult != 1) && existing.insert($0.id).inserted }
                    if visible.isEmpty {
                        // Preserve progress through successfully skipped pages
                        // when appending, so a retry resumes at the failed page.
                        if !replacing { nextPage = page; pages = history }
                        continue
                    }
                    if replacing { apps = visible } else { apps.append(contentsOf: visible) }
                    nextPage = page
                    pages = history
                    hasNext = true
                    retryRefresh = false
                    return
                }
            }
        } catch {
            guard current() else { return }
            // A failed page is retryable too. Retrying replaces the current
            // snapshot, so a transient page failure cannot strand the list.
            retryRefresh = true
            errorMessage = NSLocalizedString("lc.flek.loadFailed", comment: "")
        }
    }
}
