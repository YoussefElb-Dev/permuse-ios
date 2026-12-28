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

struct AppearancePanel: View {
    @Bindable private var appearance = WorkspaceAppearance.shared
    @AppStorage("liveStatus.enabled") private var liveEnabled = true
    @AppStorage("appearance.liveMotion") private var liveMotion = true
    @Environment(\.dynamicTypeSize) private var type
    @AppMotion private var motion

    var body: some View {
        Form {
            Section("Palette") {
                LazyVGrid(columns: type.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 116), spacing: Space.md)], spacing: Space.md) {
                    ForEach(WorkspaceTheme.allCases, id: \.self) { theme in
                        Button { appearance.theme = theme } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Seal(size: 26, tint: WorkspaceAppearance.color(theme.palette.paper))
                                    Spacer()
                                    if theme == appearance.theme {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(WorkspaceAppearance.color(theme.palette.paper))
                                    }
                                }.padding(Space.md).frame(height: 64)
                                .background(WorkspaceAppearance.color(theme.palette.canvas), in: RoundedRectangle(cornerRadius: 15))
                                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(theme == appearance.theme ? Ink.paper : Ink.line, lineWidth: theme == appearance.theme ? 1.5 : 0.6) }
                                Text(theme.title).font(.subheadline.weight(.medium)).foregroundStyle(Ink.paper)
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                        }.buttonStyle(Press()).accessibilityAddTraits(theme == appearance.theme ? .isSelected : [])
                    }
                }.padding(.vertical, Space.sm)
                .sensoryFeedback(.selection, trigger: appearance.theme)
                .animation(motion.feedback, value: appearance.theme)
                ColorPicker("Accent", selection: $appearance.accent, supportsOpacity: false)
                if appearance.accentRGB != nil { Button("Use theme accent") { appearance.accentRGB = nil } }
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
