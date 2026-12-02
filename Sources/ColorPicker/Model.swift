import SwiftUI
import AppKit

/// Eine gepickte Farbe (immer sRGB, 8 Bit pro Kanal).
struct PickedColor: Codable, Identifiable, Equatable {
    var id = UUID()
    var r: Int
    var g: Int
    var b: Int
    var date = Date()

    init(r: Int, g: Int, b: Int) {
        self.r = max(0, min(255, r)); self.g = max(0, min(255, g)); self.b = max(0, min(255, b))
    }

    init?(nsColor: NSColor) {
        guard let c = nsColor.usingColorSpace(.sRGB) else { return nil }
        self.init(r: Int((c.redComponent * 255).rounded()),
                  g: Int((c.greenComponent * 255).rounded()),
                  b: Int((c.blueComponent * 255).rounded()))
    }

    var hex: String { String(format: "#%02X%02X%02X", r, g, b) }
    var rgb: String { "rgb(\(r), \(g), \(b))" }

    var hsl: String {
        let (h, s, l) = hslComponents
        return "hsl(\(h), \(s)%, \(l)%)"
    }

    var hslComponents: (Int, Int, Int) {
        let rf = Double(r) / 255, gf = Double(g) / 255, bf = Double(b) / 255
        let mx = max(rf, gf, bf), mn = min(rf, gf, bf)
        let l = (mx + mn) / 2
        var h = 0.0, s = 0.0
        let d = mx - mn
        if d > 0 {
            s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
            switch mx {
            case rf: h = (gf - bf) / d + (gf < bf ? 6 : 0)
            case gf: h = (bf - rf) / d + 2
            default: h = (rf - gf) / d + 4
            }
            h *= 60
        }
        return (Int(h.rounded()) % 360, Int((s * 100).rounded()), Int((l * 100).rounded()))
    }

    /// Die wichtigsten Formate zum Kopieren.
    var formats: [(label: String, value: String)] {
        [("HEX", hex), ("RGB", rgb), ("HSL", hsl)]
    }

    var color: Color { Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255) }
    var nsColor: NSColor { NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }

    /// Helle Farben brauchen dunkle Schrift.
    var isLight: Bool { (0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)) > 160 }

    static func == (a: PickedColor, b: PickedColor) -> Bool { a.id == b.id }
}

/// Verlauf der gepickten Farben, gespeichert in UserDefaults.
@MainActor
final class ColorStore: ObservableObject {
    static let shared = ColorStore()
    @Published private(set) var history: [PickedColor] = []
    private let key = "history"
    private let limit = 100
    private var persist = true

    init(sample: [PickedColor]? = nil) {
        if let sample { history = sample; persist = false; return }
        if let d = UserDefaults.standard.data(forKey: key),
           let h = try? JSONDecoder().decode([PickedColor].self, from: d) { history = h }
    }

    var latest: PickedColor? { history.first }

    func add(_ c: PickedColor) {
        history.removeAll { $0.hex == c.hex }
        history.insert(c, at: 0)
        if history.count > limit { history.removeLast(history.count - limit) }
        save()
    }

    func remove(_ c: PickedColor) { history.removeAll { $0.id == c.id }; save() }
    func clear() { history.removeAll(); save() }

    private func save() {
        guard persist, let d = try? JSONEncoder().encode(history) else { return }
        UserDefaults.standard.set(d, forKey: key)
    }
}

enum Clipboard {
    static func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}
