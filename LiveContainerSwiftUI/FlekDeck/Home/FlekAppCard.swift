//
//  FlekAppCard.swift
//  LiveContainerSwiftUI
//
//  A single springboard tile: a frosted glass card holding an app icon and
//  its label. Used for both built-in apps and installed guest apps.
//

import SwiftUI

struct FlekAppCard<Icon: View>: View {
    let title: String
    /// Optional icon-derived card tint, resolved once by the owning Home layout.
    var iconTint: Color? = nil
    /// Shows the blue "new / not yet launched" dot before the title.
    var isNew: Bool = false
    /// Shows the single-mode (non-multitask) launch badge on the icon.
    var showsSingleModeBadge: Bool = false
    /// Whether the card is wiggling in edit mode.
    var isEditing: Bool = false
    /// The corner control shown in edit mode: the minus that uninstalls, the
    /// info mark for an app that cannot be removed from here, or nothing at all
    /// for the built-in apps.
    var editBadge: FlekEditBadge = .remove
    /// Height the card should occupy; the contents scale to fit it.
    var cardHeight: CGFloat = FlekTheme.cardHeight
    var onDelete: (() -> Void)? = nil
    @ViewBuilder var icon: () -> Icon

    @AppStorage(FlekDeckKeys.cardStyleGlass, store: LCUtils.appGroupUserDefault) private var cardStyleGlass: Bool = true
    @AppStorage(FlekDeckKeys.showAppCardBackgrounds, store: LCUtils.appGroupUserDefault) private var showCardBackgrounds = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var scale: CGFloat { cardHeight / FlekTheme.cardHeight }

    /// Whether the glass background should stay still (content-only wobble).
    private var isGlassMode: Bool {
        if #available(iOS 26, *) { return cardStyleGlass }
        return false
    }

    var body: some View {
        if isEditing && !reduceMotion {
            FlekCardWiggle { angle in tile(wiggleAngle: angle) }
        } else {
            tile(wiggleAngle: 0)
        }
    }

    private func tile(wiggleAngle: Double) -> some View {
        VStack(spacing: FlekTheme.cardInnerSpacing * scale) {
            ZStack(alignment: .topTrailing) {
                icon()
                    .frame(width: FlekTheme.iconSize * scale, height: FlekTheme.iconSize * scale)
                    .clipShape(RoundedRectangle(cornerRadius: FlekTheme.iconCorner * scale, style: .continuous))

                if showsSingleModeBadge {
                    Image(systemName: "1.circle.fill")
                        .font(.system(size: 16 * scale))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .background(Circle().fill(Color.white))
                        .offset(x: 6, y: -6)
                }
            }

            HStack(spacing: 4) {
                if isNew {
                    Circle()
                        .fill(Color.blue)
                        .frame(width: 7 * scale, height: 7 * scale)
                }
                Text(title)
                    .font(.system(size: FlekTheme.labelSize * scale, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.top, FlekTheme.cardTopPadding * scale)
        .padding(.bottom, FlekTheme.cardBottomPadding * scale)
        .padding(.horizontal, FlekTheme.cardHPadding)
        .frame(maxWidth: .infinity)
        .frame(height: cardHeight)
        // Glass mode: wobble content before applying the glass background
        .rotationEffect(.degrees(isGlassMode ? wiggleAngle : 0))
        .modifier(FlekCardBackgroundVisibility(
            visible: showCardBackgrounds,
            cornerRadius: FlekTheme.cardCorner * min(1, scale),
            iconTint: iconTint))
        .contentShape(Rectangle())
        .overlay(alignment: .topLeading) {
            if isEditing && editBadge != .none, let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "minus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(colorScheme == .dark ? .white : .black)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(colorScheme == .dark ? Color(white: 0.25) : Color(white: 0.85)))
                        .overlay(Circle().strokeBorder((colorScheme == .dark ? Color.white : Color.black).opacity(0.15), lineWidth: 0.5))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: NSLocalizedString("Remove", comment: "Home edit action") + ": " + title))
                .offset(x: -10, y: -10)
                .transition(.scale.combined(with: .opacity))
            }
        }
        // Thin material mode: wobble the whole card including background
        .rotationEffect(.degrees(!isGlassMode ? wiggleAngle : 0))

    }
}


/// Keep the edit animation isolated to its state change. SwiftUI interpolates
/// the two rotation angles without rerunning the entire icon/card builder 30
/// times per second. Removing the branch on Reduce Motion stops the old repeat.
private struct FlekCardWiggle<Content: View>: View {
    @State private var active = false
    @State private var delay = Double.random(in: 0...0.24)
    @ViewBuilder let content: (Double) -> Content

    var body: some View {
        content(active ? 0.75 : -0.75)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.1).repeatForever(autoreverses: true).delay(delay)) {
                    active = true
                }
            }
            .onDisappear {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { active = false }
            }
    }
}

/// Preserves the full-size tap target and edit badge when card glass is hidden.
private struct FlekCardBackgroundVisibility: ViewModifier {
    let visible: Bool
    let cornerRadius: CGFloat
    let iconTint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if visible {
            content
                .background {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill((iconTint ?? .clear).opacity(0.20))
                        .allowsHitTesting(false)
                }
                .flekGlassCard(cornerRadius: cornerRadius)
        } else {
            content
        }
    }
}
