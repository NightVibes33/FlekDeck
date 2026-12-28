//
//  AppRepositoryListView.swift
//  LiveContainer
//
//  Created by Alexander Grigoryev on 27.01.2026.
//

import SwiftUI
import Foundation
import Kingfisher

struct AppRepositoryListView: View {
    @Binding var repos: [AppRepository]
    var onSelect: ((AppRepository) -> Void)?
    @State private var newRepoURL: String = ""
    private let userDefaultsKey = "savedRepositories"
    
    @State private var showError = false
    @State private var errorMessage = ""
    @State private var isLoading = false
    
    @State private var editMode: EditMode = .inactive
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationView {
            ZStack {
                VStack {
                    // MARK: - Input HStack
                    HStack {
                        TextField("Source URL", text: $newRepoURL)
                            .padding(8)
                            .background(Color(.systemGray6))
                            .cornerRadius(30)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                        
                        Button(action: addRepository) {
                            HStack(spacing: 4) {
                                Image(systemName: "plus.circle.fill")
                                Text("lc.flek.addSource".loc).fontWeight(.semibold)
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 12)
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(30)
                        }
                        .disabled(newRepoURL.isEmpty || isLoading)
                    }
                    .padding(.horizontal)
                    .padding(.top)
                    
                    // MARK: - App list
                    List {
                        ForEach(repos) { repo in
                            Button {
                                if let index = repos.firstIndex(where: { $0.id == repo.id }) {
                                    select(at: index)
                                }
                            } label: {
                                AppRepositoryRow(repo: repo)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(repo.isSelected ? .isSelected : [])
                            .deleteDisabled(repo.sourceURL == "Default app catalog")
                            .moveDisabled(repo.sourceURL == "Default app catalog")
                        }
                        .onDelete { indexSet in
                            let deletable = indexSet.filter { repos.indices.contains($0) && repos[$0].sourceURL != "Default app catalog" }
                            repos.remove(atOffsets: IndexSet(deletable))
                            if !repos.contains(where: { $0.isSelected }), !repos.isEmpty {
                                repos[0].isSelected = true
                                onSelect?(repos[0])
                            }
                            saveRepos()
                        }
                        .onMove { indices, newOffset in
                            // Prevent moving FlekSt0re
                            let movingIndices = indices.filter { repos.indices.contains($0) && repos[$0].sourceURL != "Default app catalog" }
                            guard !movingIndices.isEmpty else { return }
                            
                            // Compute safe newOffset (cannot move past FlekSt0re)
                            var safeOffset = newOffset
                            if safeOffset <= repos.firstIndex(where: { $0.sourceURL == "Default app catalog" }) ?? -1 {
                                safeOffset += movingIndices.count
                            }
                            
                            repos.move(fromOffsets: IndexSet(movingIndices), toOffset: min(max(0, safeOffset), repos.count))
                            saveRepos()
                        }
                    }
                }
                .blur(radius: isLoading ? 3 : 0)
                
                // MARK: - Loading overlay
                if isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .blue))
                            .scaleEffect(1.5)
                        Text("lc.sources.loading".loc)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    .padding()
                    .background(Color(.systemBackground))
                    .cornerRadius(12)
                    .shadow(radius: 10)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(Text("lc.common.close".loc))
                }
            }
            .onAppear { loadRepos() }
            .environment(\.editMode, $editMode)
            .alert("lc.common.error".loc, isPresented: $showError) {
                Button("lc.common.ok".loc, role: .cancel) { }
            } message: {
                Text(errorMessage)
            }
        }
    }
    private func select(at index: Int) {
        for i in repos.indices {
            repos[i].isSelected = (i == index)
        }
        saveRepos()
        
        // Notify parent
        if let selectedRepo = repos.first(where: { $0.isSelected }) {
            onSelect?(selectedRepo)
        }
    }
    // MARK: - Add repository
    private func addRepository() {
        guard !isLoading else { return }
        let draft = newRepoURL
        let raw = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.isEmpty == false else { showErrorOnMain("lc.appList.urlInvalidError".loc); return }
        let key = AppRepository.sourceKey(raw)
        guard !repos.contains(where: { AppRepository.sourceKey($0.sourceURL) == key }) else {
            showErrorOnMain(String(localized: "Source already added")); return
        }
        isLoading = true
        Task { @MainActor in
            defer { isLoading = false }
            do {
                let result = try await AppRepository.readManifest(at: url)
                guard !repos.contains(where: { AppRepository.sourceKey($0.sourceURL) == key }) else {
                    showErrorOnMain(String(localized: "Source already added")); return
                }
                repos.append(result)
                if !repos.contains(where: { $0.isSelected }),
                   let index = repos.firstIndex(where: { $0.id == result.id }) {
                    repos[index].isSelected = true
                    onSelect?(repos[index])
                }
                saveRepos()
                if newRepoURL == draft { newRepoURL = "" }
            } catch { showErrorOnMain(error.localizedDescription) }
        }
    }
    
    private func showErrorOnMain(_ message: String) {
        DispatchQueue.main.async {
            self.errorMessage = message
            self.showError = true
        }
    }
    
    // MARK: - User defaults
    
    private func loadRepos() {
        if let data = UserDefaults.standard.data(forKey: userDefaultsKey),
           let savedRepos = try? JSONDecoder().decode([AppRepository].self, from: data) {
            self.repos = savedRepos
        }
    }
    
    private func saveRepos() {
        if let data = try? JSONEncoder().encode(repos) {
            UserDefaults.standard.set(data, forKey: userDefaultsKey)
        }
    }
    
    private func delete(at offsets: IndexSet) {
        // Filter out Flekstore
        let filteredOffsets = offsets.filter { repos.indices.contains($0) && repos[$0].sourceURL != "Default app catalog" }
        repos.remove(atOffsets: IndexSet(filteredOffsets))
        saveRepos()
    }
}

struct AppRepositoryRow: View {
    let repo: AppRepository
    
    var body: some View {
        HStack(spacing: 12) {
            KFImage(URL(string: repo.iconUrl))
                .resizable()
                .placeholder {
                    Color.gray.opacity(0.3)
                }
                .scaledToFit()
                .frame(width: 40, height: 40)
                .cornerRadius(8)
                .accessibilityHidden(true)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(repo.name)
                    .font(.headline)
                
                Text(repo.sourceURL)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            Spacer()
            
            if repo.isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.blue)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 6)
    }
}
//#Preview {
//    AppRepositoryListView()
//}
