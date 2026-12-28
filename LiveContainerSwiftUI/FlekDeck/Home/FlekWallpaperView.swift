//
//  FlekWallpaperView.swift
//  LiveContainerSwiftUI
//
//  Renders the home screen wallpaper. Supports a bundled wallpaper, a built-in
//  gradient preset, or a user-picked photo stored in the app group.
//

import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO

/// A selectable wallpaper. Persisted as a single string descriptor:
///   - "asset:<name>"     bundled image asset
///   - "gradient:<id>"    built-in gradient preset
/// Photo wallpapers are tracked separately via `FlekDeckKeys.wallpaperPhoto`.
enum FlekWallpaper: Identifiable, Equatable {
    case asset(String)
    case gradient(String, [Color])

    var id: String {
        switch self {
        case .asset(let n): return "asset:\(n)"
        case .gradient(let g, _): return "gradient:\(g)"
        }
    }

    static let defaultDescriptor = "asset:wallpaper0"

    static let collection: [FlekWallpaper] = [
        .asset("wallpaper0"),
        .asset("FlekWallpaperDefault"),
        .asset("wallpaper1"),
        .asset("wallpaper2"),
        .asset("wallpaper3"),
        .asset("wallpaper4"),
        .asset("wallpaper5"),
        .asset("wallpaper6"),
        .asset("wallpaper7"),
        .asset("wallpaper8"),
        .asset("wallpaper9"),
        .asset("wallpaper10"),
        .asset("wallpaper11"),
        .asset("wallpaper12"),
        .asset("wallpaper13"),
        .asset("wallpaper14"),
        .gradient("sunset", [Color(red: 1.0, green: 0.45, blue: 0.45), Color(red: 0.6, green: 0.2, blue: 0.6)]),
        .gradient("ocean", [Color(red: 0.20, green: 0.55, blue: 0.95), Color(red: 0.05, green: 0.20, blue: 0.45)]),
        .gradient("mint", [Color(red: 0.35, green: 0.85, blue: 0.70), Color(red: 0.10, green: 0.45, blue: 0.55)]),
        .gradient("dusk", [Color(red: 0.35, green: 0.30, blue: 0.55), Color(red: 0.10, green: 0.10, blue: 0.20)]),
        .gradient("peach", [Color(red: 1.0, green: 0.75, blue: 0.55), Color(red: 0.95, green: 0.45, blue: 0.55)]),
        .gradient("graphite", [Color(red: 0.30, green: 0.30, blue: 0.33), Color(red: 0.08, green: 0.08, blue: 0.10)]),
    ]

    static func from(descriptor: String) -> FlekWallpaper {
        // Never render a saved string as an arbitrary asset name. Removed/invalid
        // descriptors get the same default used for a fresh installation.
        collection.first { $0.id == descriptor } ?? .asset("wallpaper0")
    }

    var accessibilityName: String {
        switch self {
        case .gradient(let id, _):
            return NSLocalizedString(id.capitalized, comment: "Wallpaper gradient")
        case .asset(let name):
            if name == "FlekWallpaperDefault" { return NSLocalizedString("Default wallpaper", comment: "") }
            let number = Int(name.dropFirst("wallpaper".count)) ?? 0
            return String.localizedStringWithFormat(NSLocalizedString("Wallpaper %d", comment: "Built-in wallpaper number"), Int32(number + 1))
        }
    }

    @MainActor func thumbnail() -> some View {
        FlekWallpaperSurface(wallpaper: self, photo: "", maxPixel: FlekWallpaperImages.thumbnailMaxPixel)
    }

    @MainActor func fullSize() -> some View {
        FlekWallpaperSurface(wallpaper: self, photo: "", maxPixel: FlekWallpaperImages.screenMaxPixel)
    }
}

// MARK: - Downsampling

enum FlekWallpaperImages {
    static let thumbnailMaxPixel: CGFloat = 600
    @MainActor static var screenMaxPixel: CGFloat {
        let b = UIScreen.main.nativeBounds
        return max(b.width, b.height)
    }

    // All work is performed against immutable asset names, or UUID-named photos.
    // Bounded by decoded pixel cost; NSCache is safe across concurrent tasks.
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        cache.countLimit = 48
        return cache
    }()

    static func clearAssetCache() { cache.removeAllObjects() }

    static func asset(named name: String, maxPixel: CGFloat) -> UIImage? {
        let px = max(1, Int(maxPixel.rounded(.up)))
        let key = "asset:\(name):\(px)" as NSString
        if let image = cache.object(forKey: key) { return image }
        guard let original = UIImage(named: name) else { return nil }
        let longest = max(original.size.width, original.size.height) * original.scale
        guard longest > 0 else { return nil }
        let result: UIImage
        if longest > CGFloat(px) {
            let ratio = CGFloat(px) / max(original.size.width, original.size.height)
            let target = CGSize(width: max(1, original.size.width * ratio),
                                height: max(1, original.size.height * ratio))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let renderer = UIGraphicsImageRenderer(size: target, format: format)
            result = renderer.image { _ in original.draw(in: CGRect(origin: .zero, size: target)) }
        } else {
            result = original.preparingForDisplay() ?? original
        }
        insert(result, key: key)
        return result
    }

    static func photo(named name: String, maxPixel: CGFloat) -> UIImage? {
        guard FlekWallpaperStore.isManagedName(name),
              let url = FlekWallpaperStore.regularPhotoURL(named: name) else { return nil }
        let px = max(1, Int(maxPixel.rounded(.up)))
        let key = "photo:\(name):\(px)" as NSString
        if let image = cache.object(forKey: key) { return image }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let result = downsample(source, maxPixel: CGFloat(px)) else { return nil }
        insert(result, key: key)
        return result
    }

    private static func insert(_ image: UIImage, key: NSString) {
        let bytes = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        cache.setObject(image, forKey: key, cost: bytes)
    }

    static func downsample(_ source: CGImageSource, maxPixel: CGFloat) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(maxPixel.rounded(.up)))
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    // Photo (if usable) wins. Both Home and its blur call this exact resolver.
    // A missing file falls through to the selected descriptor. Gradient
    // backgrounds draw natively unless a bounded bitmap is needed for the blur.
    static func resolvedImage(wallpaper: FlekWallpaper, photo: String, maxPixel: CGFloat,
                              gradientSize: CGSize? = nil) -> UIImage? {
        if !photo.isEmpty, let image = self.photo(named: photo, maxPixel: maxPixel) { return image }
        switch wallpaper {
        case .asset(let name):
            return asset(named: name, maxPixel: maxPixel) ?? asset(named: "wallpaper0", maxPixel: maxPixel)
        case .gradient(_, let colors):
            guard let size = gradientSize else { return nil }
            return renderGradient(colors: colors, size: size, maxPixel: maxPixel)
        }
    }
}

private enum FlekBlurImageCache {
    static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 8
        return cache
    }()
}

/// Budget expensive wallpaper renders serially. A plain detached task per
/// tile doesn't inherit cancellation, so a rapid scroll can decode every
/// 20 MB asset simultaneously even after the picker is dismissed. The actor
/// runs off the UI actor, inherits cancellation and skips queued cancelled work.
private actor FlekWallpaperRenderer {
    static let shared = FlekWallpaperRenderer()

    func image(wallpaper: FlekWallpaper, photo: String, maxPixel: CGFloat) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool {
            FlekWallpaperImages.resolvedImage(wallpaper: wallpaper, photo: photo, maxPixel: maxPixel)
        }
    }

    func blurredImage(wallpaper: FlekWallpaper, photo: String, maxPixel: CGFloat,
                      size: CGSize, radius: CGFloat, displayPixels: CGFloat, key: String) -> UIImage? {
        guard !Task.isCancelled, displayPixels > 0 else { return nil }
        // Don't let a previously cached blur outlive a deleted photo while
        // the background has already fallen back to the bundled wallpaper.
        let mayUseCache = photo.isEmpty || FlekWallpaperStore.regularPhotoURL(named: photo) != nil
        if mayUseCache, let cached = FlekBlurImageCache.images.object(forKey: key as NSString) {
            return cached
        }
        let result: UIImage? = autoreleasepool {
            guard let source = FlekWallpaperImages.resolvedImage(wallpaper: wallpaper, photo: photo,
                                                               maxPixel: maxPixel,
                                                               gradientSize: size),
                  !Task.isCancelled else { return nil }
            let sourcePixels = max(source.size.width, source.size.height) * source.scale
            return ciGaussianBlur(source, radius: radius * min(1, sourcePixels / displayPixels))
        }
        if mayUseCache, let result { FlekBlurImageCache.images.setObject(result, forKey: key as NSString) }
        return result
    }
}

struct FlekWallpaperSurface: View {
    let wallpaper: FlekWallpaper
    let photo: String
    let maxPixel: CGFloat

    @State private var loaded: (key: String, image: UIImage)?
    private var key: String { "\(wallpaper.id)|\(photo)|\(Int(maxPixel))" }

    var body: some View {
        ZStack {
            if case .gradient(_, let colors) = wallpaper {
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                Color(.secondarySystemBackground)
            }
            if let item = loaded, item.key == key {
                Image(uiImage: item.image).resizable().scaledToFill()
            }
        }
        .task(id: key) {
            let expected = key, selected = wallpaper, name = photo, px = maxPixel
            let image = await FlekWallpaperRenderer.shared.image(
                wallpaper: selected, photo: name, maxPixel: px)
            guard !Task.isCancelled else { return }
            loaded = image.map { (expected, $0) }
        }
    }
}

struct FlekWallpaperView: View {
    @AppStorage(FlekDeckKeys.wallpaperName, store: LCUtils.appGroupUserDefault)
    private var wallpaperDescriptor: String = FlekWallpaper.defaultDescriptor
    @AppStorage(FlekDeckKeys.wallpaperPhoto, store: LCUtils.appGroupUserDefault)
    private var wallpaperPhoto: String = ""

    var body: some View {
        GeometryReader { geo in
            FlekWallpaperSurface(wallpaper: .from(descriptor: wallpaperDescriptor),
                                 photo: wallpaperPhoto, maxPixel: FlekWallpaperImages.screenMaxPixel)
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
    }
}

enum FlekWallpaperStore {
    private static var directory: URL {
        LCPath.lcGroupDocPath.appendingPathComponent("Wallpapers", isDirectory: true)
    }

    // Accept only the names generated by this app, including pre-UUID photos.
    static func isManagedName(_ name: String) -> Bool {
        guard name.hasPrefix("wallpaper-"), name.hasSuffix(".jpg") else { return false }
        let id = String(name.dropFirst("wallpaper-".count).dropLast(4))
        if UUID(uuidString: id) != nil { return true }
        return (1...20).contains(id.utf8.count) && id.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func realDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    static func regularPhotoURL(named name: String) -> URL? {
        guard isManagedName(name), realDirectory(directory) else { return nil }
        let file = directory.appendingPathComponent(name)
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        return file
    }

    /// All decoding, sizing, encoding and disk work takes place on the
    /// background import queue. The caller publishes the new name on success only.
    static func importPhoto(_ data: Data, maxPixel: CGFloat) -> Result<String, FlekWallpaperImportError> {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = FlekWallpaperImages.downsample(source, maxPixel: maxPixel) else { return .failure(.open) }
        guard let jpeg = image.jpegData(compressionQuality: 0.85) else { return .failure(.save) }
        let name = "wallpaper-\(UUID().uuidString).jpg"
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard realDirectory(directory) else { return .failure(.save) }
            try jpeg.write(to: directory.appendingPathComponent(name), options: .atomic)
            return .success(name)
        } catch { return .failure(.save) }
    }

    /// Only retire the specific photo that was replaced (or a discarded import),
    /// never sweep the shared directory. Check the actual active value again
    /// before unlinking; unrelated files, directories and symlinks are left alone.
    static func retire(_ name: String) {
        guard isManagedName(name) else { return }
        DispatchQueue.global(qos: .utility).async {
            guard LCUtils.appGroupUserDefault.string(forKey: FlekDeckKeys.wallpaperPhoto) != name,
                  let url = regularPhotoURL(named: name) else { return }
            try? FileManager.default.removeItem(at: url)
        }
    }
}

// MARK: - CIGaussianBlur helper

private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

/// Applies CIGaussianBlur to a UIImage. Returns nil on failure.
func ciGaussianBlur(_ image: UIImage, radius: CGFloat) -> UIImage? {
    guard let ciImage = CIImage(image: image) else { return nil }
    let filter = CIFilter.gaussianBlur()
    // Edge pixels stretched outward before blurring, so the kernel has something
    // to average against out there. An image has nothing beyond its bounds — the
    // filter reads transparent black — and near an edge more and more of the
    // kernel falls into that emptiness, darkening and fading the border into the
    // vignette that framed every blurred wallpaper and switcher backdrop.
    // Clamping is free: the extended image is infinite but only the part the crop
    // below asks for is ever rendered.
    filter.inputImage = ciImage.clampedToExtent()
    filter.radius = Float(radius)
    guard let output = filter.outputImage else { return nil }
    // CIGaussianBlur expands the image; crop back to original extent
    let cropped = output.cropped(to: ciImage.extent)
    guard let cgImage = ciContext.createCGImage(cropped, from: cropped.extent) else { return nil }
    return UIImage(cgImage: cgImage, scale: image.scale, orientation: image.imageOrientation)
}

/// Renders a gradient to a UIImage so it can be blurred with CIGaussianBlur.
private func renderGradient(colors: [Color], size: CGSize, maxPixel: CGFloat) -> UIImage? {
    guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
    let ratio = maxPixel / max(size.width, size.height)
    let target = CGSize(width: max(1, (size.width * ratio).rounded()),
                        height: max(1, (size.height * ratio).rounded()))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1 // The dimensions above are pixels, not display points.
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: target, format: format)
    return renderer.image { ctx in
        let cgColors = colors.map { UIColor($0).cgColor }
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: cgColors as CFArray, locations: nil) else { return }
        ctx.cgContext.drawLinearGradient(gradient, start: .zero,
                                         end: CGPoint(x: target.width, y: target.height), options: [])
    }
}

struct FlekBlurredWallpaperOverlay: View {
    @AppStorage(FlekDeckKeys.wallpaperName, store: LCUtils.appGroupUserDefault)
    private var wallpaperDescriptor: String = FlekWallpaper.defaultDescriptor
    @AppStorage(FlekDeckKeys.wallpaperPhoto, store: LCUtils.appGroupUserDefault)
    private var wallpaperPhoto: String = ""
    @Environment(\.displayScale) private var scale
    var radius: CGFloat = 20

    @State private var displayed: (key: String, image: UIImage)?
    private static let blurMaxPixel: CGFloat = 720
    static func clearBlurCache() { FlekBlurImageCache.images.removeAllObjects() }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let renderedWidth = size.width * scale, renderedHeight = size.height * scale
            let width = renderedWidth.isFinite && renderedWidth > 0 && renderedWidth < CGFloat(Int.max)
                ? Int(renderedWidth.rounded(.down)) : 0
            let height = renderedHeight.isFinite && renderedHeight > 0 && renderedHeight < CGFloat(Int.max)
                ? Int(renderedHeight.rounded(.down)) : 0
            let key = "\(wallpaperDescriptor)|\(wallpaperPhoto)|\(radius)|\(width)x\(height)"
            Color.clear.overlay {
                if let entry = displayed, entry.key == key {
                    Image(uiImage: entry.image)
                        .resizable().scaledToFill()
                        .frame(width: size.width, height: size.height + 6)
                        .clipped()
                        .mask(LinearGradient(stops: [
                            .init(color: .clear, location: 0.8), .init(color: .white, location: 1)
                        ], startPoint: .top, endPoint: .bottom))
                }
            }
            .task(id: key) {
                guard width > 0, height > 0 else { return }
                let wallpaper = FlekWallpaper.from(descriptor: wallpaperDescriptor)
                let photo = wallpaperPhoto, blurRadius = radius
                let displayPixels = CGFloat(max(width, height)), maxBlurPixel = Self.blurMaxPixel
                let image = await FlekWallpaperRenderer.shared.blurredImage(
                    wallpaper: wallpaper, photo: photo, maxPixel: maxBlurPixel,
                    size: size, radius: blurRadius, displayPixels: displayPixels, key: key)
                guard !Task.isCancelled else { return }
                if let image = image {
                    displayed = (key, image)
                } else {
                    displayed = nil
                }
            }
        }
        .ignoresSafeArea()
    }
}
