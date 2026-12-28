//
//  FlekPersonalizationView.swift
//  LiveContainerSwiftUI
//
//  New "Personalization" settings page (not present in LiveContainer). Lets the
//  user pick a home screen wallpaper (built-in collection or a photo) and choose
//  the home screen layout (grid of cards or a list).
//

import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

struct FlekPersonalizationView: View {
    @AppStorage("LCBetaBannerOverride", store: LCUtils.appGroupUserDefault) private var betaBannerOverride: Int = 0
    // 0 = auto (show on beta), 1 = force on, 2 = force off

    @AppStorage(FlekDeckKeys.wallpaperName, store: LCUtils.appGroupUserDefault)
    private var wallpaperDescriptor: String = FlekWallpaper.defaultDescriptor
    @AppStorage(FlekDeckKeys.wallpaperPhoto, store: LCUtils.appGroupUserDefault)
    private var wallpaperPhoto: String = ""
    @AppStorage(FlekDeckKeys.homeLayout, store: LCUtils.appGroupUserDefault)
    private var homeLayout: String = FlekHomeLayout.grid.rawValue

    @AppStorage("dynamicColors", store: LCUtils.appGroupUserDefault) private var dynamicColors = true
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon = false
    @AppStorage("LCFrameShortcutIcons", store: LCUtils.appGroupUserDefault) private var frameShortIcon = false
    @AppStorage(FlekDeckKeys.showAppCardBackgrounds, store: LCUtils.appGroupUserDefault) private var showAppCardBackgrounds = true

    @State private var showCollection = false
    @State private var showPhotoPicker = false

    @State private var importRequest = UUID()
    @State private var importError: FlekWallpaperImportError?
    @State private var pendingImportError: FlekWallpaperImportError?
    @State private var pickerTransitionActive = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // MARK: Wallpapers
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader("lc.flek.wallpapers".loc)

                    HStack(alignment: .top, spacing: 8) {
                        currentPreview
                        VStack(spacing: 8) {
                            actionTile(title: "lc.flek.chooseFromCollection".loc, systemImage: "rectangle.grid.3x2.fill") {
                                importRequest = UUID()
                                showCollection = true
                            }
                            actionTile(title: "lc.flek.chooseFromPhotos".loc, systemImage: FlekSymbol.addPhoto) {
                                importRequest = UUID()
                                pickerTransitionActive = true
                                showPhotoPicker = true
                            }
                        }
                        .frame(height: 226)
                    }
                    .padding(16)
                    .background(card)
                }

                // MARK: Home Screen Layout
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader("lc.flek.homeScreenLayout".loc)

                    HStack(spacing: 8) {
                        layoutOption(.grid, title: "lc.flek.layoutGrid".loc)
                        layoutOption(.list, title: "lc.flek.layoutList".loc)
                    }
                    .padding(16)
                    .background(card)
                }

                // MARK: App Icons
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader("lc.flek.appIcons".loc)
                    VStack(spacing: 0) {
                        Toggle("lc.settings.dynamicColors".loc, isOn: $dynamicColors)
                            .onChange(of: dynamicColors) { _ in
                                NotificationCenter.default.post(name: Notification.Name("FlekDeckDynamicColorsChanged"), object: nil)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 12)
                        if #available(iOS 18.0, *) {
                            Divider().padding(.leading, 16)
                            Toggle("lc.settings.darkModeIcon".loc, isOn: $darkModeIcon)
                                .padding(.horizontal, 16).padding(.vertical, 12)
                        }
                        Divider().padding(.leading, 16)
                        Toggle("lc.settings.FrameIcon".loc, isOn: $frameShortIcon)
                            .padding(.horizontal, 16).padding(.vertical, 12)
                        Divider().padding(.leading, 16)
                        Toggle("Show App Card Backgrounds".loc, isOn: $showAppCardBackgrounds)
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .onChange(of: showAppCardBackgrounds) { _ in
                                NotificationCenter.default.post(
                                    name: Notification.Name("FlekDeckCardBackgroundVisibilityChanged"),
                                    object: nil)
                            }
                    }
                    .background(card)
                }

            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("lc.flek.personalization".loc)
                    .font(.headline)
                    .onTapGesture(count: 10) {
                        betaBannerOverride = (betaBannerOverride + 1) % 3
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
            }
        }
        .sheet(isPresented: $showCollection) {
            FlekWallpaperCollectionView(selectedDescriptor: $wallpaperDescriptor, photoWallpaper: $wallpaperPhoto)
        }
        .sheet(isPresented: $showPhotoPicker, onDismiss: {
            pickerTransitionActive = false
            if let error = pendingImportError {
                pendingImportError = nil
                importError = error
            }
        }) {
            photoPicker(for: importRequest)
        }
        .alert(item: $importError) { error in
            Alert(title: Text("Couldn’t change wallpaper"), message: Text(error.message),
                  dismissButton: .default(Text("lc.common.ok".loc)))
        }
        .onAppear { normalizeLayout() }
        .onChange(of: homeLayout) { _ in normalizeLayout() }
    }

    private func normalizeLayout() {
        if FlekHomeLayout(rawValue: homeLayout) == nil { homeLayout = FlekHomeLayout.grid.rawValue }
    }

    private func photoPicker(for request: UUID) -> FlekPhotoPicker {
        let startingPhoto = wallpaperPhoto
        let startingWallpaper = wallpaperDescriptor
        return FlekPhotoPicker(close: { showPhotoPicker = false }) { result in
            guard importRequest == request, wallpaperPhoto == startingPhoto,
                  wallpaperDescriptor == startingWallpaper else {
                if case .success(let unused) = result { FlekWallpaperStore.retire(unused) }
                return
            }
            switch result {
            case .success(let name):
                wallpaperPhoto = name
                FlekWallpaperStore.retire(startingPhoto)
            case .failure(let error):
                if pickerTransitionActive { pendingImportError = error } else { importError = error }
            }
        }
    }

    // MARK: Pieces

    /// The phone's screen corner radius (private UIScreen value), clamped into the
    /// slider's range, used as the default so the bar starts matching the device.
    private static var deviceCornerRadiusDefault: Double {
        let r = (UIScreen.main.value(forKey: "_displayCornerRadius") as? CGFloat) ?? 0
        let v = r > 0 ? Double(r) : 39
        return min(max(v, 10), 60)
    }

    private static let flekBlue = Color(red: 0/255, green: 117/255, blue: 255/255) // #0075ff
    private static let tileFill = Color(red: 136/255, green: 136/255, blue: 136/255).opacity(0.15)

    private var currentPreview: some View {
        ZStack(alignment: .top) {
            FlekWallpaperSurface(wallpaper: .from(descriptor: wallpaperDescriptor),
                                 photo: wallpaperPhoto, maxPixel: FlekWallpaperImages.thumbnailMaxPixel)
            .frame(width: 110, height: 226)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

            Text("lc.flek.current".loc)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, 16).frame(height: 21)
                .background(Capsule().fill(Color.black.opacity(0.2)))
                .padding(.top, 8)
        }
    }

    private func actionTile(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 16) {
                Image(systemName: systemImage).font(.system(size: 28))
                Text(title).font(.system(size: 14)).multilineTextAlignment(.center)
            }
            .foregroundStyle(Self.flekBlue)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Self.tileFill))
        }
        .buttonStyle(.plain)
    }

    private func layoutOption(_ layout: FlekHomeLayout, title: String) -> some View {
        let selected = homeLayout == layout.rawValue
        return Button {
            homeLayout = layout.rawValue
        } label: {
            VStack(spacing: 16) {
                LayoutGlyph(layout: layout, selected: selected)
                    .frame(width: 59, height: 100)
                if selected {
                    Text(title)
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 6)
                        .background(Capsule().fill(Self.flekBlue))
                } else {
                    Text(title)
                        .font(.system(size: 14))
                        .foregroundStyle(.primary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32).padding(.vertical, 16)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Self.tileFill))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text).font(.system(size: 20, weight: .bold)).foregroundStyle(.primary)
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color(.secondarySystemGroupedBackground))
    }
}

/// Small phone illustration showing a grid or list arrangement using SF Symbols.
private struct LayoutGlyph: View {
    let layout: FlekHomeLayout
    let selected: Bool

    var body: some View {
        let tint = selected ? Color.accentColor : Color.secondary
        ZStack {
            Image(systemName: FlekSymbol.device)
                .font(.system(size: 80, weight: .thin))
                .foregroundStyle(tint)

            Group {
                if layout == .grid {
                    Image(systemName: "square.grid.4x3.fill")
                        .font(.system(size: 24))
                        .rotationEffect(.degrees(90))
                } else {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 24, weight: .bold))
                }
            }
            .foregroundStyle(tint)
            .offset(y: -2)
        }
    }
}

/// PHPicker wrapper that returns a single chosen image.
struct FlekPhotoPicker: UIViewControllerRepresentable {
    var close: () -> Void
    var onPick: (Result<String, FlekWallpaperImportError>) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: FlekPhotoPicker
        init(_ parent: FlekPhotoPicker) { self.parent = parent }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            // Retain the callback, not the disappearing sheet's coordinator.
            // The cancel path is not an import error.
            let completion = parent.onPick
            parent.close()
            guard let provider = results.first?.itemProvider else { return }
            guard let typeIdentifier = provider.registeredTypeIdentifiers.first(where: {
                UTType($0)?.conforms(to: .image) == true
            }) else {
                DispatchQueue.main.async { completion(.failure(.open)) }
                return
            }
            let maxPixel = FlekWallpaperImages.screenMaxPixel
            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, providerError in
                guard providerError == nil, let data = data, !data.isEmpty else {
                    DispatchQueue.main.async { completion(.failure(.open)) }
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = FlekWallpaperStore.importPhoto(data, maxPixel: maxPixel)
                    DispatchQueue.main.async { completion(result) }
                }
            }
        }
    }
}



enum FlekWallpaperImportError: Error, Identifiable {
    case open, save
    var id: String { self == .open ? "open" : "save" }
    var message: LocalizedStringKey {
        switch self {
        case .open: return "The photo couldn’t be opened."
        case .save: return "The wallpaper couldn’t be saved. Your previous selection was kept."
        }
    }
}
