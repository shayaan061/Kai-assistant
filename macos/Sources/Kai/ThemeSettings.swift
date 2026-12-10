import AppKit
import SwiftUI

struct KaiPalette {
    static let black = KaiPalette(background: 0x0B0B0D, accent: 0xA498FB)

    let background: Color
    let accent: Color
    let scheme: ColorScheme

    init(background: UInt32, accent: UInt32) {
        let base = Self.channels(background)
        let tint = Self.channels(accent)
        let luminance = Self.luminance(base)
        let prefersDark = luminance < 0.179
        let target = prefersDark ? 1.0 : 0.0
        var adjusted = tint
        for step in 0...20 {
            let fraction = Double(step) / 20
            adjusted = tint.map { $0 + (target - $0) * fraction }
            let other = Self.luminance(adjusted)
            if (max(luminance, other) + 0.05) / (min(luminance, other) + 0.05) >= 4.5 { break }
        }
        self.background = Color(red: base[0], green: base[1], blue: base[2])
        self.accent = Color(red: adjusted[0], green: adjusted[1], blue: adjusted[2])
        self.scheme = prefersDark ? .dark : .light
    }

    static func color(_ rgb: UInt32) -> Color {
        let values = channels(rgb)
        return Color(red: values[0], green: values[1], blue: values[2])
    }

    static func rgb(_ color: Color) -> UInt32? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
        guard components.allSatisfy(\.isFinite) else { return nil }
        return components.reduce(0) { ($0 << 8) | UInt32((min(max($1, 0), 1) * 255).rounded()) }
    }

    private static func channels(_ rgb: UInt32) -> [Double] {
        [16, 8, 0].map { Double((rgb >> $0) & 0xFF) / 255 }
    }

    private static func luminance(_ values: [Double]) -> Double {
        let linear = values.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }
}

extension EnvironmentValues {
    @Entry var kaiPalette = KaiPalette.black
}

@MainActor @Observable
final class KaiAppearance {
    enum Theme: String, CaseIterable, Identifiable {
        case black = "Black", custom = "Custom"
        var id: Self { self }
    }

    private let defaults: UserDefaults
    var theme: Theme { didSet { defaults.set(theme.rawValue, forKey: "kaiTheme") } }
    var customBackground: UInt32 { didSet { defaults.set(Int(customBackground), forKey: "kaiThemeBackground") } }
    var customAccent: UInt32 { didSet { defaults.set(Int(customAccent), forKey: "kaiThemeAccent") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = defaults.string(forKey: "kaiTheme").flatMap(Theme.init(rawValue:)) ?? .black
        customBackground = Self.storedColor("kaiThemeBackground", in: defaults) ?? 0x0B0B0D
        customAccent = Self.storedColor("kaiThemeAccent", in: defaults) ?? 0xA498FB
    }

    var palette: KaiPalette {
        theme == .black ? .black : KaiPalette(background: customBackground, accent: customAccent)
    }

    private static func storedColor(_ key: String, in defaults: UserDefaults) -> UInt32? {
        guard let value = defaults.object(forKey: key) as? Int, (0...0xFFFFFF).contains(value) else { return nil }
        return UInt32(value)
    }
}

struct ThemeSettings: View {
    @Bindable var appearance: KaiAppearance

    var body: some View {
        let palette = appearance.palette
        Form {
            Picker("Theme", selection: $appearance.theme) {
                ForEach(KaiAppearance.Theme.allCases) { theme in
                    Text(theme.rawValue).tag(theme)
                }
            }
            if appearance.theme == .custom {
                ColorPicker("Background", selection: color(\.customBackground), supportsOpacity: false)
                ColorPicker("Accent", selection: color(\.customAccent), supportsOpacity: false)
            }
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .frame(minHeight: 195)
        .tint(palette.accent)
        .preferredColorScheme(palette.scheme)
    }

    private func color(_ key: ReferenceWritableKeyPath<KaiAppearance, UInt32>) -> Binding<Color> {
        Binding {
            KaiPalette.color(appearance[keyPath: key])
        } set: { value in
            if let rgb = KaiPalette.rgb(value) { appearance[keyPath: key] = rgb }
        }
    }
}
