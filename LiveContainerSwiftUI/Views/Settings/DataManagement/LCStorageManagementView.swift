import Foundation
import SwiftUI

struct LCStorageManagementView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @StateObject private var model = LCStorageManagementModel()
    @State private var lastCompleted: LCStorageBreakdown?
    @State private var completedWithHiddenApps: Bool?
    @State private var retryCount = 0

    private struct Request: Equatable {
        let includesHidden: Bool
        let attempt: Int
    }

    private var request: Request {
        Request(includesHidden: sharedModel.isHiddenAppUnlocked, attempt: retryCount)
    }

    // Never show a snapshot made under another visibility setting.
    private var visibleSnapshot: LCStorageBreakdown? {
        completedWithHiddenApps == request.includesHidden ? lastCompleted : nil
    }

    var body: some View {
        Form {
            LCStorageSummarySection(
                breakdown: visibleSnapshot,
                isCalculating: model.isCalculating,
                errorInfo: model.errorInfo
            )
            if visibleSnapshot != nil, model.isCalculating || model.errorInfo != nil {
                Text("lc.storage.lastSuccessfulScan".loc)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if model.errorInfo != nil && !model.isCalculating {
                Button("lc.storage.retry".loc) { retryCount += 1 }
            }
            LCInstalledAppsSection(breakdown: visibleSnapshot)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { Text("lc.settings.storageManagement".loc).font(.headline) } }
        .task(id: request) { await refresh() }
        .refreshable { await refresh() }
    }

    @MainActor
    private func refresh() async {
        let scope = sharedModel.isHiddenAppUnlocked
        // An earlier, cancelled view task may still be unwinding its scanner.
        // Do not mistake its early busy return for a successful refresh.
        while model.isCalculating {
            do { try await Task.sleep(nanoseconds: 50_000_000) }
            catch { return }
        }
        guard !Task.isCancelled, scope == sharedModel.isHiddenAppUnlocked else { return }
        await model.refresh(apps: sharedModel.apps, hiddenApps: sharedModel.hiddenApps)
        guard !Task.isCancelled, scope == sharedModel.isHiddenAppUnlocked,
              model.errorInfo == nil, let completed = model.breakdown else { return }
        lastCompleted = completed
        completedWithHiddenApps = scope
    }
}
