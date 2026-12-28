//
//  LCSpringboardRepresentable.swift
//  LiveContainerSwiftUI
//
//  UIViewControllerRepresentable bridge wrapping LCSpringboardViewController
//  for use inside LCAppListView, replacing FlekSpringboardView.
//

import SwiftUI

struct LCSpringboardRepresentable: UIViewControllerRepresentable {

    @Binding var items: [FlekHomeItem]
    let darkModeIcon: Bool
    @Binding var isEditing: Bool
    var onTap: (FlekHomeItem) -> Void
    var onDelete: (FlekHomeItem) -> Void
    var onReorder: () -> Void
    var contextMenuProvider: ((FlekHomeItem) -> UIMenu?)?
    @Binding var scrollToPage: Int?

    func makeUIViewController(context: Context) -> LCSpringboardViewController {
        let vc = LCSpringboardViewController()
        vc.darkModeIcon = darkModeIcon
        vc.onTap = onTap
        vc.onDelete = onDelete
        vc.onReorder = { [self] newItems in
            items = newItems
            onReorder()
        }
        vc.onEditingChanged = { editing in
            isEditing = editing
        }
        vc.contextMenuProvider = contextMenuProvider
        return vc
    }

    func updateUIViewController(_ vc: LCSpringboardViewController, context: Context) {
        vc.loadViewIfNeeded()
        // The newest SwiftUI closures must be installed before any update that
        // can publish a layout or editing change back through the bindings.
        vc.onTap = onTap
        vc.onDelete = onDelete
        vc.onReorder = { [self] newItems in
            items = newItems
            onReorder()
        }
        vc.onEditingChanged = { editing in isEditing = editing }
        vc.contextMenuProvider = contextMenuProvider
        // Always store the latest items so viewWillAppear can catch up
        // after being hidden behind a fullScreenCover.
        vc.pendingItems = items

        // Order-only changes (sorts and a reorder from List) are real changes.
        // UIKit updates flatItems before publishing its own drag back to SwiftUI.
        var repaginated = false
        if !vc.dragManager.isDragging, vc.flatItems.map(\.id) != items.map(\.id) {
            vc.updateItems(items)
            vc.pendingItems = nil
            repaginated = true
        }

        // A tile can change without the set of tiles changing: an app converted
        // to shared, or renamed. The comparison above only catches apps arriving
        // and leaving, so a cell configured once would otherwise go on showing
        // what was true when it was dequeued -- which is also how a cell that
        // read its icon at a bad moment stays blank.
        let signature = items.map(\.displaySignature).joined(separator: "\u{1}")
        if !repaginated && !vc.dragManager.isDragging {
            // Even a visually identical replacement can represent a newer
            // model instance; actions must resolve against that replacement.
            vc.replaceItemsKeepingLayout(items)
        }
        if vc.displaySignature != signature {
            // Recorded as drawn only once it has been: behind a cover there are
            // no cells to reach, and `viewWillAppear` picks it up instead.
            if repaginated || vc.refreshVisibleItems() {
                vc.displaySignature = signature
            }
        }

        // Sync editing state (may be toggled from SwiftUI "Done" button)
        if vc.isInEditMode != isEditing {
            vc.setEditing(isEditing)
        }

        // Refresh in place; a reload can destroy the visible page during a drag.
        if vc.darkModeIcon != darkModeIcon {
            vc.darkModeIcon = darkModeIcon
            vc.refreshVisibleItems()
        }

        // Install progress (the VC observes the queue directly for
        // frequent progress ticks; this call handles structural changes)
        vc.updateInstallProgress()

        // Scroll-to-page request from SwiftUI
        if let page = scrollToPage {
            vc.scheduleScrollToPage(page)
            DispatchQueue.main.async {
                if scrollToPage == page { scrollToPage = nil }
            }
        }
    }
}
