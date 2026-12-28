//
//  MultitaskManager.swift
//  LiveContainer
//
//  Created by s s on 2026/3/20.
//

enum MultitaskMode : Int {
    case virtualWindow = 0
    case nativeWindow = 1
}

@objc class MultitaskManager : NSObject {
    static private var usingMultitaskContainers : [String] = []
    // Registration runs on whichever queue the extension request completes on,
    // while unregistration and the queries run on the main thread. Mutating a
    // Swift array from two threads at once corrupts it, so every access to the
    // list goes through this lock.
    static private let lock = NSLock()

    @objc class func registerMultitaskContainer(container: String) {
        lock.lock()
        defer { lock.unlock() }
        usingMultitaskContainers.append(container)
    }

    @objc class func unregisterMultitaskContainer(container: String) {
        lock.lock()
        defer { lock.unlock() }
        usingMultitaskContainers.removeAll(where: { c in
            return c == container
        })
    }

    @objc class func isUsing(container: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return usingMultitaskContainers.contains { c in
            return c == container
        }
    }

    @objc class func isMultitasking() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return usingMultitaskContainers.count > 0
    }
}


// Objective-C compatibility surface for LCUtils.m. Keep this declaration in a
// file that is already part of the synchronized MultitaskSupport source set.
@available(iOS 16.0, *)
extension MultitaskDockManager {
    @objc(prepareHostWindowForGuestLaunch)
    public func prepareHostWindowForGuestLaunch() -> UIWindow? {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let window = keyWindow,
              window.rootViewController != nil,
              window.windowScene != nil else {
            return nil
        }
        windowHostingView.frame = window.bounds
        return window
    }
}
