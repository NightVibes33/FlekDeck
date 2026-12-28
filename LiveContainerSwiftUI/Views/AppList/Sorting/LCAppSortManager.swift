//
//  LCAppSortManager.swift
//  LiveContainer
//
//  Created by boa-z on 2025/6/22.
//

import Foundation
import SwiftUI
import Combine

enum AppSortType: String, CaseIterable {
    case defaultOrder = "default"
    case alphabetical = "alphabetical"
    case reverseAlphabetical = "reverse_alphabetical"
    case lastLaunched = "last_launched"
    case installationDate = "installationDate"
    case custom = "custom"
    
    var displayName: String {
        switch self {
        case .defaultOrder:
            return "lc.common.default".loc
        case .alphabetical:
            return "lc.appList.sort.alphabetical".loc
        case .reverseAlphabetical:
            return "lc.appList.sort.reverseAlphabetical".loc
        case .lastLaunched:
            return "lc.appList.sort.lastLaunched".loc
        case .installationDate:
            return "lc.appList.sort.installationDate".loc
        case .custom:
            return "lc.appList.sort.custom".loc
        }
    }
    
    var systemImage: String {
        switch self {
        case .defaultOrder:
            return "ellipsis"
        case .alphabetical:
            return "chevron.down"
        case .reverseAlphabetical:
            return "chevron.up"
        case .lastLaunched:
            return "clock"
        case .installationDate:
            if #available(iOS 18.0, *) {
                return "square.and.arrow.down.badge.clock"
            } else {
                return "square.and.arrow.down"
            }
        case .custom:
            return "list.bullet"
        }
    }
}

/// Home's six sort choices. Selecting an automatic order never mutates the
/// persisted drag layout; only an actual drag or the custom editor switches to
/// custom ordering.
struct FlekHomeSortView: View {
    @EnvironmentObject private var sortManager: LCAppSortManager
    @Environment(\.dismiss) private var dismiss
    @State private var showCustomEditor = false

    var body: some View {
        NavigationView {
            List {
                ForEach(AppSortType.allCases, id: \.rawValue) { sortType in
                    Button {
                        sortManager.appSortType = sortType
                        if sortType == .custom {
                            showCustomEditor = true
                        } else {
                            dismiss()
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: sortType.systemImage)
                                .frame(width: 24)
                                .foregroundStyle(.secondary)
                            Text(sortType.displayName)
                            Spacer()
                            if sortManager.appSortType == sortType {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(sortManager.appSortType == sortType ? .isSelected : [])
                }
            }
            .navigationTitle("lc.appList.sort.title".loc)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("lc.common.done".loc) { dismiss() }
                }
            }
            .sheet(isPresented: $showCustomEditor) {
                LCCustomSortView()
            }
        }
    }
}

/// Manages the state and logic for sorting the list of applications.
class LCAppSortManager: ObservableObject {
    
    static var shared: LCAppSortManager = LCAppSortManager()
    
    @AppStorage("LCAppSortType", store: LCUtils.appGroupUserDefault) var appSortType: AppSortType = .installationDate {
        didSet {
            self.sortedApps = self.getSortedApps(DataManager.shared.model.apps, sortType: self.appSortType, customSortOrder: self.customSortOrder)
            if DataManager.shared.model.isHiddenAppUnlocked {
                self.sortedHiddenApps = self.getSortedApps(DataManager.shared.model.hiddenApps, sortType: self.appSortType, customSortOrder: self.customSortOrder)
            }
        }
    }

    @Published var customSortOrder: [String] {
        didSet {
            LCUtils.appGroupUserDefault.set(customSortOrder, forKey: "LCCustomSortOrder")
        }
    }
    
    @Published var sortedApps : [LCAppModel] = []
    @Published var sortedHiddenApps : [LCAppModel] = []
    
    private var cancellables = Set<AnyCancellable>()
    // MARK: - Initialization
    
    init() {
        self.customSortOrder = LCUtils.appGroupUserDefault.array(forKey: "LCCustomSortOrder") as? [String] ?? []
        
        DataManager.shared.model.$apps
            .sink { newValue in
                self.sortedApps = self.getSortedApps(newValue, sortType: self.appSortType, customSortOrder: self.customSortOrder)
            }
            .store(in: &cancellables)
        
        DataManager.shared.model.$hiddenApps
            .sink { newValue in
                self.sortedHiddenApps = self.getSortedApps(newValue, sortType: self.appSortType, customSortOrder: self.customSortOrder)
            }
            .store(in: &cancellables)
        
        $customSortOrder
            .sink { newValue in
                if self.appSortType == .custom {
                    self.sortedApps = self.getSortedApps(DataManager.shared.model.apps, sortType: self.appSortType, customSortOrder: newValue)
                    if DataManager.shared.model.isHiddenAppUnlocked {
                        self.sortedHiddenApps = self.getSortedApps(DataManager.shared.model.hiddenApps, sortType: self.appSortType, customSortOrder: newValue)
                    }
                }
            }
            .store(in: &cancellables)
        DataManager.shared.model.$isHiddenAppUnlocked
            .sink { newValue in
                if(!newValue) {
                    return
                }
                self.sortedHiddenApps = self.getSortedApps(DataManager.shared.model.hiddenApps, sortType: self.appSortType, customSortOrder: self.customSortOrder)
            }
            .store(in: &cancellables)
    }
    
    // MARK: - Internal Logic
    
    func getUniqueIdentifier(for app: LCAppModel) -> String? {
        let bundleId = app.appInfo.bundleIdentifier() ?? ""
        let path = app.appInfo.relativeBundlePath
            ?? app.appInfo.bundlePath()
            ?? ""
        guard !bundleId.isEmpty || !path.isEmpty else { return nil }
        return "\(bundleId):\(path)"
    }

    private func stableSortKey(for app: LCAppModel) -> String {
        [
            getUniqueIdentifier(for: app) ?? "",
            app.appInfo.displayName(),
            app.appInfo.version() ?? ""
        ].joined(separator: "\u{1f}")
    }

    private func namePrecedes(_ lhs: LCAppModel, _ rhs: LCAppModel) -> Bool {
        let comparison = lhs.appInfo.displayName()
            .localizedCaseInsensitiveCompare(rhs.appInfo.displayName())
        if comparison != .orderedSame {
            return comparison == .orderedAscending
        }
        return stableSortKey(for: lhs) < stableSortKey(for: rhs)
    }
    
    func matches(uniqueId: String, app: LCAppModel) -> Bool {
        guard let appUniqueId = getUniqueIdentifier(for: app) else {
            return false
        }
        return uniqueId == appUniqueId
    }
    
    func getSortedApps(_ appList: [LCAppModel], sortType: AppSortType, customSortOrder: [String]) -> [LCAppModel] {
        switch sortType {
        case .defaultOrder:
            return appList
        case .alphabetical:
            return appList.sorted { namePrecedes($0, $1) }
            
        case .reverseAlphabetical:
            return appList.sorted {
                if namePrecedes($0, $1) { return false }
                if namePrecedes($1, $0) { return true }
                return false
            }
            
        case .lastLaunched:
            let appsWithLaunchDate = appList.compactMap { app -> (LCAppModel, Date)? in
                guard let launchDate = app.appInfo.lastLaunched else { return nil }
                return (app, launchDate)
            }
            .sorted {
                if $0.1 != $1.1 { return $0.1 > $1.1 }
                return stableSortKey(for: $0.0) < stableSortKey(for: $1.0)
            } // Sort by date, newest first
            .map { $0.0 } // Extract just the app models

            let appsWithoutLaunchDate = appList
                .filter { $0.appInfo.lastLaunched == nil }
                .sorted { namePrecedes($0, $1) }
            
            return appsWithLaunchDate + appsWithoutLaunchDate
            
        case .installationDate:
            let appsWithinstallationDate = appList.compactMap { app -> (LCAppModel, Date)? in
                guard let installationDate = app.appInfo.installationDate else { return nil }
                return (app, installationDate)
            }
            .sorted {
                if $0.1 != $1.1 { return $0.1 < $1.1 }
                return stableSortKey(for: $0.0) < stableSortKey(for: $1.0)
            } // Sort by date, oldest first (newest last)
            .map { $0.0 } // Extract just the app models

            let appsWithoutInstallationDate = appList
                .filter { $0.appInfo.installationDate == nil }
                .sorted { namePrecedes($0, $1) }
            
            return appsWithoutInstallationDate + appsWithinstallationDate
        case .custom:
            return sortByCustomOrder(appList, customSortOrder: customSortOrder)
        }
    }
    
    private func sortByCustomOrder(_ appList: [LCAppModel], customSortOrder: [String]) -> [LCAppModel] {
        if customSortOrder.isEmpty {
            return appList.sorted { namePrecedes($0, $1) }
        }
        
        var sortedApps: [LCAppModel] = []
        var remainingApps = appList
        
        for uniqueId in customSortOrder {
            if let index = remainingApps.firstIndex(where: { matches(uniqueId: uniqueId, app: $0) }) {
                sortedApps.append(remainingApps.remove(at: index))
            }
        }
        
        remainingApps.sort { namePrecedes($0, $1) }
        sortedApps.append(contentsOf: remainingApps)
        
        return sortedApps
    }
    
}
