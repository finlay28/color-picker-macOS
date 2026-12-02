import SwiftUI
import ServiceManagement

struct PopoverView: View {
    @ObservedObject var store: ColorStore
    var onPick: () -> Void
    var onCheckUpdates: () -> Void = {}
    @State private var login = LaunchAtLogin.enabled
    @State private var hasCapture = CaptureAccess.granted

    private let cardHeight: CGFloat = 54   // Swatch 38 + 2×8 Innenabstand
    private let cardGap: CGFloat = 6
    private let bottomInset: CGFloat = 10
    private let maxHistoryHeight: CGFloat = 54 * 4.5 + 6 * 4

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                PickButton(action: onPick)   // füllt die ganze Breite bis zum ⋯-Button
                SettingsMenu(store: store, login: $login, hasCapture: hasCapture, onCheckUpdates: onCheckUpdates)
            }

            if !hasCapture {
                HStack(spacing: 6) {
                    Label("Bildschirmaufnahme fehlt", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.orange)
                    Spacer(minLength: 4)
                    Button("Freigeben") {
                        CGRequestScreenCaptureAccess()
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                    }
                    Button("Neu starten") { CaptureAccess.relaunch() }
                        .help("Nach dem Freigeben nötig, damit macOS die Freigabe übernimmt")
                }
                .controlSize(.small)
                .font(.system(size: 10.5))
                .padding(.leading, 10).padding(.trailing, 4)
                .frame(height: 28)
                .glass(Capsule(), tint: .orange.opacity(0.12))
            }

            if let latest = store.latest {
                ColorCard(color: latest)
                    .padding(8)
                    .glass(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

            let older = Array(store.history.dropFirst())
            if !older.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Verlauf").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .padding(.leading, 2)
                    ScrollView(.vertical) {
                        // Jede Farbe in einem eigenen Glas-Wrapper
                        GlassGroup(spacing: 6) {
                            LazyVStack(spacing: cardGap) {
                                ForEach(older) { c in
                                    HistoryRow(color: c, onDelete: { withAnimation { store.remove(c) } })
                                        .padding(8)
                                        .frame(height: cardHeight)
                                        .glass(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                }
                            }
                            .padding(.bottom, bottomInset)   // letzte Karte kann bis über den Rand scrollen
                        }
                    }
                    .scrollIndicators(.automatic)
                    // reicht bis an den unteren Rand des Popovers (kein Abschneiden über dem Rand)
                    .frame(height: min(CGFloat(older.count) * (cardHeight + cardGap) - cardGap, maxHistoryHeight) + bottomInset)
                    .clipShape(Rectangle())
                }
            }
        }
        .padding([.top, .horizontal], 10)
        .padding(.bottom, store.history.count > 1 ? 0 : 10)
        .frame(width: 310)
        .onAppear { Task { hasCapture = await CaptureAccess.check() } }
    }
}

struct PickButton: View {
    let action: () -> Void
    var body: some View {
        if #available(macOS 26.0, *) {
            Button(action: action) { label }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .keyboardShortcut(.defaultAction)
        } else {
            Button(action: action) { label }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .keyboardShortcut(.defaultAction)
        }
    }
    private var label: some View {
        Label("Pick Color", systemImage: "eyedropper.halffull")
            .font(.system(size: 12, weight: .semibold))
            .frame(maxWidth: .infinity)
    }
}

struct SettingsMenu: View {
    @ObservedObject var store: ColorStore
    @Binding var login: Bool
    let hasCapture: Bool
    var onCheckUpdates: () -> Void = {}

    var body: some View {
        Menu {
            Toggle("Bei Login starten", isOn: $login)
            if login && LaunchAtLogin.needsApproval {
                Button("Autostart in Systemeinstellungen erlauben …") { SMAppService.openSystemSettingsLoginItems() }
            }
            Button("Verlauf leeren") { withAnimation { store.clear() } }
                .disabled(store.history.isEmpty)
            Button("Nach Updates suchen …", action: onCheckUpdates)
            Divider()
            Button("Beenden") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .glass(Circle(), interactive: true)
        .onChange(of: login) { _, on in
            LaunchAtLogin.enabled = on
        }
    }
}

/// Zwei Zeilen: oben HEX, unten RGB + HSL; links ein größeres Farbfeld.
struct HistoryRow: View {
    let color: PickedColor
    var onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Swatch(color: color, size: 38, radius: 9)
            VStack(alignment: .leading, spacing: 4) {
                CopyChip(value: color.hex, bold: true)
                HStack(spacing: 4) {
                    CopyChip(value: color.rgb)
                    CopyChip(value: color.hsl)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .contextMenu { Button("Aus Verlauf entfernen", action: onDelete) }
    }
}

/// Autostart: Standard an; wird bei JEDEM App-Start erneut registriert, damit er garantiert aktiv bleibt.
@MainActor
enum LaunchAtLogin {
    private static let key = "launchAtLogin"

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key); apply() }
    }

    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func apply() {
        let s = SMAppService.mainApp
        do {
            if enabled {
                if s.status != .enabled { try s.register() }
            } else if s.status == .enabled || s.status == .requiresApproval {
                try s.unregister()
            }
        } catch {
            NSLog("ColorPicker: Autostart konnte nicht gesetzt werden: \(error)")
        }
    }
}
