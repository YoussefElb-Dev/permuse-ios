import Observation
import SwiftUI
import UIKit

struct WorkspacePalette {
    let canvas, drawer, surface, raised, paper, muted, accent, ember: Int
}

enum WorkspaceTheme: String, CaseIterable {
    case graphite = "Graphite", oled = "OLED", warm = "Warm light", sepia = "Sepia"

    var title: String { self == .graphite ? "Black glass" : rawValue }
    var scheme: ColorScheme { self == .warm || self == .sepia ? .light : .dark }
    var palette: WorkspacePalette {
        switch self {
        case .graphite, .oled:
            return WorkspacePalette(canvas: self == .oled ? 0 : 0x0A0A0C, drawer: self == .oled ? 0 : 0x101013,
                                    surface: self == .oled ? 0x101012 : 0x17171B, raised: self == .oled ? 0x202024 : 0x242429,
                                    paper: 0xF7F7FA, muted: 0xAAAAB3, accent: 0xF1F2F7, ember: 0xFF9E8C)
        case .warm:
            return WorkspacePalette(canvas: 0xFFFBF4, drawer: 0xF5F0E6, surface: 0xFAF5EC, raised: 0xEAE4D9,
                                    paper: 0x242520, muted: 0x5C6058, accent: 0x296047, ember: 0x993813)
        case .sepia:
            return WorkspacePalette(canvas: 0xF4E6CC, drawer: 0xEADABC, surface: 0xF8EEDC, raised: 0xE4D3B2,
                                    paper: 0x382716, muted: 0x695138, accent: 0x7C411B, ember: 0x903018)
        }
    }
}

struct TabLayout {
    let all: [Studio.Tab]
    let hidden: Set<Studio.Tab>

    init(order: String, hidden: String) {
        let defaults = Studio.Tab.destinations
        func decode(_ names: String) -> [Studio.Tab] {
            names.split(separator: ",").compactMap { name in defaults.first { $0.title == name } }
        }
        var seen = Set<Studio.Tab>()
        all = (decode(order) + defaults).filter { seen.insert($0).inserted }
        self.hidden = Set(decode(hidden)).subtracting([.chat])
    }

    // Drawer, keyboard, and widget destinations stay reachable, even when not pinned.
    func visible(selecting tab: Studio.Tab) -> [Studio.Tab] {
        all.filter { !hidden.contains($0) || $0 == tab }
    }
}

/// Observation also tracks Ink reads in SwiftUI bodies inside UIKit-hosted tabs.
@Observable final class WorkspaceAppearance {
    static let shared = WorkspaceAppearance()
    private let defaults: UserDefaults
    private var adjustedAccent: Int?
    var theme: WorkspaceTheme { didSet { defaults.set(theme.rawValue, forKey: "appearance.theme"); updateAccent() } }
    var accentRGB: Int? { didSet { defaults.set(accentRGB, forKey: "appearance.accent"); updateAccent() } }
    var glassStrength: Double { didSet { defaults.set(glassStrength, forKey: "appearance.glass") } }
    var order: String { didSet { defaults.set(order, forKey: "appearance.order") } }
    var hidden: String { didSet { defaults.set(hidden, forKey: "appearance.hidden") } }
    var layout: TabLayout { TabLayout(order: order, hidden: hidden) }
    var palette: WorkspacePalette { theme.palette }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = WorkspaceTheme(rawValue: defaults.string(forKey: "appearance.theme") ?? "") ?? .graphite
        accentRGB = defaults.object(forKey: "appearance.accent") as? Int
        glassStrength = Self.clamp(defaults.object(forKey: "appearance.glass") as? Double ?? 1)
        order = defaults.string(forKey: "appearance.order") ?? ""
        hidden = defaults.string(forKey: "appearance.hidden") ?? ""
        updateAccent()
    }

    static func clamp(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 1 }

    static func color(_ rgb: Int) -> Color {
        Color(.sRGB, red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255, opacity: 1)
    }

    /// The same accent tints thin icons, text, and filled buttons. A saved
    /// color may become illegible after a theme change. Adjust only the
    /// displayed shade, preserving the original choice in settings.
    static func readableAccent(_ rgb: Int, on background: Int, light: Bool) -> Int {
        func components(_ value: Int) -> [Double] {
            [16, 8, 0].map { Double((value >> $0) & 255) / 255 }
        }
        func luminance(_ channels: [Double]) -> Double {
            let linear = channels.map { value in
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let base = luminance(components(background))
        let original = components(rgb)
        let edge = light ? 0.0 : 1.0
        for step in 0...32 {
            let mix = Double(step) / 32
            let adjusted = original.map { ($0 + (edge - $0) * mix) * 255 }
            let bytes = adjusted.map { Int($0.rounded()) }
            let value = luminance(bytes.map { Double($0) / 255 })
            if (max(value, base) + 0.05) / (min(value, base) + 0.05) >= 4.5 {
                return (bytes[0] << 16) | (bytes[1] << 8) | bytes[2]
            }
        }
        return light ? 0 : 0xFFFFFF
    }

    private func updateAccent() {
        adjustedAccent = accentRGB.map { Self.readableAccent($0, on: palette.raised, light: theme.scheme == .light) }
    }

    var controlAccent: Color { Self.color(adjustedAccent ?? palette.accent) }

    var accent: Color {
        get { Self.color(accentRGB ?? palette.accent) }
        set {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, alpha: CGFloat = 0
            guard UIColor(newValue).getRed(&r, green: &g, blue: &b, alpha: &alpha) else { return }
            func byte(_ component: CGFloat) -> Int { Int((Self.clamp(Double(component)) * 255).rounded()) }
            accentRGB = (byte(r) << 16) | (byte(g) << 8) | byte(b)
        }
    }
}

/// A small, content-free chat specimen lets people compare the canvas,
/// message, composer and dock without revealing a conversation in Settings.
private struct ThemePreview: View {
    let theme: WorkspaceTheme
    let selected: Bool
    let strength: Double
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let palette = theme.palette
        let paper = WorkspaceAppearance.color(palette.paper)
        let raised = WorkspaceAppearance.color(palette.raised)
        let glass = solid || contrast == .increased ? 0 : strength
        let shape = RoundedRectangle(cornerRadius: Space.md, style: .continuous)
        VStack(spacing: Space.sm) {
            HStack {
                Seal(size: 18, tint: paper)
                Spacer()
                Capsule().fill(raised).frame(width: 36, height: 12)
            }
            HStack(spacing: Space.xs) {
                Image(systemName: "plus").font(.system(size: 9, weight: .semibold))
                Spacer(minLength: Space.xs)
                Circle().fill(paper).frame(width: 10, height: 10)
            }
            .foregroundStyle(paper)
            .padding(.horizontal, Space.sm).frame(height: 20)
            .background(raised.opacity(1 - 0.35 * glass), in: Capsule())
            .overlay { Capsule().strokeBorder(paper.opacity(0.08 + 0.22 * glass), lineWidth: 1) }
            HStack(spacing: Space.sm) {
                Capsule().fill(paper.opacity(0.75)).frame(width: 16, height: 5)
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(paper.opacity(0.5)).frame(width: 4, height: 4)
                }
            }
            .frame(maxWidth: .infinity).frame(height: 12)
            .background(raised.opacity(1 - 0.45 * glass), in: Capsule())
        }
        .padding(Space.sm)
        .background(WorkspaceAppearance.color(palette.canvas), in: shape)
        .overlay { shape.strokeBorder(selected ? Ink.accent : Ink.line, lineWidth: selected ? 2 : 1) }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct AppearancePanel: View {
    @Bindable private var appearance = WorkspaceAppearance.shared
    @AppStorage("liveStatus.enabled") private var liveEnabled = true
    @AppStorage("appearance.liveMotion") private var liveMotion = true
    @Environment(\.dynamicTypeSize) private var type
    @AppMotion private var motion

    var body: some View {
        Form {
            Section {
                LazyVGrid(columns: type >= .xxLarge ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 116), spacing: Space.md)], spacing: Space.md) {
                    ForEach(WorkspaceTheme.allCases, id: \.self) { theme in
                        let selected = theme == appearance.theme
                        Button { appearance.theme = theme } label: {
                            VStack(alignment: .leading, spacing: Space.sm) {
                                ThemePreview(theme: theme, selected: selected, strength: appearance.glassStrength)
                                HStack(spacing: Space.xs) {
                                    Text(theme.title).font(.subheadline.weight(.medium)).foregroundStyle(Ink.paper)
                                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.footnote).foregroundStyle(Ink.accent).accessibilityHidden(true)
                                    }
                                }
                            }
                        }
                        .buttonStyle(Press()).accessibilityLabel(theme.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(.vertical, Space.sm)
                .sensoryFeedback(.selection, trigger: appearance.theme)
                .animation(motion.feedback, value: appearance.theme)
                ColorPicker("Accent", selection: $appearance.accent, supportsOpacity: false)
                if appearance.accentRGB != nil { Button("Use theme accent") { appearance.accentRGB = nil } }
            } header: {
                Text("Palette")
            } footer: {
                Text("Black glass uses a charcoal canvas. OLED uses pure black.")
            }.listRowBackground(Ink.surface)
            Section {
                HStack {
                    Label("Glass", systemImage: "square.stack.3d.up")
                    Spacer()
                    Text(appearance.glassStrength, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                        .contentTransition(motion.reduced ? .identity : .numericText())
                        .animation(motion.feedback, value: appearance.glassStrength)
                }
                Slider(value: $appearance.glassStrength, in: 0...1, step: 0.05).accessibilityLabel("Glass strength")
                Toggle(isOn: $liveMotion) { Label("Live motion", systemImage: "waveform") }
                    .accessibilityIdentifier("live-motion")
            } footer: {
                Text("Set glass to zero for solid controls. Live effects pause in Low Power Mode and respect Reduce Motion.")
            }.listRowBackground(Ink.surface)
            Section {
                ForEach(appearance.layout.all, id: \.self) { tab in
                    Toggle(isOn: Binding(get: { !appearance.layout.hidden.contains(tab) }, set: { visible in
                        var hidden = appearance.layout.hidden
                        if visible { hidden.remove(tab) } else { hidden.insert(tab) }
                        appearance.hidden = hidden.map(\.title).sorted().joined(separator: ",")
                    })) { Label(tab.title, systemImage: tab.glyph) }.disabled(tab == .chat)
                }.onMove { indices, destination in
                    var tabs = appearance.layout.all
                    tabs.move(fromOffsets: indices, toOffset: destination)
                    appearance.order = tabs.map(\.title).joined(separator: ",")
                }
                Button("Reset tabs") { appearance.order = ""; appearance.hidden = "" }
            } header: {
                HStack { Text("Navigation tabs"); Spacer(); EditButton() }
            } footer: {
                Text("Use Edit to reorder. Chat stays pinned. Hidden tabs reappear while you’re using them.")
            }.listRowBackground(Ink.surface)
            Section {
                Toggle("Live Activities", isOn: $liveEnabled)
            } footer: {
                Text("Show activity status without conversation text on the Lock Screen and Dynamic Island. Widgets open shortcuts after unlock.")
            }.listRowBackground(Ink.surface)
        }
        .folioForm().navigationTitle("Appearance").navigationBarTitleDisplayMode(.inline)
    }
}
