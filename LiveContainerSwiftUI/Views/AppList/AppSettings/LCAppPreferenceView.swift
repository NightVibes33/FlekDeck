//
//  LCAppPreferenceView.swift
//  LiveContainerSwiftUI
//
//  Settings-bundle renderer for guest applications.
//

import SwiftUI
import UIKit

protocol LCAppPreferencesDelegate {
    func get(key: String) -> AnyHashable?
    func set(key: String, val: AnyHashable?)
    func localize(_ key: String) -> String
}

private func preferenceAnyHashable(_ value: Any?) -> AnyHashable? {
    if let value = value as? AnyHashable { return value }
    if let value = value as? NSNumber { return AnyHashable(value) }
    return nil
}

private func preferenceFloat(_ value: Any?) -> Float? {
    if let value = value as? Float { return value }
    if let value = value as? Double { return Float(value) }
    if let value = value as? Int { return Float(value) }
    if let value = value as? NSNumber { return value.floatValue }
    return nil
}

private func preferenceString(_ value: Any?) -> String? {
    if let value = value as? String { return value }
    if let value = value as? NSNumber { return value.stringValue }
    return nil
}

struct PSTextField: View {
    let title: String
    let key: String
    let defaultValue: String?
    let delegate: LCAppPreferencesDelegate
    @State private var val: String

    private var isSecure: Bool {
        let normalized = key.lowercased()
        return ["password", "passcode", "secret", "token", "privatekey", "private_key"]
            .contains { normalized.contains($0) }
    }

    init(title: String, key: String, defaultValue: String?, delegate: LCAppPreferencesDelegate) {
        self.title = title
        self.key = key
        self.defaultValue = defaultValue
        self.delegate = delegate
        _val = State(initialValue: delegate.get(key: key) as? String ?? defaultValue ?? "")
    }

    var body: some View {
        HStack {
            Text(delegate.localize(title))
            Spacer()
            Group {
                if isSecure {
                    SecureField("", text: $val)
                } else {
                    TextField("", text: $val)
                }
            }
            .multilineTextAlignment(.trailing)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(key.lowercased().contains("url") ? .URL
                          : key.lowercased().contains("email") ? .emailAddress
                          : .default)
            .onChange(of: val) { newValue in
                delegate.set(key: key, val: AnyHashable(newValue))
            }
            .onSubmit {
                delegate.set(key: key, val: AnyHashable(val))
            }
        }
    }
}

struct PSTitleValue: View {
    let title: String
    let key: String
    let defaultValue: AnyHashable
    let values: [AnyHashable]?
    let titles: [String]?
    let displayValue: String
    let delegate: LCAppPreferencesDelegate

    init(title: String, key: String, defaultValue: AnyHashable,
         values: [AnyHashable]?, titles: [String]?, delegate: LCAppPreferencesDelegate) {
        self.title = title
        self.key = key
        self.defaultValue = defaultValue
        self.values = values
        self.titles = titles
        self.delegate = delegate

        let current = delegate.get(key: key) ?? defaultValue
        if let values, let titles, values.count == titles.count,
           let index = values.firstIndex(of: current) ?? values.firstIndex(of: defaultValue) {
            displayValue = delegate.localize(titles[index])
        } else {
            displayValue = preferenceString(current) ?? String(describing: current)
        }
    }

    var body: some View {
        HStack {
            Text(delegate.localize(title))
            Spacer()
            Text(displayValue)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

struct PSMultiValue: View {
    let title: String
    let key: String
    let defaultValue: AnyHashable
    let values: [AnyHashable]
    let titles: [String]
    let isRadio: Bool
    let delegate: LCAppPreferencesDelegate
    @State private var realValue: AnyHashable

    init(title: String, key: String, defaultValue: AnyHashable,
         values: [AnyHashable], titles: [String], isRadio: Bool = false,
         delegate: LCAppPreferencesDelegate) {
        self.title = title
        self.key = key
        self.defaultValue = defaultValue
        self.values = values
        self.titles = titles
        self.isRadio = isRadio
        self.delegate = delegate
        let current = delegate.get(key: key) ?? defaultValue
        _realValue = State(initialValue: values.contains(current) ? current : (values.first ?? defaultValue))
    }

    @ViewBuilder
    private var picker: some View {
        Picker(delegate.localize(title), selection: $realValue) {
            ForEach(values.indices, id: \.self) { index in
                Text(delegate.localize(titles[index]))
                    .tag(values[index])
            }
        }
    }

    var body: some View {
        Group {
            if isRadio {
                picker.pickerStyle(.inline)
            } else {
                picker
            }
        }
        .onChange(of: realValue) { newValue in
            delegate.set(key: key, val: newValue)
        }
    }
}

struct PSToggleSwitch: View {
    let title: String
    let key: String
    let defaultValue: AnyHashable
    let trueValue: AnyHashable
    let falseValue: AnyHashable
    let delegate: LCAppPreferencesDelegate
    @State private var realValue: Bool

    init(title: String, key: String, defaultValue: AnyHashable,
         trueValue: AnyHashable?, falseValue: AnyHashable?,
         delegate: LCAppPreferencesDelegate) {
        self.title = title
        self.key = key
        self.defaultValue = defaultValue
        self.delegate = delegate
        self.trueValue = trueValue ?? AnyHashable(true)
        self.falseValue = falseValue ?? AnyHashable(false)
        let current = delegate.get(key: key) ?? defaultValue
        _realValue = State(initialValue: current == self.trueValue)
    }

    var body: some View {
        Toggle(delegate.localize(title), isOn: $realValue)
            .onChange(of: realValue) { newValue in
                delegate.set(key: key, val: newValue ? trueValue : falseValue)
            }
    }
}

struct PSSlider: View {
    let title: String?
    let key: String
    let defaultValue: Float
    let minimumValue: Float
    let maximumValue: Float
    let delegate: LCAppPreferencesDelegate
    @State private var realValue: Float

    init(title: String? = nil, key: String, defaultValue: Float,
         minimumValue: Float, maximumValue: Float,
         delegate: LCAppPreferencesDelegate) {
        self.title = title
        self.key = key
        self.defaultValue = defaultValue
        self.minimumValue = min(minimumValue, maximumValue)
        self.maximumValue = max(minimumValue, maximumValue)
        self.delegate = delegate
        let current = preferenceFloat(delegate.get(key: key)) ?? defaultValue
        _realValue = State(initialValue: min(max(current, self.minimumValue), self.maximumValue))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title, !title.isEmpty {
                Text(delegate.localize(title))
            }
            HStack {
                Slider(value: $realValue, in: minimumValue...maximumValue)
                    .onChange(of: realValue) { newValue in
                        delegate.set(key: key, val: AnyHashable(newValue))
                    }
                Text(String(format: "%.2f", realValue))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 48, alignment: .trailing)
            }
        }
    }
}

struct PSChildPane: View {
    let title: String
    let rootPlistUrl: URL
    let bundleId: String
    let settingsBundle: Bundle
    let containerURL: URL
    let delegate: LCAppPreferencesDelegate

    var body: some View {
        if FileManager.default.fileExists(atPath: rootPlistUrl.path) {
            NavigationLink {
                AppPreferencePageView(
                    preferencePlistURL: rootPlistUrl,
                    bundleId: bundleId,
                    containerURL: containerURL,
                    settingsBundle: settingsBundle
                )
                .navigationTitle(delegate.localize(title))
            } label: {
                Text(delegate.localize(title))
            }
        } else {
            HStack {
                Text(delegate.localize(title))
                Spacer()
                Text("lc.settings.preferenceMissing".loc)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct PSGroup: View {
    let children: [AnyView]
    let title: String?
    let footerText: String?
    let delegate: LCAppPreferencesDelegate

    var body: some View {
        Section {
            ForEach(children.indices, id: \.self) { index in
                children[index]
            }
        } header: {
            if let title, !title.isEmpty {
                Text(delegate.localize(title))
            }
        } footer: {
            if let footerText, !footerText.isEmpty {
                Text(delegate.localize(footerText))
            }
        }
    }
}

private struct PSUnsupportedSpecifier: View {
    let type: String
    let title: String?
    let delegate: LCAppPreferencesDelegate

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(delegate.localize(title ?? type))
            Text("lc.settings.unsupportedPreferenceType %@".localizeWithFormat(type))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

struct AppPreferencePageView: View {
    let preferencePlistURL: URL
    @State private var children: [AnyView]
    @State private var errorInfo: String?

    init(preferencePlistURL: URL, bundleId: String, containerURL: URL, settingsBundle: Bundle) {
        self.preferencePlistURL = preferencePlistURL
        _children = State(initialValue: [])
        _errorInfo = State(initialValue: nil)

        guard let dict = NSMutableDictionary(contentsOf: preferencePlistURL) else {
            _errorInfo = State(initialValue: "lc.settings.preferenceLoadFailed".loc)
            return
        }
        guard let items = dict["PreferenceSpecifiers"] as? [[String: Any]] else {
            _errorInfo = State(initialValue: "lc.settings.preferenceSpecifiersMissing".loc)
            return
        }

        let suiteName = dict["ApplicationGroupContainerIdentifier"] as? String ?? bundleId
        let stringTable = dict["StringsTable"] as? String
        let userDefaults = UserDefaults()._init(withSuiteName: suiteName, container: containerURL)!
        let delegate = AppPreferenceModel(settingsBundle: settingsBundle, userDefaults: userDefaults, table: stringTable)

        var views: [AnyView] = []
        var currentGroup: [String: Any]?
        var groupChildren: [AnyView] = []

        for item in items {
            let type = item["Type"] as? String ?? "Unknown"
            let title = item["Title"] as? String
            var view: AnyView?

            switch type {
            case "PSTitleValueSpecifier":
                guard let key = item["Key"] as? String,
                      let defaultValue = preferenceAnyHashable(item["DefaultValue"]) else {
                    view = AnyView(PSUnsupportedSpecifier(type: type, title: title, delegate: delegate))
                    break
                }
                let values = (item["Values"] as? [Any])?.compactMap(preferenceAnyHashable)
                let titles = item["Titles"] as? [String]
                view = AnyView(PSTitleValue(
                    title: title ?? key, key: key, defaultValue: defaultValue,
                    values: values, titles: titles, delegate: delegate
                ))

            case "PSTextFieldSpecifier":
                guard let key = item["Key"] as? String else {
                    view = AnyView(PSUnsupportedSpecifier(type: type, title: title, delegate: delegate))
                    break
                }
                view = AnyView(PSTextField(
                    title: title ?? key, key: key,
                    defaultValue: preferenceString(item["DefaultValue"]),
                    delegate: delegate
                ))

            case "PSMultiValueSpecifier", "PSRadioGroupSpecifier":
                guard let key = item["Key"] as? String,
                      let defaultValue = preferenceAnyHashable(item["DefaultValue"]),
                      let values = (item["Values"] as? [Any])?.compactMap(preferenceAnyHashable),
                      let titles = item["Titles"] as? [String],
                      !values.isEmpty, values.count == titles.count else {
                    view = AnyView(PSUnsupportedSpecifier(type: type, title: title, delegate: delegate))
                    break
                }
                view = AnyView(PSMultiValue(
                    title: title ?? key, key: key, defaultValue: defaultValue,
                    values: values, titles: titles,
                    isRadio: type == "PSRadioGroupSpecifier", delegate: delegate
                ))

            case "PSToggleSwitchSpecifier":
                guard let key = item["Key"] as? String,
                      let defaultValue = preferenceAnyHashable(item["DefaultValue"]) else {
                    view = AnyView(PSUnsupportedSpecifier(type: type, title: title, delegate: delegate))
                    break
                }
                view = AnyView(PSToggleSwitch(
                    title: title ?? key, key: key, defaultValue: defaultValue,
                    trueValue: preferenceAnyHashable(item["TrueValue"]),
                    falseValue: preferenceAnyHashable(item["FalseValue"]),
                    delegate: delegate
                ))

            case "PSSliderSpecifier":
                guard let key = item["Key"] as? String,
                      let defaultValue = preferenceFloat(item["DefaultValue"]),
                      let minimumValue = preferenceFloat(item["MinimumValue"]),
                      let maximumValue = preferenceFloat(item["MaximumValue"]) else {
                    view = AnyView(PSUnsupportedSpecifier(type: type, title: title, delegate: delegate))
                    break
                }
                view = AnyView(PSSlider(
                    title: title, key: key, defaultValue: defaultValue,
                    minimumValue: minimumValue, maximumValue: maximumValue, delegate: delegate
                ))

            case "PSChildPaneSpecifier":
                guard let file = item["File"] as? String else {
                    view = AnyView(PSUnsupportedSpecifier(type: type, title: title, delegate: delegate))
                    break
                }
                let fileURL = preferencePlistURL.deletingLastPathComponent()
                    .appendingPathComponent(file).appendingPathExtension("plist")
                view = AnyView(PSChildPane(
                    title: title ?? file, rootPlistUrl: fileURL, bundleId: bundleId,
                    settingsBundle: settingsBundle, containerURL: containerURL, delegate: delegate
                ))

            case "PSGroupSpecifier":
                if let currentGroup {
                    views.append(AnyView(PSGroup(
                        children: groupChildren,
                        title: currentGroup["Title"] as? String,
                        footerText: currentGroup["FooterText"] as? String,
                        delegate: delegate
                    )))
                    groupChildren = []
                }
                currentGroup = item
                continue

            default:
                view = AnyView(PSUnsupportedSpecifier(type: type, title: title, delegate: delegate))
            }

            guard let view else { continue }
            if currentGroup == nil {
                views.append(view)
            } else {
                groupChildren.append(view)
            }
        }

        if let currentGroup {
            views.append(AnyView(PSGroup(
                children: groupChildren,
                title: currentGroup["Title"] as? String,
                footerText: currentGroup["FooterText"] as? String,
                delegate: delegate
            )))
        }
        _children = State(initialValue: views)
    }

    var body: some View {
        Form {
            if let errorInfo {
                Text(errorInfo)
                    .foregroundStyle(.red)
            }
            ForEach(children.indices, id: \.self) { index in
                children[index]
            }
        }
    }
}

final class AppPreferenceModel: LCAppPreferencesDelegate {
    let settingsBundle: Bundle
    let userDefaults: UserDefaults
    let table: String?

    init(settingsBundle: Bundle, userDefaults: UserDefaults, table: String?) {
        self.settingsBundle = settingsBundle
        self.userDefaults = userDefaults
        self.table = table
    }

    private var englishBundle: Bundle? {
        guard let path = settingsBundle.path(forResource: "en", ofType: "lproj") else { return nil }
        return Bundle(path: path)
    }

    func get(key: String) -> AnyHashable? {
        preferenceAnyHashable(userDefaults.object(forKey: key))
    }

    func set(key: String, val: AnyHashable?) {
        if let val {
            userDefaults.set(val, forKey: key)
        } else {
            userDefaults.removeObject(forKey: key)
        }
    }

    func localize(_ key: String) -> String {
        let localized = NSLocalizedString(key, tableName: table, bundle: settingsBundle, comment: "")
        if localized != key { return localized }

        if let englishBundle {
            let fallback = englishBundle.localizedString(forKey: key, value: nil, table: table)
            if fallback != key { return fallback }
        }
        return key
    }
}

struct AppPreferenceView: View {
    let rootPlistUrl: URL
    let bundleId: String
    let settingsBundle: Bundle
    let containerURL: URL

    init(bundleId: String, settingsBundle: Bundle, containerURL: URL) {
        self.bundleId = bundleId
        self.settingsBundle = settingsBundle
        self.containerURL = containerURL
        rootPlistUrl = settingsBundle.bundleURL.appendingPathComponent("Root.plist")
    }

    var body: some View {
        AppPreferencePageView(
            preferencePlistURL: rootPlistUrl,
            bundleId: bundleId,
            containerURL: containerURL,
            settingsBundle: settingsBundle
        )
    }
}
