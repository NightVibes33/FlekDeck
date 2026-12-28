//
//  FlekSearchView.swift
//  LiveContainerSwiftUI
//
//  Springboard search. Presented as an overlay over the (dimmed, blurred) home
//  screen: results fill from the top and the search field sits in a bottom bar
//  just above the keyboard, matching the FlekSign design. Searches installed
//  apps; per-source (Installer) results are added with the Installer rework.
//

import SwiftUI
import Kingfisher
import QuartzCore

struct FlekSearchView: View {
    @Binding var isPresented: Bool
    let apps: [LCAppModel]
    let darkModeIcon: Bool
    var onSelect: (LCAppModel) -> Void
    /// Long-press menu for an installed result — the springboard's own app menu, so
    /// a result offers the same actions as an icon on the home screen.
    var contextMenu: (LCAppModel) -> AnyView = { _ in AnyView(EmptyView()) }
    var onInstallStoreApp: (FSAppModel) -> Void = { _ in }
    /// Opens a result's page in the installer, on the source it came from.
    var onOpenStoreApp: (FlekInstallerView.DetailRequest) -> Void = { _ in }
    var onOpenRepo: (String) -> Void = { _ in }

    @State private var query = ""
    @State private var debouncedQuery = ""
    @FocusState private var fieldFocused: Bool
    @State private var bottomBarHeight: CGFloat = 66   // measured at runtime; sensible fallback
    @StateObject private var repoSearch = MultiRepoSearchModel()
    @Environment(\.colorScheme) private var colorScheme

    private var results: [LCAppModel] {
        guard !debouncedQuery.isEmpty else { return [] }
        return apps.filter { app in
            (app.appInfo.displayName()?.localizedCaseInsensitiveContains(debouncedQuery) ?? false) ||
            (app.appInfo.bundleIdentifier()?.localizedCaseInsensitiveContains(debouncedQuery) ?? false)
        }
    }

    var body: some View {
        ZStack {
            ZStack(alignment: .bottom) {
                resultsArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                bottomBar
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                    .contentShape(Rectangle())
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: BottomBarHeightKey.self,
                                                   value: proxy.size.height)
                        }
                    )
            }
            .onPreferenceChange(BottomBarHeightKey.self) { bottomBarHeight = $0 }
        }
        .onAppear {
            fieldFocused = true
            repoSearch.setup()
        }
        .task { await MultiRepoSearchModel.prefetchAllRepos() }
        .onChange(of: query) { raw in
            debouncedQuery = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            repoSearch.queryChanged(raw)
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            repoSearch.setup()
        }
        .onDisappear { repoSearch.cancelSearch() }
    }

    @ViewBuilder
    private var resultsArea: some View {
        if debouncedQuery.isEmpty {
            Spacer()
        } else if results.isEmpty && repoSearch.sections.isEmpty && !repoSearch.isLoading {
            Spacer()
            VStack(spacing: 16) {
                Image(systemName: repoSearch.hadFailures ? "exclamationmark.triangle" : FlekSymbol.appGrid)
                    .font(.system(size: 65, weight: .thin))
                    .accessibilityHidden(true)
                    .foregroundStyle(Color.white.opacity(0.6))
                Text(repoSearch.hadFailures ? String(localized: "Some sources could not be searched") : "lc.flek.noResults".loc)
                    .font(.system(size: 20))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.white)
                if repoSearch.hadFailures { retrySearchButton }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, bottomBarHeight)
            Spacer()
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if !results.isEmpty {
                        section(title: "lc.flek.installed".loc) {
                            ForEach(results, id: \.self) { app in
                                FlekSearchResultRow(app: app,
                                                    darkModeIcon: darkModeIcon,
                                                    onSelect: { onSelect(app); close() },
                                                    menu: { contextMenu(app) })
                            }
                        }
                    }
                    ForEach(repoSearch.sections) { repoSection in
                        section(title: repoSection.name, iconUrl: repoSection.iconUrl, onOpen: {
                            onOpenRepo(repoSection.id)
                            close()
                        }) {
                            if repoSection.apps.isEmpty && repoSection.isLoading {
                                HStack { Spacer(); ProgressView(); Spacer() }
                                    .frame(height: 74)
                            } else {
                                ForEach(repoSection.apps) { app in
                                    FlekStoreSearchResultRow(
                                        app: app,
                                        onOpen: {
                                            onOpenStoreApp(.init(repoURL: repoSection.id,
                                                                 app: app,
                                                                 isFlekstore: repoSection.isFlekstore))
                                            close()
                                        },
                                        onInstall: {
                                            if repoSection.isFlekstore {
                                                FlekstoreAppsListViewModel.recordDownload(appId: app.app_id)
                                            }
                                            onInstallStoreApp(app)
                                            close()
                                        }
                                    )
                                }
                            }
                        }
                    }
                    if repoSearch.hadFailures && !repoSearch.isLoading {
                        VStack(spacing: 8) {
                            Text("Some sources could not be searched").foregroundStyle(Color.white.opacity(0.8))
                            retrySearchButton
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    if repoSearch.isLoading {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    }
                }
                .padding(.horizontal, 16)
                // No top bar/blur here (unlike the installer), so the list only
                // needs a small gap below the safe area rather than a large inset.
                .padding(.top, 8)
                // Clear the bottom search bar (measured at runtime) plus a
                // small gap, so the last result can scroll fully above it.
                .padding(.bottom, bottomBarHeight + 16)
            }
        }
    }

    private var retrySearchButton: some View {
        Button {
            repoSearch.searchNow(query)
        } label: {
            Text("lc.flek.retry".loc)
                .font(.headline)
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(.white)
    }

    @ViewBuilder
    private func section<Content: View>(title: String, iconUrl: String? = nil, onOpen: (() -> Void)? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if let iconUrl, let url = URL(string: iconUrl) {
                    KFImage(url)
                        .placeholder { FlekImagePlaceholder(cornerRadius: 4) }
                        .setProcessor(DownsamplingImageProcessor(size: CGSize(width: 18, height: 18)))
                        .scaleFactor(UIScreen.main.scale)
                        .cacheOriginalImage()
                        .cancelOnDisappear(true)
                        .fade(duration: 0.15)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .foregroundStyle(Color.white.opacity(0.7))
                if let onOpen {
                    Spacer()
                    Button(action: onOpen) {
                        HStack(spacing: 4) {
                            Text("lc.flek.openRepo".loc)
                                .font(.system(size: 13, weight: .medium))
                            Image(systemName: "arrow.up.forward.app.fill")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(Color.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("lc.flek.openRepo".loc) + Text(" ") + Text(verbatim: title))
                }
            }
            .padding(.leading, 6)
            content()
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 16) {
            // Search field pill
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 23))
                    .foregroundStyle(Color.primary.opacity(0.6))
                TextField("lc.flek.search".loc, text: $query)
                    .font(.system(size: 18))
                    .foregroundStyle(Color.primary)
                    .tint(Color.primary)                   // caret color
                    .focused($fieldFocused)
                    .submitLabel(.search)
                    .onSubmit { repoSearch.searchNow(query) }
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(Color.primary.opacity(0.4))
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Clear search"))
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .searchPillBackground()

            // Clear + close button (returns to the home screen)
            Button {
                close()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.primary.opacity(0.7))
                    .frame(width: 50, height: 50)
                    .searchCircleBackground()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Close search"))
            .shadow(color: .black.opacity(0.25), radius: 20, x: 0, y: 4)  // single shadow, on the button
        }
    }

    private func close() {
        repoSearch.cancelSearch()
        query = ""
        debouncedQuery = ""
        fieldFocused = false
        isPresented = false
    }
}

// MARK: - Layout preference

private struct BottomBarHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 66
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

// MARK: - Multi-repo search model

@MainActor
class MultiRepoSearchModel: ObservableObject {
    struct RepoSection: Identifiable, Sendable {
        let id: String          // repo sourceURL
        let name: String
        let iconUrl: String
        let isFlekstore: Bool
        let apps: [FSAppModel]
        /// True while this section's results are still being fetched. Used to keep
        /// the FlekStore slot pinned at the top with a spinner instead of popping in
        /// (and reshuffling the list) once its server results arrive.
        var isLoading: Bool = false
    }

    @Published var sections: [RepoSection] = [] {
        didSet {
            sectionsStamp = CACurrentMediaTime()
            batch &+= 1
        }
    }
    @Published var isLoading = false

    /// When the current batch of results was published. Result rows animate in
    /// only when they belong to a fresh batch, so rows the lazy stack rebuilds
    /// while the user scrolls just appear instead of re-animating.
    private(set) var sectionsStamp: TimeInterval = 0

    /// Bumped with every published batch. The results list keys its layout
    /// animation off this, so a section filling in (or dropping out) slides the
    /// rows below it instead of teleporting them.
    @Published private(set) var batch = 0

    /// Cap on matches kept per repo section — bounds both the filtering work and
    /// the rendered rows for very broad (short) queries so results stay responsive.
    nonisolated static let maxResultsPerRepo = 50
    /// Minimum characters before a repo search runs. 1 = no gate (the per-repo cap
    /// already bounds broad queries); raise to 2–3 to suppress 1‑character searches.
    static let minQueryLength = 1

    @Published private(set) var hadFailures = false
    private var repos: [AppRepository] = []
    private var searchTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var requested = ""

    private static func subscriptions() -> [AppRepository] {
        var seen = Set<String>()
        return FlekInstallerView.loadRepos().filter { seen.insert(AppRepository.sourceKey($0.sourceURL)).inserted }
    }

    func setup() {
        func signature(_ entries: [AppRepository]) -> [[String]] {
            entries.map { [$0.sourceURL, $0.name, $0.iconUrl] }
        }
        let old = signature(repos)
        let live = Self.subscriptions()
        repos = live
        if old != signature(live), !requested.isEmpty { searchNow(requested) }
    }

    func search(_ query: String) { searchNow(query) }

    private func begin(_ raw: String, debounce: Bool) {
        cancelSearch()
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= Self.minQueryLength else { return }
        requested = query
        isLoading = true
        let token = generation
        searchTask = Task {
            if debounce {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
            }
            guard token == generation else { return }
            await performSearch(query, token: token)
        }
    }

    func queryChanged(_ raw: String) { begin(raw, debounce: true) }
    func searchNow(_ raw: String) { begin(raw, debounce: false) }
    func cancelSearch() {
        generation &+= 1
        searchTask?.cancel()
        searchTask = nil
        requested = ""
        sections = []
        hadFailures = false
        isLoading = false
    }

    private static var prefetched: [String: Date] = [:]
    static func prefetchAllRepos() async {
        let live = Self.subscriptions().filter { $0.sourceURL != "Default app catalog" }
        let urls = live.map(\.sourceURL).filter { url in
            prefetched[url].map { Date().timeIntervalSince($0) >= 300 } ?? true
        }
        await forEachCatalog(urls) { url, result in
            if case .success = result { prefetched[url] = Date() }
        }
    }

    /// Keep the work queue bounded even for hundreds of subscriptions. The
    /// shared metadata actor also coalesces work across searches/prefetches.
    private static func forEachCatalog(_ urls: [String],
        receive: @MainActor (String, Result<[FSAppModel], Error>) async -> Void) async {
        await withTaskGroup(of: (String, Result<[FSAppModel], Error>).self) { group in
            var iterator = urls.makeIterator()
            func next() {
                guard !Task.isCancelled, let url = iterator.next() else { return }
                group.addTask {
                    do { return (url, .success(try await FlekCatalogMetadata.shared.custom(url))) }
                    catch { return (url, .failure(error)) }
                }
            }
            for _ in 0..<4 { next() }
            while let (url, result) = await group.next() {
                guard !Task.isCancelled else { group.cancelAll(); break }
                await receive(url, result)
                next()
            }
        }
    }

    private func performSearch(_ query: String, token: UInt64) async {
        let subscribed = Self.subscriptions()
        repos = subscribed
        let custom = subscribed.filter { $0.sourceURL != "Default app catalog" }
        let flek = subscribed.first(where: { $0.sourceURL == "Default app catalog" })
        let cache = await Task.detached(priority: .userInitiated) {
            RepoCatalogCache.shared.loadAllCached(repos: custom)
        }.value
        guard token == generation, !Task.isCancelled else { return }
        var bySource: [String: RepoSection] = [:]
        func publish() {
            guard token == generation else { return }
            let activeURLs = Set(Self.subscriptions().map(\.sourceURL))
            sections = ([flek].compactMap { $0 } + custom).compactMap {
                activeURLs.contains($0.sourceURL) ? bySource[$0.sourceURL] : nil
            }
        }
        if let flek {
            bySource[flek.sourceURL] = RepoSection(id: flek.sourceURL, name: flek.name, iconUrl: flek.iconUrl,
                                                    isFlekstore: true, apps: [], isLoading: true)
        }
        let inputs = custom.compactMap { repo -> RepoFilterInput? in
            guard let apps = cache[repo.sourceURL] else { return nil }
            return RepoFilterInput(id: repo.sourceURL, name: repo.name, iconUrl: repo.iconUrl, apps: apps)
        }
        let cached = await Task.detached(priority: .userInitiated) { Self.filterRepos(inputs, query: query) }.value
        guard token == generation, !Task.isCancelled else { return }
        for section in cached { bySource[section.id] = section }
        publish()

        // Built-in search is a subscriber feature, not an implicit request.
        if let flek {
            let vm = FlekCatalogListModel()
            vm.searchQuery = query
            await vm.resetAndFetchApps()
            guard token == generation, !Task.isCancelled else { return }
            if vm.errorMessage != nil { hadFailures = true }
            bySource[flek.sourceURL] = vm.apps.isEmpty ? nil :
                RepoSection(id: flek.sourceURL, name: flek.name, iconUrl: flek.iconUrl,
                            isFlekstore: true, apps: Array(vm.apps.prefix(Self.maxResultsPerRepo)))
            publish()
        }
        let missing = custom.filter { cache[$0.sourceURL] == nil }
        await Self.forEachCatalog(missing.map(\.sourceURL)) { url, result in
            guard token == self.generation, !Task.isCancelled else { return }
            switch result {
            case .failure: self.hadFailures = true
            case .success(let apps):
                guard let repo = missing.first(where: { $0.sourceURL == url }) else { return }
                let input = RepoFilterInput(id: url, name: repo.name, iconUrl: repo.iconUrl, apps: apps)
                let match = await Task.detached { Self.filterRepos([input], query: query).first }.value
                guard token == self.generation, !Task.isCancelled else { return }
                bySource[url] = match
            }
            publish()
        }
        if token == generation { isLoading = false }
    }

    /// Sendable snapshot handed to the off-main filter (no actor-isolated state).
    private struct RepoFilterInput: Sendable {
        let id: String
        let name: String
        let iconUrl: String
        let apps: [FSAppModel]
    }

    /// Pure, main-actor-independent filter. Ranks prefix matches ahead of substring
    /// matches and caps each repo to `maxResultsPerRepo`, so even a 1‑character query
    /// returns a bounded, relevant set instead of the whole catalog.
    nonisolated private static func filterRepos(_ inputs: [RepoFilterInput], query: String) -> [RepoSection] {
        let q = query.lowercased()
        guard !q.isEmpty else { return [] }

        var out: [RepoSection] = []
        for input in inputs {
            var prefixMatches: [FSAppModel] = []
            var containsMatches: [FSAppModel] = []
            for app in input.apps {
                if prefixMatches.count >= maxResultsPerRepo { break }
                let name = app.app_name.lowercased()
                if name.hasPrefix(q) {
                    prefixMatches.append(app)
                } else if containsMatches.count < maxResultsPerRepo, name.contains(q) {
                    containsMatches.append(app)
                }
            }
            var matched = prefixMatches
            if matched.count < maxResultsPerRepo {
                matched.append(contentsOf: containsMatches.prefix(maxResultsPerRepo - matched.count))
            }
            if !matched.isEmpty {
                out.append(RepoSection(id: input.id, name: input.name, iconUrl: input.iconUrl,
                                       isFlekstore: false, apps: matched))
            }
        }
        return out
    }
}

// MARK: - Row views

/// An installed-app result. Observes the model so hiding state changes — an unhide
/// from the menu — redraw the row instead of leaving a stale lock badge.
private struct FlekSearchResultRow: View {
    @ObservedObject var app: LCAppModel
    let darkModeIcon: Bool
    var onSelect: () -> Void
    var menu: () -> AnyView

    var body: some View {
        Button(action: onSelect) {
            FlekSearchRow(app: app, darkModeIcon: darkModeIcon, isLocked: app.uiIsLocked)
        }
        .buttonStyle(.plain)
        .contextMenu { menu() }
    }
}

private struct FlekSearchRow: View {
    let app: LCAppModel
    let darkModeIcon: Bool
    let isLocked: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(uiImage: app.appInfo.iconIsDarkIcon(darkModeIcon))
                .resizable().scaledToFill()
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(app.appInfo.displayName() ?? "?")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    // Hidden apps are reachable from search only, so say so here:
                    // tapping one asks for Face ID before it launches.
                    if isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.6))
                    }
                }
                Text("\(app.appInfo.version() ?? "?") - \(app.appInfo.bundleIdentifier() ?? "?")")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.7))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.6))
                .padding(.trailing, 10)
        }
        .padding(.horizontal, 6)
        .frame(height: 74)
        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct FlekSearchRowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

/// A result from a source. The row opens the app's page in the installer; the
/// download button on its right, which sits over the row rather than inside it,
/// installs without the detour.
private struct FlekStoreSearchResultRow: View {
    let app: FSAppModel
    var onOpen: () -> Void
    var onInstall: () -> Void

    var body: some View {
        Button(action: onOpen) {
            FlekStoreSearchRow(app: app)
        }
        // The row leads somewhere, so it answers a press — otherwise the only
        // part of it that visibly reacts is the download button beside it.
        .buttonStyle(FlekSearchRowPressStyle())
        .overlay(alignment: .trailing) {
            Button(action: onInstall) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 24))
                    .foregroundStyle(Color.white)
                    // A full-size target around a 24pt glyph, so the button can
                    // be hit without opening the page instead.
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6)
        }
    }
}

private struct FlekStoreSearchRow: View {
    let app: FSAppModel

    var body: some View {
        HStack(spacing: 12) {
            FlekRemoteIcon(url: app.app_icon, size: 64, corner: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.app_name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                Text("\(app.app_version)")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.7))
                    .lineLimit(1)

            }
            Spacer(minLength: 4)
            // Room for the download button, which is overlaid on top of the row.
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 6)
        .frame(height: 74)
        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Glass background

/// Stable Liquid Glass, independent of theme AND of the wallpaper behind it.
///
/// Keeps the real translucent/refractive glass (Telegram's approach) instead of
/// hiding it behind an opaque plate. `StableLiquidGlass` pins the glass tone via
/// a swizzled luma clamp (see LiquidGlassStable.swift), so it never re-tints to
/// match the content behind it. Fixed dark look to match the white UI.
private struct GlassBackground<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    // Pinned per theme. Subtle sheen on dark glass; a stronger white tint in
    // light theme so the pill reads as bright frosted glass, not thin/see-through.
    private var glassTint: UIColor {
        isDark ? UIColor(white: 1.0, alpha: 0.03)
               : UIColor(white: 1.0, alpha: 0.06)   // pale white sheen in light theme
    }

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .background {
                    StableLiquidGlass(isDark: isDark, tint: glassTint)
                        .clipShape(shape)
                }
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill((isDark ? Color.black : Color.white).opacity(isDark ? 0.35 : 0.06))
                        shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                    }
                }
                .compositingGroup()
        }
    }
}

private extension View {
    func searchPillBackground()   -> some View { modifier(GlassBackground(shape: Capsule())) }
    func searchCircleBackground() -> some View { modifier(GlassBackground(shape: Circle())) }
}
