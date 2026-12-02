import SwiftUI
import ServiceManagement
import Sparkle

@main
struct ColorPickerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    init() { RenderMode.runIfRequested() }
    var body: some Scene { Settings { EmptyView() } }
}

/// Statusleisten-Icon + NSPopover mit Pfeil (Apple-Standard-Optik).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private let store = ColorStore.shared
    /// Sparkle: prüft automatisch auf neue Versionen (Feed in Info.plist: SUFeedURL).
    let updater = SPUStandardUpdaterController(startingUpdater: !CommandLine.arguments.contains("--render") && !CommandLine.arguments.contains("--capture-test"),
                                               updaterDelegate: nil, userDriverDelegate: nil)

    func applicationDidFinishLaunching(_ n: Notification) {
        guard !CommandLine.arguments.contains("--render") else { return }

        let hc = NSHostingController(rootView: PopoverView(store: store, onPick: { [weak self] in self?.startPick() },
                                                      onCheckUpdates: { [weak self] in self?.checkForUpdates() }))
        hc.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hc
        popover.behavior = .transient
        popover.animates = true

        let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = it.button {
            b.image = NSImage(systemSymbolName: "eyedropper.halffull", accessibilityDescription: "Color Picker")
            b.target = self
            b.action = #selector(toggle)
        }
        item = it

        // Diagnose: `--capture-test` prüft die Bildschirmaufnahme, schreibt ins Log und beendet sich
        if CommandLine.arguments.contains("--capture-test") {
            Task { @MainActor in
                let b = Bundle.main
                DiagLog.write("Test: Pfad=\(b.bundlePath) Version=\(b.infoDictionary?["CFBundleShortVersionString"] ?? "?") preflight=\(CGPreflightScreenCaptureAccess()) screens=\(NSScreen.screens.count)")
                do {
                    let shots = try await PickerController.capture()
                    DiagLog.write("Test: OK, \(shots.count) Bildschirm(e): " + shots.map { "\($0.image.width)x\($0.image.height)" }.joined(separator: ", "))
                } catch {
                    DiagLog.write("Test: FEHLER \(error)")
                }
                NSApp.terminate(nil)
            }
            return
        }

        // Debug: `--demo` öffnet Popover und Ergebnis-Fenster zum Anschauen
        if CommandLine.arguments.contains("--demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.toggle()
                ResultPanelController.shared.show(self?.store.latest ?? PickedColor(r: 239, g: 239, b: 239),
                                                  at: NSPoint(x: 500, y: 600))
                self?.popover.contentViewController?.view.window?.makeKey()
            }
        }

        // Autostart bei jedem Start erneut sicherstellen (Standard: an)
        LaunchAtLogin.apply()
    }

    @objc private func toggle() {
        guard let b = item?.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func checkForUpdates() {
        popover.performClose(nil)
        NSApp.activate(ignoringOtherApps: true)
        updater.checkForUpdates(nil)
    }

    private func startPick() {
        popover.performClose(nil)
        ResultPanelController.shared.close(animated: false)
        // kurz warten, bis das Popover weg ist, damit es nicht mit aufgenommen wird
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            PickerController.shared.start { color, point in
                self?.store.add(color)
                ResultPanelController.shared.show(color, at: point)
            }
        }
    }
}

/// Testmodus: `ColorPicker --render popover|result <out.png>` rendert die Oberfläche in eine PNG-Datei.
enum RenderMode {
    static func runIfRequested() {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--render"), a.count > i + 2 else { return }
        let what = a[i + 1], out = a[i + 2]
        DispatchQueue.main.async {
            let samples: [PickedColor] = [
                .init(r: 255, g: 99, b: 71), .init(r: 30, g: 144, b: 255), .init(r: 46, g: 204, b: 113),
                .init(r: 241, g: 196, b: 15), .init(r: 155, g: 89, b: 182), .init(r: 255, g: 255, b: 255),
                .init(r: 20, g: 20, b: 20), .init(r: 236, g: 112, b: 99), .init(r: 52, g: 73, b: 94),
            ]
            let view: AnyView = what == "result"
                ? AnyView(ResultView(color: samples[0], onClose: {}))
                : AnyView(PopoverView(store: ColorStore(sample: what == "empty" ? [] : samples), onPick: {}, onCheckUpdates: {}))
            let host = NSHostingView(rootView: view.background(Color(white: 0.17)))
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: .darkAqua); w.backgroundColor = NSColor(white: 0.16, alpha: 1)
            w.contentView = host
            w.setFrameOrigin(NSPoint(x: 100, y: 100))
            w.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                w.setContentSize(host.fittingSize)
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.5))
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
                }
                exit(0)
            }
        }
    }
}
