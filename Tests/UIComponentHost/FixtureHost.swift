import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Standalone fixture adapters. Never access another app's data or App Group.
enum LCUtils { static let appGroupUserDefault = UserDefaults.standard }
enum FlekDeckKeys {
    static let cardStyleGlass = "FlekCardStyleGlass"
    static let showAppCardBackgrounds = "FlekShowAppCardBackgrounds"
}
enum FlekEditBadge { case none, remove }
extension String {
    var loc: String {
        switch self {
        case "lc.common.cancel": return "Cancel"
        case "lc.common.ok": return "OK"
        default: return self
        }
    }
}

// A real but unrelated window behind the active fixture window. This makes
// wrong-window modal routing observable, without needing production scenes.
final class SceneDelegate: ObservableObject {
    private(set) var window: UIWindow?
    @Published private(set) var decoyReady = false

    func attachDecoy(behind active: UIWindow) {
        guard window == nil, let scene = active.windowScene else { return }
        let decoy = UIWindow(windowScene: scene)
        let controller = UIViewController()
        controller.view.backgroundColor = .systemOrange
        decoy.rootViewController = controller
        decoy.windowLevel = UIWindow.Level(rawValue: active.windowLevel.rawValue - 1)
        window = decoy
        decoy.isHidden = false // deliberately not key
        decoyReady = true
    }
}

private struct FixtureWindowProbe: UIViewRepresentable {
    let onResolve: (UIWindow) -> Void
    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.onResolve = onResolve
        return view
    }
    func updateUIView(_ view: Probe, context: Context) {
        view.onResolve = onResolve
        view.resolve()
    }
    final class Probe: UIView {
        var onResolve: ((UIWindow) -> Void)?
        override func didMoveToWindow() { super.didMoveToWindow(); resolve() }
        func resolve() {
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                self.onResolve?(window)
            }
        }
    }
}

@main struct FixtureHostApp: App {
    @StateObject private var scene = SceneDelegate()
    init() {
        if ProcessInfo.processInfo.arguments.contains("--reset-card-fixture") {
            UserDefaults.standard.removeObject(forKey: FlekDeckKeys.showAppCardBackgrounds)
            UserDefaults.standard.removeObject(forKey: FlekDeckKeys.cardStyleGlass)
        }
    }
    var body: some Scene {
        WindowGroup { FixtureScreen().environmentObject(scene) }
    }
}

private struct FixtureScreen: View {
    @EnvironmentObject private var scene: SceneDelegate
    @AppStorage(FlekDeckKeys.showAppCardBackgrounds, store: LCUtils.appGroupUserDefault)
    private var backgrounds = true
    @State private var taps = 0
    @State private var showAlert = false
    @State private var draft = ""
    @State private var accepted = "none"
    @State private var acceptedCount = 0
    @State private var cancelledCount = 0
    @State private var showPicker = false
    @State private var pickerDismissals = 0
    @State private var pickerSelections = 0

    var body: some View {
        VStack(spacing: 18) {
            Text("FlekDeck isolated UI components").font(.headline)
            Toggle("Show App Card Backgrounds", isOn: $backgrounds)
                .accessibilityIdentifier("fixture-background-toggle")
                .padding(.horizontal)
            Button { taps += 1 } label: {
                FlekAppCard(title: "Fixture Notes", isNew: true) {
                    RoundedRectangle(cornerRadius: 17)
                        .fill(Color.indigo.gradient)
                        .overlay(Image(systemName: "note.text").font(.title).foregroundStyle(.white))
                }
            }
            .buttonStyle(.plain)
            .frame(width: 210)
            .accessibilityIdentifier("fixture-card")
            Text("Card taps: \(taps)").accessibilityIdentifier("tap-count")
            Text(scene.decoyReady ? "Alternate window ready" : "Waiting for alternate window")
                .accessibilityIdentifier("window-ready")
            Menu("Fixture menu") {
                Button("Open note dialog") { draft = ""; showAlert = true }
                Button("Open text picker") { showPicker = true }
            }
            .accessibilityIdentifier("fixture-menu")
            Text("Accepted: \(accepted) (\(acceptedCount))").accessibilityIdentifier("accepted-result")
            Text("Cancelled: \(cancelledCount)").accessibilityIdentifier("cancelled-result")
            Text("Picker dismissals: \(pickerDismissals), selections: \(pickerSelections)")
                .accessibilityIdentifier("picker-result")
        }
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            LinearGradient(colors: [.blue.opacity(0.32), .pink.opacity(0.22), .mint.opacity(0.18)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
        }
        .background(FixtureWindowProbe { scene.attachDecoy(behind: $0) })
        .modifier(TextFieldAlertModifier(
            isPresented: $showAlert, title: "Fixture note", text: $draft,
            placeholder: "Enter a note", action: { value in
                accepted = value ?? "nil"
                acceptedCount += 1
                showAlert = false
            }, actionCancel: { _ in
                cancelledCount += 1
                showAlert = false
            }))
        .modifier(DocModifier(
            isPresented: $showPicker, types: [UTType.plainText], multiple: false,
            callback: { urls in pickerSelections += urls.count },
            onDismiss: { pickerDismissals += 1; showPicker = false }))
    }
}
