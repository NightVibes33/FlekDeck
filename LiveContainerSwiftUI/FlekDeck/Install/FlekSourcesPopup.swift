//
//  FlekSourcesPopup.swift
//  LiveContainerSwiftUI
//
//  Source management popup for the Installer. Lets the user add a repository
//  (validated by fetching its manifest), pick one (which opens its catalog),
//  and — in edit mode — delete sources (the default FlekSt0re source is
//  protected and requires a confirm before deletion). Persists to the same
//  UserDefaults("savedRepositories") store used elsewhere.
//

import SwiftUI

struct FlekSourcesPopup: View {
    @Binding var repos: [AppRepository]
    var onSelect: (AppRepository) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var newRepoURL = ""
    @State private var isAdding = false
    @State private var editing = false
    @State private var errorMessage = ""
    @State private var showError = false
    @State private var pendingDelete: AppRepository?

    private static let flekBlue = Color(red: 0/255, green: 117/255, blue: 255/255)
    private static let fieldFill = Color(red: 136/255, green: 136/255, blue: 136/255).opacity(0.15)

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    addSourceSection
                    connectedSourcesSection
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("lc.flek.appSources".loc)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editing ? "lc.common.done".loc : "lc.flek.edit".loc) {
                        withAnimation { editing.toggle() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("lc.common.done".loc) { dismiss() }
                }
            }
            .alert("lc.common.error".loc, isPresented: $showError) {
                Button("lc.common.ok".loc) {}
            } message: { Text(errorMessage) }
            .alert("Remove Source".loc, isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } })) {
                Button("lc.common.delete".loc, role: .destructive) {
                    if let r = pendingDelete { delete(r) }
                    pendingDelete = nil
                }
                Button("lc.common.cancel".loc, role: .cancel) { pendingDelete = nil }
            } message: {
                Text("lc.flek.confirmDeleteSource".loc)
            }
        }
    }

    // MARK: Add source

    private var addSourceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("lc.flek.addSource".loc).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
            HStack(spacing: 16) {
                Image(systemName: "link").font(.system(size: 22)).foregroundStyle(Color(white: 0.45))
                TextField("", text: $newRepoURL)
                    .accessibilityLabel(Text("Source URL".loc))
                    .font(.system(size: 14))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit { Task { await addRepository() } }
                    .overlay(alignment: .leading) {
                        if newRepoURL.isEmpty {
                            Text(verbatim: "https://fleksign.com/repo")
                                .font(.system(size: 14))
                                .foregroundColor(.gray)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                if isAdding {
                    ProgressView().frame(width: 33, height: 33)
                } else {
                    Button { Task { await addRepository() } } label: {
                        Image(systemName: "plus.circle.fill").font(.system(size: 28)).foregroundStyle(Self.flekBlue)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("lc.flek.addSource".loc))
                    .disabled(newRepoURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
            .background(Capsule().fill(Self.fieldFill))
        }
    }

    // MARK: Connected sources

    private var connectedSourcesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("lc.flek.connectedSources".loc).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
            VStack(spacing: 8) {
                ForEach(repos, id: \.stableID) { repo in
                    sourceRow(repo)
                }
            }
        }
    }

    private func sourceRow(_ repo: AppRepository) -> some View {
        let isDefault = repo.sourceURL == "Default app catalog"
        return HStack(spacing: 8) {
            if editing && !isDefault {
                Button { pendingDelete = repo } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 24))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .red)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\("Remove Source".loc) \(repo.name)"))
            }

            if editing {
                sourceRowContent(repo, isDefault: isDefault)
                    .accessibilityElement(children: .combine)
            } else {
                Button {
                    select(repo)
                    dismiss()
                } label: {
                    sourceRowContent(repo, isDefault: isDefault)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color(.separator), lineWidth: 1))
    }

    private func sourceRowContent(_ repo: AppRepository, isDefault: Bool) -> some View {
        HStack(spacing: 8) {
            FlekRemoteIcon(url: repo.iconUrl, size: 44, corner: 10)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(repo.name).font(.system(size: 18, weight: .medium)).foregroundStyle(.primary).lineLimit(1)
                Text(isDefault ? "lc.flek.defaultSource".loc : repo.sourceURL)
                    .font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color(.tertiaryLabel))
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(repo.name), \(isDefault ? "lc.flek.defaultSource".loc : repo.sourceURL)"))
        .accessibilityAddTraits(repo.isSelected ? .isSelected : [])
    }

    // MARK: Logic

    private func select(_ repo: AppRepository) {
        repos = repos.map { var r = $0; r.isSelected = (r.stableID == repo.stableID); return r }
        save()
        onSelect(repo)
    }

    private func delete(_ repo: AppRepository) {
        guard repo.sourceURL != "Default app catalog" else { return }
        repos.removeAll { $0.stableID == repo.stableID }
        if !repos.contains(where: { $0.isSelected }), !repos.isEmpty {
            repos[0].isSelected = true
            save()
            onSelect(repos[0])
        } else {
            save()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(repos) {
            UserDefaults.standard.set(data, forKey: "savedRepositories")
        }
    }

    @MainActor private func addRepository() async {
        let trimmed = newRepoURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isAdding else { return }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              ["https", "http"].contains(scheme), url.host?.isEmpty == false else {
            showErr("lc.appList.urlInvalidError".loc); return
        }
        let key = AppRepository.sourceKey(trimmed)
        func alreadyAdded() -> Bool { repos.contains { AppRepository.sourceKey($0.sourceURL) == key } }
        guard !alreadyAdded() else { showErr("Source already added".loc); return }
        let originalDraft = newRepoURL
        isAdding = true
        defer { isAdding = false }
        do {
            let repo = try await AppRepository.readManifest(at: url)
            guard !Task.isCancelled else { return }
            guard !alreadyAdded() else { showErr("Source already added".loc); return }
            var newRepo = repo
            newRepo.isSelected = repos.isEmpty
            repos.append(newRepo)
            save()
            if newRepoURL == originalDraft { newRepoURL = "" }
        } catch {
            if !Task.isCancelled { showErr(error.localizedDescription) }
        }
    }

    @MainActor private func showErr(_ msg: String) {
        errorMessage = msg
        showError = true
    }
}
