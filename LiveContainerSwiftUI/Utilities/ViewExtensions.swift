//
//  ViewExtensions.swift
//  LiveContainer
//
//  Created by s s on 2026/3/20.
//

import SwiftUI
import UniformTypeIdentifiers
import LocalAuthentication
import SafariServices
import Security
import Combine

struct SafariView: UIViewControllerRepresentable {
    let url: Binding<URL>
    func makeUIViewController(context: UIViewControllerRepresentableContext<Self>) -> SFSafariViewController {
        return SFSafariViewController(url: url.wrappedValue)
    }
    func updateUIViewController(_ uiViewController: SFSafariViewController, context: UIViewControllerRepresentableContext<SafariView>) {
        
    }
}

// https://stackoverflow.com/questions/56726663/how-to-add-a-textfield-to-alert-in-swiftui
extension View {

    public func textFieldAlert(
        isPresented: Binding<Bool>,
        title: String,
        text: Binding<String>,
        placeholder: String = "",
        action: @escaping (String?) -> Void,
        actionCancel: @escaping (String?) -> Void
    ) -> some View {
        self.modifier(TextFieldAlertModifier(isPresented: isPresented, title: title, text: text, placeholder: placeholder, action: action, actionCancel: actionCancel))
    }
    
    public func betterFileImporter(
        isPresented: Binding<Bool>,
        types : [UTType],
        multiple : Bool = false,
        callback: @escaping ([URL]) -> (),
        onDismiss: @escaping () -> Void
    ) -> some View {
        self.modifier(DocModifier(isPresented: isPresented, types: types, multiple: multiple, callback: callback, onDismiss: onDismiss))
    }
    
    func onBackground(_ f: @escaping () -> Void) -> some View {
        self.onReceive(
            NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification),
            perform: { _ in f() }
        )
    }
    
    func onForeground(_ f: @escaping () -> Void) -> some View {
        self.onReceive(
            NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification),
            perform: { _ in f() }
        )
    }
    
    func rainbow() -> some View {
        self.modifier(RainbowAnimation())
    }
    
    func navigationBarProgressBar(show: Binding<Bool>, progress: Binding<Float>) -> some View {
        self.modifier(NavigationBarProgressModifier(show: show, progress: progress))
    }
    
    func modifier<ModifiedContent: View>(@ViewBuilder body: (_ content: Self) -> ModifiedContent
    ) -> ModifiedContent {
        body(self)
    }
}

// Keep the original UIDocumentPicker / UIAlertController experience, but
// resolve its presenter from the *view's actual window*. FlekDeck presents
// Settings and Installer in a managed internal page/scene, which is not always
// SceneDelegate.window; presenting from the latter made both actions silent.
private final class LCOriginalModalWindowReference {
    weak var window: UIWindow?
}

private struct LCOriginalModalWindowAnchor: UIViewRepresentable {
    let reference: LCOriginalModalWindowReference

    func makeUIView(context: Context) -> LCOriginalModalWindowProbe {
        let view = LCOriginalModalWindowProbe()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.reference = reference
        return view
    }

    func updateUIView(_ view: LCOriginalModalWindowProbe, context: Context) {
        view.reference = reference
        view.resolve()
    }
}

private final class LCOriginalModalWindowProbe: UIView {
    weak var reference: LCOriginalModalWindowReference?
    private weak var lastWindow: UIWindow?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        resolve()
    }

    func resolve() {
        if let window {
            reference?.window = window
            lastWindow = window
        } else if reference?.window === lastWindow {
            reference?.window = nil
            lastWindow = nil
        }
    }
}

private enum LCOriginalModalPresenter {
    static func topController(in sourceWindow: UIWindow?) -> UIViewController? {
        guard let sourceWindow, !sourceWindow.isHidden,
              var controller = sourceWindow.rootViewController else { return nil }
        while let presented = controller.presentedViewController {
            guard !presented.isBeingDismissed else { return nil }
            controller = presented
        }
        guard controller.viewIfLoaded?.window === sourceWindow,
              !controller.isBeingDismissed else { return nil }
        return controller
    }

    // UIKit may still be dismissing a menu when its action fires. Allow a
    // bounded delay, then fail instead of leaving the binding stuck.
    static func present(_ modal: UIViewController,
                        reference: LCOriginalModalWindowReference,
                        isCurrent: @escaping () -> Bool,
                        onFailure: @escaping () -> Void,
                        retries: Int = 5) {
        guard isCurrent() else { return }
        guard let presenter = topController(in: reference.window),
              presenter.transitionCoordinator == nil else {
            guard retries > 0 else { onFailure(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                present(modal, reference: reference, isCurrent: isCurrent,
                        onFailure: onFailure, retries: retries - 1)
            }
            return
        }
        presenter.present(modal, animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard isCurrent(), modal.presentingViewController == nil,
                  modal.viewIfLoaded?.window == nil else { return }
            onFailure()
        }
    }
}

public struct DocModifier: ViewModifier {
    @EnvironmentObject var sceneDelegate: SceneDelegate
    @State private var docController: UIDocumentPickerViewController?
    @State private var presentationAnchor = LCOriginalModalWindowReference()
    @State private var delegate : UIDocumentPickerDelegate
    
    @Binding var isPresented: Bool

    var callback: ([URL]) -> ()
    private let onDismiss: () -> Void
    private let types : [UTType]
    private let multiple : Bool
    
    init(isPresented : Binding<Bool>, types : [UTType], multiple : Bool, callback: @escaping ([URL]) -> (), onDismiss: @escaping () -> Void) {
        self.callback = callback
        self.onDismiss = onDismiss
        self.types = types
        self.multiple = multiple
        self.delegate = Coordinator(callback: callback, onDismiss: onDismiss)
        self._isPresented = isPresented
    }

    public func body(content: Content) -> some View {
        content
            .background(LCOriginalModalWindowAnchor(reference: presentationAnchor))
            .onChange(of: isPresented) { isPresented in
                if isPresented, docController == nil {
                    let controller = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
                    controller.allowsMultipleSelection = multiple
                    controller.delegate = delegate
                    self.docController = controller
                    // A Menu tap dismisses its own UIKit presentation first.
                    // Present the original Files picker from the Installer's
                    // window on the following runloop, not the boot screen.
                    DispatchQueue.main.async {
                        LCOriginalModalPresenter.present(controller, reference: self.presentationAnchor,
                            isCurrent: { self.isPresented && self.docController === controller },
                            onFailure: {
                                guard self.isPresented, self.docController === controller else { return }
                                self.docController = nil
                                self.isPresented = false
                                onDismiss()
                            })
                    }
                } else if !isPresented, let docController = docController {
                    docController.dismiss(animated: true)
                    self.docController = nil
                }
            }
    }

    private func shutdown() {
        isPresented = false
        docController = nil
    }
    
    class Coordinator: NSObject, UIDocumentPickerDelegate {
        var callback: ([URL]) -> ()
        private let onDismiss: () -> Void
        
        init(callback: @escaping ([URL]) -> Void, onDismiss: @escaping () -> Void) {
            self.callback = callback
            self.onDismiss = onDismiss
        }
        
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            callback(urls)
            onDismiss()
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onDismiss()
        }
    }

}

public struct TextFieldAlertModifier: ViewModifier {
    @EnvironmentObject var sceneDelegate: SceneDelegate
    @State private var alertController: UIAlertController?
    @State private var presentationAnchor = LCOriginalModalWindowReference()

    @Binding var isPresented: Bool

    let title: String
    let text: Binding<String>
    let placeholder: String
    let action: (String?) -> Void
    let actionCancel: (String?) -> Void

    public func body(content: Content) -> some View {
        content
            .background(LCOriginalModalWindowAnchor(reference: presentationAnchor))
            .onChange(of: isPresented) { isPresented in
                if isPresented, alertController == nil {
                    let alertController = makeAlertController()
                    self.alertController = alertController
                    DispatchQueue.main.async {
                        LCOriginalModalPresenter.present(alertController, reference: self.presentationAnchor,
                            isCurrent: { self.isPresented && self.alertController === alertController },
                            onFailure: {
                                guard self.isPresented, self.alertController === alertController else { return }
                                self.alertController = nil
                                self.isPresented = false
                                self.actionCancel(nil)
                            })
                    }
                } else if !isPresented, let alertController = alertController {
                    alertController.dismiss(animated: true)
                    self.alertController = nil
                }
            }
    }

    private func makeAlertController() -> UIAlertController {
        let controller = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        controller.addTextField {
            $0.placeholder = self.placeholder
            $0.text = self.text.wrappedValue
            $0.clearButtonMode = .always
        }
        controller.addAction(UIAlertAction(title: "lc.common.cancel".loc, style: .cancel) { _ in
            self.actionCancel(nil)
            shutdown()
        })
        controller.addAction(UIAlertAction(title: "lc.common.ok".loc, style: .default) { _ in
            self.action(controller.textFields?.first?.text)
            shutdown()
        })
        return controller
    }

    private func shutdown() {
        isPresented = false
        alertController = nil
    }

}

struct NavigationBarProgressModifier: ViewModifier {
    @Binding var show: Bool
    @Binding var progress: Float

    func body(content: Content) -> some View {
        content
            .background(NavigationBarProgressView(show: $show, progress: $progress))
    }
}

private struct NavigationBarProgressView: UIViewControllerRepresentable {
    @Binding var show: Bool
    @Binding var progress: Float

    func makeUIViewController(context: Context) -> ProgressInjectorViewController {
        ProgressInjectorViewController(progress: progress)
    }

    func updateUIViewController(_ uiViewController: ProgressInjectorViewController, context: Context) {
        uiViewController.updateProgress(!show, progress)
    }

    class ProgressInjectorViewController: UIViewController {
        private var progressView: UIProgressView?

        init(progress: Float) {
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            injectProgressView()
        }

        func updateProgress(_ hidden: Bool, _ progress: Float) {
            progressView?.setProgress(progress, animated: false)
            progressView?.isHidden = hidden
        }

        private func injectProgressView() {
            guard let navigationBar = self.navigationController?.navigationBar, progressView == nil else { return }

            let barProgress = UIProgressView(progressViewStyle: .bar)
            barProgress.translatesAutoresizingMaskIntoConstraints = false
            var contentView : UIView? = nil
            for curView in navigationBar.subviews {
                if NSStringFromClass(curView.classForCoder) == "_UINavigationBarContentView" ||
                    NSStringFromClass(curView.classForCoder) == "UIKit.NavigationBarContentView" {
                    contentView = curView
                    break
                }
            }
            if let contentView {
                contentView.addSubview(barProgress)
                NSLayoutConstraint.activate([
                    barProgress.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                    barProgress.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                    barProgress.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
                ])
            }
            self.progressView = barProgress
        }

    }
}

// https://kieranb662.github.io/blog/2020/04/15/Rainbow
struct RainbowAnimation: ViewModifier {
    // 1
    @State var isOn: Bool = false
    let hueColors = stride(from: 0, to: 1, by: 0.01).map {
        Color(hue: $0, saturation: 1, brightness: 1)
    }
    // 2
    var duration: Double = 4
    var animation: Animation {
        Animation
            .linear(duration: duration)
            .repeatForever(autoreverses: false)
    }

    func body(content: Content) -> some View {
    // 3
        let gradient = LinearGradient(gradient: Gradient(colors: hueColors+hueColors), startPoint: .leading, endPoint: .trailing)
        return content.overlay(GeometryReader { proxy in
            ZStack {
                gradient
    // 4
                    .frame(width: 2*proxy.size.width)
    // 5
                    .offset(x: self.isOn ? -proxy.size.width : 0)
            }
        })
    // 6
        .onAppear {
            withAnimation(self.animation) {
                self.isOn = true
            }
        }
        .mask(content)
    }
}

struct BasicButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

struct ActivityViewController: UIViewControllerRepresentable {
    var activityItems: [Any]
    var applicationActivities: [UIActivity]? = nil

    func makeUIViewController(context: UIViewControllerRepresentableContext<ActivityViewController>) -> UIActivityViewController {
        return UIActivityViewController(activityItems: activityItems, applicationActivities: applicationActivities)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: UIViewControllerRepresentableContext<ActivityViewController>) {}
}

private class SizedHostingController<Content: View>: UIHostingController<Content> {
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        let size = sizeThatFits(in: UIView.layoutFittingCompressedSize)
        if preferredContentSize != size {
            preferredContentSize = size
        }
    }
}

struct IconImageView: View {
    var icon: UIImage
    
    var body: some View {
        GeometryReader { g in
            Image(uiImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: g.size.width * 0.2237, style: .continuous))
        }
    }
}


/// Covers buttons, interactive dismissal, a replacement error, and presenter teardown.
private final class LCConfirmationResolution: NSObject, UIAdaptivePresentationControllerDelegate {
    @MainActor static let pending = NSMapTable<UIViewController, LCConfirmationResolution>.weakToWeakObjects()
    var selected: Bool?
    private var continuation: CheckedContinuation<Bool?, Never>?

    init(_ continuation: CheckedContinuation<Bool?, Never>) {
        self.continuation = continuation
    }

    func finish(_ value: Bool?) {
        let pending = continuation
        continuation = nil
        pending?.resume(returning: value)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        finish(selected)
    }

    deinit { continuation?.resume(returning: selected) }
}

extension UIViewController {
    func presentConfirmation(
        title: String,
        message: String,
        confirmTitle: String,
        cancelTitle: String
    ) async -> Bool? {
        guard viewIfLoaded?.window != nil, presentedViewController == nil else {
            return nil
        }

        return await withCheckedContinuation { continuation in
            let resolution = LCConfirmationResolution(continuation)
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            let finish: (Bool) -> Void = { [weak alert] choice in
                resolution.selected = choice
                guard let alert, alert.presentingViewController != nil else {
                    resolution.finish(choice)
                    return
                }
                alert.dismiss(animated: true) { resolution.finish(choice) }
            }
            alert.addAction(UIAlertAction(title: confirmTitle, style: .destructive) { _ in finish(true) })
            alert.addAction(UIAlertAction(title: cancelTitle, style: .cancel) { _ in finish(false) })
            LCConfirmationResolution.pending.setObject(resolution, forKey: alert)
            present(alert, animated: true)
            alert.presentationController?.delegate = resolution
        }
    }

    func showError(_ message: String) {
        guard viewIfLoaded?.window != nil else {
            return
        }

        let presentError = { [weak self] in
            guard let self else {
                return
            }
            let alert = UIAlertController(title: "lc.common.error".loc, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "lc.common.ok".loc, style: .default))
            alert.addAction(UIAlertAction(title: "lc.common.copy".loc, style: .default) { _ in
                UIPasteboard.general.string = message
            })
            self.present(alert, animated: true)
        }

        if let presentedViewController {
            let resolution = LCConfirmationResolution.pending.object(forKey: presentedViewController)
            presentedViewController.dismiss(animated: true) {
                resolution?.finish(resolution?.selected)
                presentError()
            }
        } else {
            presentError()
        }
    }
}
