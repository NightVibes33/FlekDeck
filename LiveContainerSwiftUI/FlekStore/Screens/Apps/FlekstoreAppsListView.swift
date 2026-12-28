//
//  FlekstoreAppsListView.swift
//  LiveContainer
//
//  Created by Alexander Grigoryev on 30.09.2025.
//

import SwiftUI
import Kingfisher

struct FlekstoreAppsListView: View {
    @StateObject private var viewModel = FlekCatalogListModel()
    @Binding var selectedTab: LCTabIdentifier

    @State private var showRepositorySheet = false
    @State private var repos: [AppRepository] = []

    private var selectedRepo: AppRepository? {
        repos.first(where: { $0.isSelected })
    }

    private var selectedSourceURLBinding: Binding<String> {
        Binding(
            get: { selectedRepo?.sourceURL ?? "" },
            set: { newValue in
                guard let repo = repos.first(where: { $0.sourceURL == newValue }) else { return }
                selectRepository(repo)
            }
        )
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if selectedRepo != nil && viewModel.repository == .flekstore {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 8) {
                            CategoryButton(
                                title: "Updates",
                                isSelected: viewModel.selectedCategoryID == nil
                            ) {
                                viewModel.selectCategory(nil)
                            }

                            CategoryButton(
                                title: "Top",
                                isSelected: viewModel.selectedCategoryID == "downloads"
                            ) {
                                viewModel.selectCategory("downloads")
                            }

                            ForEach(viewModel.categories) { cat in
                                CategoryButton(
                                    title: cat.name,
                                    isSelected: viewModel.selectedCategoryID == cat.id
                                ) {
                                    viewModel.selectCategory(cat.id)
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                    .frame(height: 44)
                }

                Group {
                    if selectedRepo == nil {
                        VStack(spacing: 12) {
                            Text("No sources added").foregroundStyle(.secondary)
                            Button("lc.flek.addSource".loc) { showRepositorySheet = true }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if viewModel.apps.isEmpty && viewModel.isLoading {
                        ProgressView("Loading apps…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let error = viewModel.errorMessage, viewModel.apps.isEmpty {
                        VStack(spacing: 12) {
                            Text(error)
                                .foregroundColor(.red)

                            Button("Retry") {
                                Task { await viewModel.fetchApps() }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List {
                            if viewModel.visibleApps.isEmpty && !viewModel.isLoading {
                                Text(viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? String(localized: "No apps in this source") : "lc.flek.noResults".loc)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(viewModel.visibleApps) { app in
                                AppRow(
                                    app: app,
                                    selectedTab: $selectedTab,
                                    isCustomRepository: viewModel.repository != .flekstore
                                )
                                .onAppear {
                                    if app.id == viewModel.visibleApps.last?.id && viewModel.errorMessage == nil {
                                        Task { await viewModel.fetchApps() }
                                    }
                                }
                            }

                            if let error = viewModel.errorMessage {
                                Text(error)
                                Button("lc.flek.retry".loc) { Task { await viewModel.fetchApps() } }
                            }
                            if viewModel.isLoading {
                                HStack {
                                    Spacer()
                                    ProgressView()
                                    Spacer()
                                }
                            }
                        }
                        .listStyle(.plain)
                        .refreshable { await viewModel.refreshCurrentRepository() }
                    }
                }
            }
            .searchable(
                text: $viewModel.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search by app name"
            )
            .onChange(of: viewModel.searchQuery) { _ in viewModel.queryDidChange() }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Picker("Repository", selection: selectedSourceURLBinding) {
                            ForEach(repos) { repo in
                                HStack(spacing: 8) {
                                    if let url = URL(string: repo.iconUrl) {
                                        KFImage(url)
                                            .placeholder { Color.gray.opacity(0.2) }
                                            .resizable()
                                            .scaledToFit()
                                            .frame(width: 16, height: 16)
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                    } else {
                                        Image(systemName: "square.stack")
                                            .foregroundColor(.secondary)
                                    }
                                    Text(repo.name)
                                }
                                .tag(repo.sourceURL)
                                .accessibilityAddTraits(repo.isSelected ? .isSelected : [])
                            }
                        }
                        Divider()
                        Button("Manage Sources") {
                            showRepositorySheet = true
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if let iconUrl = selectedRepo?.iconUrl,
                               let url = URL(string: iconUrl) {
                                KFImage(url)
                                    .placeholder { Color.gray.opacity(0.2) }
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 16, height: 16)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            } else {
                                Image(systemName: "square.stack")
                                    .foregroundColor(.secondary)
                            }
                            Text(selectedRepo?.name ?? "Sources")
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 12))
                        }
                    }
                }
            }
            .sheet(isPresented: $showRepositorySheet) {
                AppRepositoryListView(
                    repos: $repos,
                    onSelect: { repo in
                        switchRepository(repo)
                    }
                )
            }
        }
        .onAppear {
            Task {
                if let repo = await loadRepos() {
                    selectRepository(repo)
                } else {
                    viewModel.clearCatalogue()
                }
            }
        }
        .onChange(of: repos.isEmpty) { if $0 { viewModel.clearCatalogue() } }
    }

    // MARK: - Repos

    private func selectRepository(_ repo: AppRepository) {
        let updated = repos.map { previous in
            var entry = previous
            entry.isSelected = previous.sourceURL == repo.sourceURL
            return entry
        }
        repos = updated
        saveRepos(updated)
        switchRepository(repo)
    }

    private func switchRepository(_ repo: AppRepository) {
        guard repos.contains(where: { $0.sourceURL == repo.sourceURL }) else { return }
        viewModel.selectRepository(repo.sourceURL == "Default app catalog" ?
            .flekstore : .custom(url: repo.sourceURL))
    }

    private func loadRepos() async -> AppRepository? {
        if let data = UserDefaults.standard.data(forKey: "savedRepositories"),
           let savedRepos = try? JSONDecoder().decode([AppRepository].self, from: data) {
            await MainActor.run {
                self.repos = savedRepos
            }
            return savedRepos.first(where: { $0.isSelected }) ?? savedRepos.first
        }
        return nil
    }

    private func saveRepos(_ repos: [AppRepository]) {
        if let data = try? JSONEncoder().encode(repos) {
            UserDefaults.standard.set(data, forKey: "savedRepositories")
        }
    }
}

fileprivate struct CategoryButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Group {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 20)
                                .fill(Color.blue)
                        } else {
                            RoundedRectangle(cornerRadius: 20)
                                .fill(Color.gray.opacity(0.16))
                        }
                    }
                )
                .foregroundColor(isSelected ? .white : .primary)
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(isSelected ? Color.blue.opacity(0.8) : Color.clear, lineWidth: 0)
                )
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct AppRow: View {
    let app: FSAppModel
    @Binding var selectedTab: LCTabIdentifier
    @EnvironmentObject private var flekstoreSharedModel: FlekstoreSharedModel

    let isCustomRepository: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            KFImage(URL(string: app.app_icon))
                .placeholder { Color.gray.opacity(0.2) }
                .resizable()
                .scaledToFit()
                .frame(width: 60, height: 60)
                .cornerRadius(12)

            VStack(alignment: .leading, spacing: 4) {
                Text(app.app_name)
                    .font(.headline)
                    .lineLimit(1)

                Text("Version \(app.app_version)")
                    .font(.subheadline)
                    .foregroundColor(.secondary)

                Text(app.app_short_description)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }

            Spacer()
            VStack {
                Spacer()
                Button(action: {
                    selectedTab = .apps
                    flekstoreSharedModel.appInstallURL = app.install_url
                    if !isCustomRepository {
                        FlekstoreAppsListViewModel.recordDownload(appId: app.app_id)
                    }
                }) {
                    Text("GET")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(14)
                }
                Spacer()
            }
        }
        .padding(.vertical, 6)
    }
}

#Preview {
    FlekstoreAppsListView(
        selectedTab: .constant(.apps)
    )
    .environmentObject(FlekstoreSharedModel())
}
