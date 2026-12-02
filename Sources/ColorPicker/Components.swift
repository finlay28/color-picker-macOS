import SwiftUI
import AppKit

// MARK: Liquid Glass (macOS 26), mit Fallback für ältere Systeme

extension View {
    @ViewBuilder
    func glass<S: Shape>(_ shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(makeGlass(interactive: interactive, tint: tint), in: shape)
        } else {
            self.background(shape.fill(tint?.opacity(0.5) ?? Color.primary.opacity(0.07)))
        }
    }
}

@available(macOS 26.0, *)
private func makeGlass(interactive: Bool, tint: Color?) -> Glass {
    var g = Glass.regular
    if let tint { g = g.tint(tint) }
    if interactive { g = g.interactive() }
    return g
}

/// Fasst mehrere Glas-Elemente zusammen (bessere Darstellung & Performance).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 6
    @ViewBuilder var content: Content
    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// Kopiert einen Wert und zeigt kurz einen Haken.
@MainActor
enum CopyFeedback {
    static func run(_ value: String, _ flag: Binding<Bool>) {
        Clipboard.copy(value)
        withAnimation(.easeOut(duration: 0.12)) { flag.wrappedValue = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
            withAnimation(.easeOut(duration: 0.2)) { flag.wrappedValue = false }
        }
    }
}

/// Kompakte Zeile „HEX  #FF00AA  ⧉“ – die ganze Zeile ist klickbar.
struct CopyRow: View {
    let label: String
    let value: String
    @State private var hover = false
    @State private var copied = false

    var body: some View {
        Button { CopyFeedback.run(value, $copied) } label: {
            HStack(spacing: 6) {
                Text(value)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(copied ? Color.green : (hover ? Color.primary : Color.secondary.opacity(0.7)))
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glass(RoundedRectangle(cornerRadius: 8, style: .continuous), interactive: true)
        .onHover { hover = $0 }
        .help("\(value) kopieren")
    }
}

/// Kleiner Chip für die Verlaufsliste: Klick kopiert den Wert.
struct CopyChip: View {
    let value: String
    var bold = false
    @State private var copied = false

    var body: some View {
        Button { CopyFeedback.run(value, $copied) } label: {
            ZStack {
                Text(value).opacity(copied ? 0 : 1)
                Image(systemName: "checkmark").foregroundStyle(.green).opacity(copied ? 1 : 0)
            }
            .font(.system(size: 10, weight: bold ? .semibold : .regular).monospacedDigit())
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .frame(height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glass(Capsule(), interactive: true)
        .help("\(value) kopieren")
    }
}

/// Farbfeld mit feinem Rand, damit auch Weiß/Schwarz sichtbar sind.
struct Swatch: View {
    let color: PickedColor
    var size: CGFloat = 16
    var radius: CGFloat = 5

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(color.color)
            .frame(width: size, height: size)
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
    }
}

/// Farbfeld links + HEX/RGB/HSL rechts. Im Popover und im schwebenden Fenster.
struct ColorCard: View {
    let color: PickedColor
    var body: some View {
        HStack(spacing: 8) {
            Swatch(color: color, size: 78, radius: 12)
            GlassGroup(spacing: 4) {
                VStack(spacing: 6) {
                    ForEach(color.formats, id: \.label) { f in CopyRow(label: f.label, value: f.value) }
                }
            }
        }
    }
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}
