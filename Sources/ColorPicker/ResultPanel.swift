import SwiftUI
import AppKit

/// Schwebendes Fenster mit der gepickten Farbe, erscheint dort, wo geklickt wurde.
struct ResultView: View {
    let color: PickedColor
    var onClose: () -> Void
    @State private var closeHover = false

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            ColorCard(color: color)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(closeHover ? Color.primary : Color.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glass(Circle(), interactive: true)
            .onHover { closeHover = $0 }
            .help("Schließen")
        }
        .padding(10)
        .focusEffectDisabled()
        .background {
            if #available(macOS 26.0, *) {
                EmptyView()   // Glas kommt vom NSGlassEffectView des Fensters
            } else {
                VisualEffect(material: .popover)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }
}

final class FirstMouseHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override var focusRingType: NSFocusRingType { get { .none } set {} }
}

/// Wird nie Key-Fenster: so ändert sich beim Reinklicken nichts an der Darstellung (kein Fokus-Rahmen).
final class ResultPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class ResultPanelController {
    static let shared = ResultPanelController()
    private var panel: ResultPanel?

    func show(_ color: PickedColor, at point: NSPoint) {
        close(animated: false)
        let host = FirstMouseHostingView(rootView: ResultView(color: color, onClose: { [weak self] in self?.close() }))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)

        let p = ResultPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = true
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView(frame: host.frame)
            g.cornerRadius = 18
            g.contentView = host
            p.contentView = g
        } else {
            p.contentView = host
        }

        // Direkt unter dem Klickpunkt, sonst darüber; immer im sichtbaren Bereich.
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = point.x - size.width / 2
        var y = point.y - 18 - size.height
        if y < vis.minY + 8 { y = point.y + 18 }
        x = min(max(x, vis.minX + 8), vis.maxX - size.width - 8)
        y = min(max(y, vis.minY + 8), vis.maxY - size.height - 8)
        p.setFrameOrigin(NSPoint(x: x, y: y))

        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            p.animator().alphaValue = 1
        }
        panel = p
    }

    func close(animated: Bool = true) {
        guard let p = panel else { return }
        panel = nil
        guard animated else { p.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            p.animator().alphaValue = 0
        }, completionHandler: { p.orderOut(nil) })
    }
}
