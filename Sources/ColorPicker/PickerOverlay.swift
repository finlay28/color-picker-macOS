import AppKit
import ScreenCaptureKit

/// Standbild eines Bildschirms, aus dem Pixel gelesen werden.
final class ScreenShot {
    let screen: NSScreen
    let image: CGImage
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!

    init(screen: NSScreen, image: CGImage) { self.screen = screen; self.image = image }

    var pixelWidth: Int { image.width }
    var pixelHeight: Int { image.height }

    /// Farbe eines Pixels (Ursprung oben links), umgerechnet nach sRGB.
    func color(px: Int, py: Int) -> PickedColor {
        let x = max(0, min(image.width - 1, px)), y = max(0, min(image.height - 1, py))
        var buf = [UInt8](repeating: 0, count: 4)
        if let one = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
           let ctx = CGContext(data: &buf, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                               space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            ctx.interpolationQuality = .none
            ctx.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return PickedColor(r: Int(buf[0]), g: Int(buf[1]), b: Int(buf[2]))
    }
}

/// Prüft die Bildschirmaufnahme-Freigabe mit einer echten Abfrage statt nur über CGPreflight.
@MainActor
enum CaptureAccess {
    static var granted = CGPreflightScreenCaptureAccess()

    static func check() async -> Bool {
        if CGPreflightScreenCaptureAccess() { granted = true; return true }
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            granted = true
        } catch {
            granted = false
        }
        return granted
    }

    /// Startet die App neu (nötig, damit macOS eine frisch erteilte Freigabe übernimmt).
    static func relaunch() {
        let url = Bundle.main.bundleURL
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.8; open \"\(url.path)\""]
        try? task.run()
        NSApp.terminate(nil)
    }
}

/// Langes, feines Fadenkreuz (wie beim Screenshot-Tool) mit Lücke in der Mitte.
/// Schwarze Linie mit weißem Rand, damit es auf hellem und dunklem Grund sichtbar ist.
enum PrecisionCursor {
    static let shared: NSCursor = {
        let size: CGFloat = 49          // ungerade -> exakte Mitte
        let c = size / 2
        let gap: CGFloat = 4
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            func arms(_ width: CGFloat, _ color: NSColor) {
                color.setStroke()
                let p = NSBezierPath()
                p.lineWidth = width
                p.lineCapStyle = .butt
                p.move(to: NSPoint(x: 1, y: c));          p.line(to: NSPoint(x: c - gap, y: c))
                p.move(to: NSPoint(x: c + gap, y: c));    p.line(to: NSPoint(x: size - 1, y: c))
                p.move(to: NSPoint(x: c, y: 1));          p.line(to: NSPoint(x: c, y: c - gap))
                p.move(to: NSPoint(x: c, y: c + gap));    p.line(to: NSPoint(x: c, y: size - 1))
                p.stroke()
            }
            arms(3, NSColor.white.withAlphaComponent(0.9))   // Halo
            arms(1, NSColor.black)                           // Linie
            // kleiner Mittelpunkt
            NSColor.white.withAlphaComponent(0.9).setFill()
            NSBezierPath(ovalIn: NSRect(x: c - 1.5, y: c - 1.5, width: 3, height: 3)).fill()
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: c - 0.75, y: c - 0.75, width: 1.5, height: 1.5)).fill()
            return true
        }
        return NSCursor(image: img, hotSpot: NSPoint(x: c, y: c))
    }()
}

/// Diagnose-Log unter ~/Library/Logs/ColorPicker.log
enum DiagLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/ColorPicker.log")
    static func write(_ msg: String) {
        NSLog("ColorPicker: \(msg)")
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(msg)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

/// Steuert den Pick-Vorgang: Bildschirme einfrieren, Overlay zeigen, Klick auswerten.
@MainActor
final class PickerController {
    static let shared = PickerController()
    private var windows: [OverlayWindow] = []
    private var onPick: ((PickedColor, NSPoint) -> Void)?
    private var running = false

    func start(onPick: @escaping (PickedColor, NSPoint) -> Void) {
        guard !running else { return }
        running = true
        self.onPick = onPick
        // Nicht auf CGPreflightScreenCaptureAccess verlassen (liefert nach dem Freigeben oft noch „nein“),
        // sondern direkt aufnehmen; klappt das nicht, Apples Pipette als Ersatz.
        Task {
            do {
                let shots = try await Self.capture()
                guard !shots.isEmpty else {
                    DiagLog.write("Aufnahme lieferte keine Bildschirme (Screens: \(NSScreen.screens.count))")
                    systemSampler(); return
                }
                CaptureAccess.granted = true
                show(shots)
            } catch {
                DiagLog.write("Aufnahme fehlgeschlagen: \(error) | preflight=\(CGPreflightScreenCaptureAccess())")
                CaptureAccess.granted = false
                if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
                systemSampler()
            }
        }
    }

    /// Fallback ohne Bildschirmaufnahme-Freigabe: Apples eingebaute Lupe.
    private func systemSampler() {
        NSApp.activate(ignoringOtherApps: true)
        NSColorSampler().show { [weak self] ns in
            Task { @MainActor in
                guard let self else { return }
                self.running = false
                if let ns, let c = PickedColor(nsColor: ns) { self.onPick?(c, NSEvent.mouseLocation) }
            }
        }
    }

    static func capture() async throws -> [ScreenShot] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let me = content.applications.filter { $0.processID == getpid() }
        var out: [ScreenShot] = []
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let display = content.displays.first(where: { $0.displayID == id }) else { continue }
            let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
            let cfg = SCStreamConfiguration()
            let scale = CGFloat(filter.pointPixelScale)
            cfg.width = Int(filter.contentRect.width * scale)
            cfg.height = Int(filter.contentRect.height * scale)
            cfg.showsCursor = false
            cfg.captureResolution = .best
            cfg.colorSpaceName = CGColorSpace.sRGB
            let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            out.append(ScreenShot(screen: screen, image: img))
        }
        return out
    }

    private func show(_ shots: [ScreenShot]) {
        windows = shots.map { OverlayWindow(shot: $0, controller: self) }
        NSApp.activate(ignoringOtherApps: true)
        let mouse = NSEvent.mouseLocation
        for w in windows { w.orderFrontRegardless() }
        let active = windows.first { NSMouseInRect(mouse, $0.frame, false) } ?? windows.first
        active?.makeKey()
        PrecisionCursor.shared.set()
        for w in windows { w.overlay.refreshFromMouse() }
    }

    func finish(_ color: PickedColor, at point: NSPoint) {
        close()
        onPick?(color, point)
    }

    func cancel() { close() }

    private func close() {
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
        running = false
        NSCursor.arrow.set()
    }
}

final class OverlayWindow: NSWindow {
    let overlay: OverlayView

    init(shot: ScreenShot, controller: PickerController) {
        overlay = OverlayView(shot: shot, controller: controller)
        super.init(contentRect: shot.screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        setFrame(shot.screen.frame, display: false)
        level = .screenSaver
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none
        contentView = overlay
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Zeigt das eingefrorene Bild, Fadenkreuz, Lupe und Hinweisleiste.
final class OverlayView: NSView {
    private let shot: ScreenShot
    private weak var controller: PickerController?
    private let imageLayer = CALayer()
    private let loupe: LoupeView
    private let hint = HintBar()
    private var current: (px: Int, py: Int)?

    init(shot: ScreenShot, controller: PickerController) {
        self.shot = shot
        self.controller = controller
        loupe = LoupeView(shot: shot)
        super.init(frame: NSRect(origin: .zero, size: shot.screen.frame.size))
        wantsLayer = true
        imageLayer.contents = shot.image
        imageLayer.contentsGravity = .resize
        imageLayer.magnificationFilter = .nearest
        imageLayer.frame = bounds
        imageLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(imageLayer)

        loupe.isHidden = true
        addSubview(loupe)

        hint.onClose = { [weak self] in self?.controller?.cancel() }
        addSubview(hint)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        imageLayer.frame = bounds
        let s = hint.fittingSize
        hint.frame = NSRect(x: (bounds.width - s.width) / 2, y: 36, width: s.width, height: s.height)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: PrecisionCursor.shared) }
    override func cursorUpdate(with event: NSEvent) { PrecisionCursor.shared.set() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Koordinaten

    private var scaleX: CGFloat { CGFloat(shot.pixelWidth) / bounds.width }
    private var scaleY: CGFloat { CGFloat(shot.pixelHeight) / bounds.height }

    private func pixel(for p: NSPoint) -> (Int, Int) {
        let px = Int(floor(p.x * scaleX)), py = Int(floor((bounds.height - p.y) * scaleY))
        return (max(0, min(shot.pixelWidth - 1, px)), max(0, min(shot.pixelHeight - 1, py)))
    }

    private func point(forPixel px: Int, _ py: Int) -> NSPoint {
        NSPoint(x: (CGFloat(px) + 0.5) / scaleX, y: bounds.height - (CGFloat(py) + 0.5) / scaleY)
    }

    // MARK: Maus

    func refreshFromMouse() {
        guard let w = window else { return }
        let global = NSEvent.mouseLocation
        if NSMouseInRect(global, w.frame, false) {
            update(at: convert(w.convertPoint(fromScreen: global), from: nil))
        } else {
            loupe.isHidden = true
            current = nil
        }
    }

    private func update(at p: NSPoint) {
        if hint.frame.insetBy(dx: -4, dy: -4).contains(p) {
            loupe.isHidden = true
            NSCursor.arrow.set()
            return
        }
        PrecisionCursor.shared.set()
        let (px, py) = pixel(for: p)
        current = (px, py)
        placeLoupe(px: px, py: py, at: p)
    }

    private func placeLoupe(px: Int, py: Int, at p: NSPoint) {
        loupe.center = (px, py)
        let s = loupe.frame.size
        let gap: CGFloat = 26
        var x = p.x + gap, y = p.y - gap - s.height
        if x + s.width > bounds.width - 8 { x = p.x - gap - s.width }
        if y < 8 { y = p.y + gap }
        loupe.setFrameOrigin(NSPoint(x: x, y: y))
        loupe.isHidden = false
        loupe.needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        if window?.isKeyWindow == false { window?.makeKey() }
        update(at: convert(event.locationInWindow, from: nil))
    }
    override func mouseDragged(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseEntered(with event: NSEvent) { window?.makeKey(); mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { loupe.isHidden = true; current = nil }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if hint.frame.contains(p) { return }
        let (px, py) = pixel(for: p)
        pick(px: px, py: py)
    }

    override func rightMouseDown(with event: NSEvent) { controller?.cancel() }

    private func pick(px: Int, py: Int) {
        guard let w = window else { return }
        let c = shot.color(px: px, py: py)
        let global = w.convertPoint(toScreen: convert(point(forPixel: px, py), to: nil))
        controller?.finish(c, at: global)
    }

    // MARK: Tastatur

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: controller?.cancel()                                     // Esc
        case 36, 76, 49: if let c = current { pick(px: c.px, py: c.py) } // Return, Enter, Leertaste
        case 123: nudge(-1, 0)
        case 124: nudge(1, 0)
        case 125: nudge(0, 1)
        case 126: nudge(0, -1)
        default: super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) { controller?.cancel() }

    /// Pfeiltasten verschieben pixelgenau (mit Shift um 10 Pixel).
    private func nudge(_ dx: Int, _ dy: Int) {
        guard let c = current, let w = window else { return }
        let step = NSEvent.modifierFlags.contains(.shift) ? 10 : 1
        let px = max(0, min(shot.pixelWidth - 1, c.px + dx * step))
        let py = max(0, min(shot.pixelHeight - 1, c.py + dy * step))
        current = (px, py)
        let p = point(forPixel: px, py)
        let global = w.convertPoint(toScreen: convert(p, to: nil))
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        CGWarpMouseCursorPosition(CGPoint(x: global.x, y: primaryHeight - global.y))
        CGAssociateMouseAndMouseCursorPosition(1)
        placeLoupe(px: px, py: py, at: p)
    }
}

/// Vergrößerte Pixel um den Cursor + Farbvorschau mit Hex-Code.
final class LoupeView: NSView {
    private let shot: ScreenShot
    var center: (Int, Int) = (0, 0)
    private let n = 15            // Pixel pro Seite (ungerade)
    private let cell: CGFloat = 9
    private let infoHeight: CGFloat = 38
    private let pad: CGFloat = 6

    init(shot: ScreenShot) {
        self.shot = shot
        let side = CGFloat(n) * cell
        super.init(frame: NSRect(x: 0, y: 0, width: side + pad * 2, height: side + infoHeight + pad * 2))
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.45
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -3)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
        NSColor(white: 0.11, alpha: 0.96).setFill()
        outer.fill()

        let side = CGFloat(n) * cell
        let grid = NSRect(x: pad, y: bounds.height - pad - side, width: side, height: side)

        // Pixel-Ausschnitt
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: grid, xRadius: 9, yRadius: 9).addClip()
        NSColor.black.setFill(); grid.fill()
        let r = n / 2
        let region = CGRect(x: center.0 - r, y: center.1 - r, width: n, height: n)
        let clipped = region.intersection(CGRect(x: 0, y: 0, width: shot.pixelWidth, height: shot.pixelHeight))
        if !clipped.isNull, let crop = shot.image.cropping(to: clipped) {
            ctx.interpolationQuality = .none
            let dx = (clipped.minX - region.minX) * cell
            let dyTop = (clipped.minY - region.minY) * cell
            let dest = CGRect(x: grid.minX + dx, y: grid.maxY - dyTop - clipped.height * cell,
                              width: clipped.width * cell, height: clipped.height * cell)
            ctx.draw(crop, in: dest)
        }
        // Raster
        NSColor(white: 1, alpha: 0.08).setStroke()
        let lines = NSBezierPath(); lines.lineWidth = 0.5
        for i in 1..<n {
            let o = CGFloat(i) * cell
            lines.move(to: NSPoint(x: grid.minX + o, y: grid.minY)); lines.line(to: NSPoint(x: grid.minX + o, y: grid.maxY))
            lines.move(to: NSPoint(x: grid.minX, y: grid.minY + o)); lines.line(to: NSPoint(x: grid.maxX, y: grid.minY + o))
        }
        lines.stroke()
        // Mittel-Pixel markieren
        let mid = NSRect(x: grid.minX + CGFloat(r) * cell, y: grid.minY + CGFloat(r) * cell, width: cell, height: cell)
        NSColor.black.setStroke(); let a = NSBezierPath(rect: mid.insetBy(dx: -1, dy: -1)); a.lineWidth = 1; a.stroke()
        NSColor.white.setStroke(); let b = NSBezierPath(rect: mid); b.lineWidth = 1.5; b.stroke()
        NSGraphicsContext.restoreGraphicsState()

        // Info-Zeile: Farbfeld + Hex
        let c = shot.color(px: center.0, py: center.1)
        let sw = NSRect(x: pad + 4, y: pad + (infoHeight - 24) / 2 - 1, width: 24, height: 24)
        c.nsColor.setFill()
        let swp = NSBezierPath(roundedRect: sw, xRadius: 6, yRadius: 6); swp.fill()
        NSColor(white: 1, alpha: 0.25).setStroke(); swp.lineWidth = 1; swp.stroke()

        let hexAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white]
        let subAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular), .foregroundColor: NSColor(white: 1, alpha: 0.6)]
        (c.hex as NSString).draw(at: NSPoint(x: sw.maxX + 8, y: sw.midY - 1), withAttributes: hexAttr)
        ("\(c.r), \(c.g), \(c.b)" as NSString).draw(at: NSPoint(x: sw.maxX + 8, y: sw.minY - 1), withAttributes: subAttr)

        NSColor(white: 1, alpha: 0.14).setStroke()
        outer.lineWidth = 1; outer.stroke()
    }
}

/// Leiste unten in der Mitte (wie beim Screenshot-Tool) mit X zum Abbrechen – Liquid Glass ab macOS 26.
final class HintBar: NSView {
    var onClose: (() -> Void)?
    private let background: NSView
    private let content = NSView()
    private let close = NSButton()
    private let label = NSTextField(labelWithString: "Klicke auf einen Pixel  ·  ←↑↓→ fein  ·  esc abbrechen")

    override init(frame: NSRect) {
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.cornerRadius = 16
            background = g
        } else {
            let e = NSVisualEffectView()
            e.material = .hudWindow
            e.blendingMode = .withinWindow
            e.state = .active
            e.wantsLayer = true
            e.layer?.cornerRadius = 16
            e.layer?.masksToBounds = true
            background = e
        }
        super.init(frame: frame)
        appearance = NSAppearance(named: .darkAqua)
        addSubview(background)
        if #available(macOS 26.0, *), let g = background as? NSGlassEffectView { g.contentView = content }
        else { background.addSubview(content) }

        close.bezelStyle = .regularSquare
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Abbrechen")?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        close.contentTintColor = NSColor(white: 1, alpha: 0.8)
        close.target = self
        close.action = #selector(closeTapped)
        close.toolTip = "Abbrechen (esc)"
        content.addSubview(close)

        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = NSColor(white: 1, alpha: 0.85)
        content.addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var fittingSize: NSSize {
        NSSize(width: 8 + 20 + 6 + label.intrinsicContentSize.width + 12, height: 32)
    }

    override func layout() {
        super.layout()
        background.frame = bounds
        content.frame = bounds
        close.frame = NSRect(x: 8, y: (bounds.height - 20) / 2, width: 20, height: 20)
        let ls = label.intrinsicContentSize
        label.frame = NSRect(x: close.frame.maxX + 6, y: (bounds.height - ls.height) / 2, width: ls.width, height: ls.height)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func closeTapped() { onClose?() }
}
