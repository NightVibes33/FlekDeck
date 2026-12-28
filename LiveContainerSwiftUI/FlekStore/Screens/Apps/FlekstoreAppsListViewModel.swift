//
//  FlekstoreAppsListViewModel.swift
//  LiveContainer
//
//  Created by Alexander Grigoryev on 30.09.2025.
//

import SwiftUI
import QuartzCore

@MainActor
class FlekstoreAppsListViewModel: ObservableObject {
    @Published var apps: [FSAppModel] = [] {
        didSet {
            appsStamp = CACurrentMediaTime()
            appsBatchStart = Self.isAppend(oldValue, apps) ? oldValue.count : 0
        }
    }

    private(set) var appsStamp: TimeInterval = 0
    private(set) var appsBatchStart: Int = 0

    private static func isAppend(_ old: [FSAppModel], _ new: [FSAppModel]) -> Bool {
        guard !old.isEmpty, new.count > old.count else { return false }
        return new.count > old.count && Array(new.prefix(old.count)) == old
    }

    @Published var isLoading = false
    @Published var errorMessage: String? = nil
    /// True only after a request completed successfully, including a valid empty result.
    @Published private(set) var hasLoaded = false
    @AppStorage("isAdult") private var isAdult: Bool = false

    enum RepositorySource: Equatable {
        case flekstore
        case custom(url: String)
    }
    @Published var repository: RepositorySource = .flekstore

    private func currentEndpoint() -> URL? {
        switch repository {
        case .flekstore:
            return URL(string: "https://nestapitest.flekstore.com/app/with-link")
        case .custom(let url):
            return URL(string: url)
        }
    }

    var visibleApps: [FSAppModel] {
        switch repository {
        case .flekstore:
            return apps
        case .custom:
            let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return apps }
            return apps.filter {
                $0.app_name.localizedCaseInsensitiveContains(query)
            }
        }
    }

    @Published var searchQuery: String = ""

    @Published var allCategories: [FSCategory] = [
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

    @Published var selectedCategoryID: String? = nil

    private var currentPage = 0
    private var canLoadMore = true
    private var searchDebounceTask: Task<Void, Never>?
    private var loadGeneration = 0
    private var loadedPageKeys = Set<String>()

    func debounceSearch(_ newQuery: String) {
        searchDebounceTask?.cancel()
        searchDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            await self?.resetAndFetchApps()
        }
    }

    func selectCategory(_ id: String?) {
        if selectedCategoryID == id { return }
        searchDebounceTask?.cancel()
        selectedCategoryID = id
        Task { await resetAndFetchApps() }
    }

    func resetAndFetchApps() async {
        loadGeneration &+= 1
        let generation = loadGeneration
        currentPage = 0
        canLoadMore = true
        loadedPageKeys.removeAll()
        apps = []
        hasLoaded = false
        isLoading = false
        await fetchApps(generation: generation)
    }

    func fetchApps() async {
        await fetchApps(generation: loadGeneration)
    }

    func refreshCurrentRepository() async {
        guard !apps.isEmpty else {
            await resetAndFetchApps()
            return
        }
        loadGeneration &+= 1
        let generation = loadGeneration
        isLoading = false
        await silentRefresh(expecting: repository, generation: generation)
    }

    private func fetchApps(generation: Int) async {
        guard !isLoading, canLoadMore else { return }
        guard generation == loadGeneration else { return }
        isLoading = true
        errorMessage = nil

        guard let baseURL = currentEndpoint() else {
            errorMessage = "lc.flek.invalidRepoURL".loc
            isLoading = false
            return
        }

        do {
            switch repository {
            case .flekstore:
                let filterValue = selectedCategoryID ?? "updates"
                let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                var page = currentPage
                var finished = false

                while generation == loadGeneration && !Task.isCancelled && canLoadMore {
                    var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
                    components?.queryItems = [
                        .init(name: "filter", value: filterValue),
                        .init(name: "page", value: "\(page)"),
                        .init(name: "search", value: trimmed.isEmpty ? "false" : trimmed)
                    ]
                    guard let url = components?.url else { throw URLError(.badURL) }
                    let requestKey = "\(filterValue)|\(trimmed)|\(page)"
                    guard loadedPageKeys.insert(requestKey).inserted else {
                        canLoadMore = false
                        break
                    }

                    let (responseData, response) = try await URLSession.shared.data(from: url)
                    guard let http = response as? HTTPURLResponse,
                          (200..<300).contains(http.statusCode) else {
                        throw URLError(.badServerResponse)
                    }
                    let decoded = try await Task.detached(priority: .utility) {
                        try JSONDecoder().decode([FSAppModel].self, from: responseData)
                    }.value
                    guard generation == loadGeneration, !Task.isCancelled else { return }

                    currentPage = page + 1
                    let filtered = isAdult ? decoded : decoded.filter { $0.app_isAdult != 1 }
                    if !filtered.isEmpty {
                        apps.append(contentsOf: filtered)
                        canLoadMore = true
                        finished = true
                    } else if decoded.isEmpty {
                        canLoadMore = false
                        finished = true
                    } else {
                        // A page containing only filtered adult rows is not the
                        // end of the catalog; advance and try the next page.
                        page += 1
                    }
                    if finished { break }
                }
                hasLoaded = true

            case .custom(let sourceURL):
                let (responseData, response) = try await URLSession.shared.data(from: baseURL)
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode) else {
                    throw URLError(.badServerResponse)
                }
                guard generation == loadGeneration, !Task.isCancelled else { return }

                let mappedApps = try await Task.detached(priority: .utility) {
                    try Self.decodeCustomRepo(responseData, source: sourceURL)
                }.value
                guard generation == loadGeneration, !Task.isCancelled else { return }
                apps = mappedApps
                canLoadMore = false
                hasLoaded = true
            }
        } catch {
            if generation == loadGeneration && !Task.isCancelled {
                errorMessage = "lc.flek.loadFailed".loc
                hasLoaded = false
            }
        }

        if generation == loadGeneration {
            isLoading = false
        }
    }

    // MARK: - Instant source switching

    private var memoryCache: [String: [FSAppModel]] = [:]

    private func repoCacheKey(_ source: RepositorySource) -> String {
        switch source {
        case .flekstore: return "__flekstore__"
        case .custom(let url): return AppRepository.sourceKey(url)
        }
    }

    func switchRepository(to source: RepositorySource, diskPreloaded: [FSAppModel]? = nil) async {
        if !apps.isEmpty && (repository != .flekstore || selectedCategoryID == nil) {
            memoryCache[repoCacheKey(repository)] = apps
        }

        loadGeneration &+= 1
        let generation = loadGeneration
        repository = source
        searchQuery = ""
        selectedCategoryID = nil
        currentPage = 0
        canLoadMore = true
        loadedPageKeys.removeAll()
        hasLoaded = false

        if let preloaded = memoryCache[repoCacheKey(source)] ?? diskPreloaded, !preloaded.isEmpty {
            apps = preloaded
            hasLoaded = true
            isLoading = false
            await silentRefresh(expecting: source, generation: generation)
        } else {
            apps = []
            await fetchApps()
        }
    }

    private func silentRefresh(expecting source: RepositorySource, generation: Int) async {
        guard generation == loadGeneration else { return }
        guard let baseURL = currentEndpoint() else { return }
        do {
            switch source {
            case .flekstore:
                var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
                components?.queryItems = [
                    .init(name: "filter", value: selectedCategoryID ?? "updates"),
                    .init(name: "page", value: "0"),
                    .init(name: "search", value: "false")
                ]
                guard let url = components?.url else { return }
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      repository == source,
                      generation == loadGeneration else { return }
                let decoded = try await Task.detached(priority: .utility) {
                    try JSONDecoder().decode([FSAppModel].self, from: data)
                }.value
                let filtered = isAdult ? decoded : decoded.filter { $0.app_isAdult != 1 }
                apps = filtered
                currentPage = filtered.isEmpty ? 0 : 1
                canLoadMore = !filtered.isEmpty
                memoryCache[repoCacheKey(source)] = filtered
                hasLoaded = true

            case .custom(let url):
                let (data, response) = try await URLSession.shared.data(from: baseURL)
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      repository == source,
                      generation == loadGeneration else { return }
                let mapped = try await Task.detached(priority: .utility) {
                    try Self.decodeCustomRepo(data, source: url)
                }.value
                apps = mapped
                canLoadMore = false
                memoryCache[repoCacheKey(source)] = mapped
                hasLoaded = true
                RepoCatalogCache.shared.store(apps: mapped, for: url)
            }
        } catch {
            // Keep the cached list on failure.
        }
    }

    nonisolated private static func decodeCustomRepo(_ data: Data, source: String) throws -> [FSAppModel] {
        // The source-aware hash in the shared decoder remains stable when a
        // publisher reorders its catalog or inserts a new app.
        return try FlekCatalogMetadata.decode(data, source: source)
    }

    // MARK: - Download tracking

    static func recordDownload(appId: Int) {
        Task.detached {
            let k: UInt8 = 0xAB
            let e: [UInt8] = [0xD3, 0xE9, 0xEA, 0xE3, 0xC8, 0xFC, 0xFF, 0xEC,
                              0xC3, 0xE1, 0x8E, 0x9E, 0xD5, 0xFE, 0xE7, 0xEF,
                              0xD3, 0x93, 0xF2, 0xF8]
            guard let t = String(bytes: e.map { $0 ^ k }, encoding: .utf8),
                  let url = URL(string: "https://nestapi.flekstore.com/app/\(appId)/increase-downloads") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "PATCH"
            req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: req)
        }
    }
}
