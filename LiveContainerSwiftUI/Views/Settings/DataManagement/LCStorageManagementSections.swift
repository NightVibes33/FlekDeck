import SwiftUI

private enum LCStorageSummaryCategory {
    case appBundle
    case containers
    case appGroup
    case tweaks
    case temporaryFiles
    case other
}

private struct LCStorageSummaryDisplayItem: Identifiable {
    let category: LCStorageSummaryCategory
    let size: Int64?

    var id: LCStorageSummaryCategory { category }

    var title: String {
        switch category {
        case .appBundle:
            return "lc.storage.appBundle".loc
        case .containers:
            return "lc.storage.containers".loc
        case .appGroup:
            return "lc.storage.appGroupData".loc
        case .tweaks:
            return "lc.storage.tweaks".loc
        case .temporaryFiles:
            return "lc.storage.temporaryFiles".loc
        case .other:
            return "lc.storage.other".loc
        }
    }

    var color: Color {
        switch category {
        case .appBundle:
            return .blue
        case .containers:
            return .green
        case .appGroup:
            return .purple
        case .tweaks:
            return .pink
        case .temporaryFiles:
            return .orange
        case .other:
            return .gray
        }
    }
}

private struct LCStorageSummaryBarView: View {
    let items: [LCStorageSummaryDisplayItem]

    private var totalSize: Int64? {
        let values = items.compactMap(\.size)
        guard values.count == items.count else { return nil }
        return values.reduce(0, +)
    }

    var body: some View {
        if let totalSize, totalSize > 0 {
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(items) { item in
                        Rectangle()
                            .fill(item.color)
                            .frame(width: segmentWidth(for: item, totalWidth: geometry.size.width))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .frame(height: 8)
            .accessibilityHidden(true)
        }
    }

    private func segmentWidth(for item: LCStorageSummaryDisplayItem, totalWidth: CGFloat) -> CGFloat {
        guard let totalSize, totalSize > 0 else { return 0 }

        let spacing: CGFloat = 2
        let totalSpacing = max(0, CGFloat(items.count - 1) * spacing)
        let availableWidth = max(0, totalWidth - totalSpacing)

        guard let itemSize = item.size else { return 0 }
        return max(0, availableWidth * CGFloat(itemSize) / CGFloat(totalSize))
    }
}

struct LCStorageSummarySection: View {
    let breakdown: LCStorageBreakdown?
    let isCalculating: Bool
    let errorInfo: String?

    var body: some View {
        Section("lc.storage.totalStorage".loc) {
            VStack(alignment: .leading, spacing: 12) {
                if isCalculating {
                    HStack {
                        Spacer()
                        ProgressView("lc.storage.calculating".loc)
                            .controlSize(.regular)
                        Spacer()
                    }
                }

                if let breakdown, hasConsistentTotals(breakdown) {
                    Text("lc.storage.measuredSubtotal".loc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(storageMeasurementLabel(breakdown.totalSize))
                        .font(.title2)
                        .fontWeight(.semibold)
                }

                if let errorInfo {
                    Text(errorInfo)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                if let breakdown {
                    let displayItems = self.displayItems
                    let consistent = hasConsistentTotals(breakdown)
                                let graphItems = displayItems.filter { ($0.size ?? 0) > 0 }

                    if !consistent {
                        Text("lc.storage.inconsistentTotals".loc)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if hasUnmeasuredBundle(breakdown) {
                        Text("lc.storage.partialMeasurement".loc)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    // The scanner cannot certify that a zero result represents an
                    // empty folder rather than an unavailable measurement.
                    Text("lc.storage.measurementCaveat".loc)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if consistent && !graphItems.isEmpty {
                        LCStorageSummaryBarView(items: graphItems)
                            .padding(.top, 2)
                    }

                    // Show every category, including ambiguous zero values. A
                    // contradictory residual is unavailable, never a fabricated zero.
                    VStack(spacing: 0) {
                        ForEach(displayItems) { item in
                            let value: Int64? = item.category == .other && !consistent ? nil : item.size
                            storageRow(title: item.title, size: value, color: item.color)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func hasConsistentTotals(_ snapshot: LCStorageBreakdown) -> Bool {
        guard let appBundleSize = snapshot.appBundleSize,
              let otherSize = snapshot.otherSize,
              let totalSize = snapshot.totalSize else { return false }
        var sum: Int64 = 0
        for value in [appBundleSize, snapshot.containersSize,
                      snapshot.temporaryFilesSize, snapshot.appGroupSize,
                      snapshot.tweaksSize, otherSize] {
            guard value >= 0 else { return false }
            let result = sum.addingReportingOverflow(value)
            guard !result.overflow else { return false }
            sum = result.partialValue
        }
        return totalSize == sum
    }

    private func hasUnmeasuredBundle(_ snapshot: LCStorageBreakdown) -> Bool {
        snapshot.appItems.contains {
            $0.bundleSize == nil && !($0.appModel.appInfo is BuiltInSideStoreAppInfo)
        }
    }

    private var displayItems: [LCStorageSummaryDisplayItem] {
        guard let breakdown else {
            return []
        }

        return [
            LCStorageSummaryDisplayItem(category: .appBundle, size: breakdown.appBundleSize),
            LCStorageSummaryDisplayItem(category: .containers, size: breakdown.containersSize),
            LCStorageSummaryDisplayItem(category: .temporaryFiles, size: breakdown.temporaryFilesSize),
            LCStorageSummaryDisplayItem(category: .appGroup, size: breakdown.appGroupSize),
            LCStorageSummaryDisplayItem(category: .tweaks, size: breakdown.tweaksSize),
            LCStorageSummaryDisplayItem(category: .other, size: breakdown.otherSize)
        ]
    }

    @ViewBuilder
    private func storageRow(title: String, size: Int64?, color: Color?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(color ?? .clear)
                    .frame(width: 8, height: 8)
                    .opacity(color == nil ? 0 : 1)
                    .accessibilityHidden(true)

                Text(title)
            }

            Spacer(minLength: 12)

            Text(storageMeasurementLabel(size))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 4)
    }
}

// The scanner constructs fresh UUIDs on every pass. Identify presentation rows
// by their catalog identity instead, so an open disclosure is not replaced.
private struct StorageRowID: Hashable {
    let fields: [String]
    let occurrence: Int
}

private struct StableStorageRow<Value>: Identifiable {
    let id: StorageRowID
    let value: Value
}

private func stableStorageRows<Value>(_ values: [Value], key: (Value) -> [String]) -> [StableStorageRow<Value>] {
    var counts: [[String]: Int] = [:]
    return values.map { value in
        let fields = key(value)
        let ordinal = counts[fields, default: 0]
        counts[fields] = ordinal + 1
        return StableStorageRow(id: StorageRowID(fields: fields, occurrence: ordinal), value: value)
    }
}

private func storageAppFields(_ item: LCAppStorageItem) -> [String] {
    let info = item.appModel.appInfo
    let path = info.relativeBundlePath ?? ""
    let bundle = info.bundleIdentifier() ?? ""
    return [info.isShared ? "shared" : "local", path, bundle,
            path.isEmpty && bundle.isEmpty ? item.appModel.displayName : ""]
}

struct LCInstalledAppsSection: View {
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) var darkModeIcon = false
    let breakdown: LCStorageBreakdown?

    var body: some View {
        Section("lc.storage.installedApps".loc) {
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        if let breakdown {
            if breakdown.appItems.isEmpty {
                Text("lc.storage.noAppStorageData".loc)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(stableStorageRows(breakdown.appItems.sorted(by: storageAppPrecedes), key: storageAppFields)) { row in
                    appRow(row.value)
                }
            }
        }
    }

    private func storageAppPrecedes(_ lhs: LCAppStorageItem, _ rhs: LCAppStorageItem) -> Bool {
        switch (lhs.totalSize, rhs.totalSize) {
        case let (left?, right?) where left != right:
            return left > right
        case (nil, _?):
            return false
        case (_?, nil):
            return true
        default:
            break
        }
        let nameOrder = lhs.appModel.displayName.localizedCaseInsensitiveCompare(rhs.appModel.displayName)
        if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
        return storageAppFields(lhs).lexicographicallyPrecedes(storageAppFields(rhs))
    }

    private func appRow(_ appItem: LCAppStorageItem) -> some View {
        NavigationLink {
            LCAppStorageDetailView(appItem: appItem)
        } label: {
            HStack(spacing: 12) {
                IconImageView(icon: appItem.appModel.appInfo.iconIsDarkIcon(darkModeIcon))
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(appItem.appModel.displayName)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let lastUsedAt = appItem.appModel.appInfo.lastLaunched {
                        Text("lc.appList.sort.lastLaunched".loc + ": \(formatStorageDate(lastUsedAt))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(storageMeasurementLabel(appItem.totalSize))
                        .multilineTextAlignment(.trailing)
                    if appItem.bundleSize == nil && !(appItem.appModel.appInfo is BuiltInSideStoreAppInfo) {
                        Text("lc.storage.measuredSubtotal".loc)
                            .font(.caption)
                            .multilineTextAlignment(.trailing)
                    }
                }
                .foregroundStyle(.secondary)
                .layoutPriority(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct LCAppStorageSummaryHeaderView: View {
    let appItem: LCAppStorageItem

    @ScaledMetric(relativeTo: .title) private var iconSize: CGFloat = 58
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) var darkModeIcon = false
    
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            IconImageView(icon: appItem.appModel.appInfo.iconIsDarkIcon(darkModeIcon))
                .frame(width: iconSize, height: iconSize)

            VStack(alignment: .leading) {
                Text(appItem.appModel.displayName)
                    .font(.headline)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(appItem.appModel.version)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if let bundleIdentifier = appItem.appModel.appInfo.bundleIdentifier() {
                    Text(bundleIdentifier)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding([.leading], 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }
}

private struct LCAppStorageDetailView: View {
    let appItem: LCAppStorageItem

    var body: some View {
        Form {
            Section {
                LCAppStorageSummaryHeaderView(appItem: appItem)

                HStack(spacing: 12) {
                    Text("lc.storage.appBundle".loc)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 12)

                    Text(storageMeasurementLabel(appItem.bundleSize))
                        .strikethrough(appItem.appModel.appInfo is BuiltInSideStoreAppInfo && appItem.bundleSize != nil)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                HStack(spacing: 12) {
                    Text("lc.storage.containers".loc)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 12)

                    Text(storageMeasurementLabel(appItem.containersSize))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                if appItem.bundleSize == nil && !(appItem.appModel.appInfo is BuiltInSideStoreAppInfo) {
                    Text("lc.storage.partialMeasurement".loc)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text("lc.storage.measurementCaveat".loc)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if !appItem.containerDetails.isEmpty {
                Section("lc.storage.containers".loc) {
                    ForEach(stableStorageRows(appItem.containerDetails) { [$0.isExternalContainer ? "external" : "local", $0.name] }) { row in
                        appContainerRow(row.value)
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { Text(appItem.appModel.displayName).font(.headline) } }
    }
}

private func appContainerRow(_ container: LCAppStorageContainerItem) -> some View {
    HStack(spacing: 12) {
        Text(container.name)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)

        Spacer(minLength: 12)

        Text(storageMeasurementLabel(container.size))
            .strikethrough(container.isExternalContainer)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.trailing)
    }
    .padding(.vertical, 2)
}

private func formatStorageDate(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateStyle = .short
    formatter.timeStyle = .none
    return formatter.string(from: date)
}

private func storageMeasurementLabel(_ size: Int64?) -> String {
    guard let size, size >= 0 else { return "lc.storage.unavailable".loc }
    guard size > 0 else { return "lc.storage.emptyOrUnavailable".loc }
    return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
}
