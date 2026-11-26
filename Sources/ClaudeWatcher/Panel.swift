import AppKit
import Combine
import SwiftUI

/// Borderless, non-activating panel: clicks and drags never take focus from the app you're in,
/// and it stays visible on every Space, including full-screen ones.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Lets the first click on a button work without activating the panel first.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    var onIntrinsicSizeChange: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        onIntrinsicSizeChange?()
    }
}

/// Owns the panel's size and position.
/// Position is stored as an anchor: the right edge, plus either the top edge (panel in the
/// upper half of the screen, grows downward) or the bottom edge (lower half, grows upward).
final class PanelController {
    let panel: OverlayPanel
    private let host: FirstMouseHostingView<OverlayView>
    private var size = CGSize(width: 196, height: 30)
    private var sizeWatch: AnyCancellable?
    private var refitScheduled = false
    private var delayedRefit: DispatchWorkItem?

    private var anchorRight: CGFloat?
    private var anchorTop: CGFloat?
    private var anchorBottom: CGFloat?

    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint = .zero
    private let margin: CGFloat = 6

    init(store: Store) {
        let p = OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 196, height: 30),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered,
                             defer: false)
        p.isFloatingPanel = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovable = false // moved by our own drag handling so we can clamp and anchor
        p.appearance = NSAppearance(named: .darkAqua)

        let h = FirstMouseHostingView(rootView: OverlayView(store: store))
        // Measure the root's ideal size without imposing min/max window constraints.
        h.sizingOptions = [.intrinsicContentSize]
        h.wantsLayer = true
        h.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentView = h

        panel = p
        host = h
        h.onIntrinsicSizeChange = { [weak self] in self?.scheduleRefit() }
        // objectWillChange precedes SwiftUI layout. The intrinsic-size callback is
        // authoritative; these deferred measurements also cover late first layouts.
        sizeWatch = store.objectWillChange.sink { [weak self] _ in
            self?.scheduleRefit()
            self?.scheduleDelayedRefit()
        }
        loadAnchor()
        place(animate: false)
        panel.orderFrontRegardless()
        scheduleRefit()
        scheduleDelayedRefit()
    }

    // MARK: - Size

    private func scheduleRefit() {
        guard !refitScheduled else { return }
        refitScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refitScheduled = false
            self.refit()
        }
    }

    private func scheduleDelayedRefit() {
        delayedRefit?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.scheduleRefit() }
        delayedRefit = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    /// Measures the SwiftUI content and fits the panel to it.
    func refit() {
        host.layoutSubtreeIfNeeded()
        resize(host.intrinsicContentSize)
    }

    func resize(_ s: CGSize) {
        guard s.width.isFinite, s.height.isFinite,
              s.width != NSView.noIntrinsicMetric, s.height != NSView.noIntrinsicMetric,
              s.width > 0, s.height > 0 else { return }
        let next = CGSize(width: ceil(s.width), height: ceil(s.height))
        guard next != size else { return }
        size = next
        if dragStartMouse == nil { place(animate: false) }
    }

    // MARK: - Position

    func place(animate: Bool = false) {
        guard let vf = anchorScreen()?.visibleFrame else { return }
        let right = anchorRight ?? (vf.maxX - 10)
        let y: CGFloat
        if let b = anchorBottom {
            y = b
        } else {
            y = (anchorTop ?? (vf.maxY - 8)) - size.height
        }
        let r = clamp(NSRect(x: right - size.width, y: y, width: size.width, height: size.height), in: vf)
        apply(r, animate: animate)
    }

    func drag(_ phase: Store.DragPhase) {
        switch phase {
        case .changed:
            let m = NSEvent.mouseLocation
            if dragStartMouse == nil {
                dragStartMouse = m
                dragStartOrigin = panel.frame.origin
            }
            guard let s = dragStartMouse else { return }
            panel.setFrameOrigin(NSPoint(x: dragStartOrigin.x + m.x - s.x,
                                         y: dragStartOrigin.y + m.y - s.y))
        case .ended:
            dragStartMouse = nil
            settle()
        }
    }

    /// Snap back inside the screen, then remember where it was dropped.
    private func settle() {
        let f = NSRect(origin: panel.frame.origin, size: size)
        let center = NSPoint(x: f.midX, y: f.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
                ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame
        let r = clamp(f, in: vf)
        anchorRight = r.maxX
        if r.midY < vf.midY {
            anchorBottom = r.minY
            anchorTop = nil
        } else {
            anchorTop = r.maxY
            anchorBottom = nil
        }
        saveAnchor()
        apply(r, animate: true)
    }

    func resetPosition() {
        anchorRight = nil
        anchorTop = nil
        anchorBottom = nil
        saveAnchor()
        place(animate: true)
    }

    // MARK: - Helpers

    private func apply(_ r: NSRect, animate: Bool) {
        panel.setFrame(r, display: true, animate: animate)
        host.frame = NSRect(origin: .zero, size: r.size)
        panel.invalidateShadow()
    }

    private func clamp(_ r: NSRect, in vf: NSRect) -> NSRect {
        var o = r.origin
        o.x = max(vf.minX + margin, min(o.x, vf.maxX - r.width - margin))
        o.y = max(vf.minY + margin, min(o.y, vf.maxY - r.height - margin))
        return NSRect(origin: o, size: r.size)
    }

    /// The screen holding the saved anchor; falls back to the main screen
    /// (e.g. if that monitor was unplugged).
    private func anchorScreen() -> NSScreen? {
        if let right = anchorRight, let y = anchorTop ?? anchorBottom {
            let p = NSPoint(x: right - 1, y: y)
            if let s = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -2, dy: -2).contains(p) }) {
                return s
            }
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func loadAnchor() {
        let d = UserDefaults.standard
        anchorRight = (d.object(forKey: "anchorRight") as? Double).map { CGFloat($0) }
        anchorTop = (d.object(forKey: "anchorTop") as? Double).map { CGFloat($0) }
        anchorBottom = (d.object(forKey: "anchorBottom") as? Double).map { CGFloat($0) }
    }

    private func saveAnchor() {
        let d = UserDefaults.standard
        let pairs: [(String, CGFloat?)] = [("anchorRight", anchorRight), ("anchorTop", anchorTop), ("anchorBottom", anchorBottom)]
        for (key, value) in pairs {
            if let value { d.set(Double(value), forKey: key) } else { d.removeObject(forKey: key) }
        }
    }
}
