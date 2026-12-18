import SwiftUI

struct ReadingStyle: Equatable, Codable {
    enum Layout: String, Codable, CaseIterable { case traditional, bubble, minimal }
    enum Face: String, Codable, CaseIterable { case system, serif, rounded, monospaced }
    enum Density: String, Codable, CaseIterable { case compact, comfortable }
    enum Spacing: String, Codable, CaseIterable { case tight, regular, open }
    enum Background: String, Codable, CaseIterable { case canvas, ocean, forest, plum, custom }

    var layout = Layout.traditional
    var face = Face.system
    var density = Density.comfortable
    var spacing = Spacing.regular
    var background = Background.canvas
    var red = 0.2, green = 0.45, blue = 0.7
    var avatars = true
    var streamingEffects = true
    var suggestions = true

    var fontDesign: Font.Design {
        switch face {
        case .system: return .default
        case .serif: return .serif
        case .rounded: return .rounded
        case .monospaced: return .monospaced
        }
    }
    var messageSpacing: CGFloat { density == .compact ? 10 : 24 }
    var blockSpacing: CGFloat { density == .compact ? 6 : 12 }
    func lineSpacing(_ size: ChatReadingSize) -> CGFloat {
        size.lineSpacing + (spacing == .open ? 4 : spacing == .tight ? -3 : 0)
    }
    var tint: Color {
        switch background {
        case .canvas: return .clear
        case .ocean: return .cyan
        case .forest: return .green
        case .plum: return .purple
        case .custom: return Color(red: red, green: green, blue: blue)
        }
    }
}

// One value for views to observe and compare, not a defaults read per message.
@propertyWrapper struct ReadingPreferences: DynamicProperty {
    @AppStorage("chat.readingStyle.v1") private var data = Data()
    var wrappedValue: ReadingStyle {
        get { (try? JSONDecoder().decode(ReadingStyle.self, from: data)) ?? ReadingStyle() }
        nonmutating set { if let value = try? JSONEncoder().encode(newValue) { data = value } }
    }
    var projectedValue: Binding<ReadingStyle> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}

struct ReadingBackground: View {
    let style: ReadingStyle
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var body: some View {
        Ink.canvas.overlay {
            if contrast != .increased && !opaque {
                LinearGradient(colors: [style.tint.opacity(0.14), style.tint.opacity(0.045)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// Navigation destination for the Reading section of ConversationTools.
struct ReadingOptions: View {
    @ReadingPreferences private var style
    @AppStorage("chat.readingSize") private var size = ChatReadingSize.standard.rawValue

    var body: some View {
        Form {
            Section("Preview") {
                let readingSize = ChatReadingSize(rawValue: size) ?? .standard
                VStack(alignment: .leading, spacing: style.messageSpacing) {
                    Text("How does this look?").padding(8)
                        .background(style.layout == .minimal ? .clear : Ink.raised, in: RoundedRectangle(cornerRadius: 12))
                        .frame(maxWidth: .infinity, alignment: style.layout == .minimal ? .leading : .trailing)
                    HStack(alignment: .top) {
                        if style.avatars { Seal(size: 18, tint: Ink.accent).accessibilityHidden(true) }
                        Text("This is your reading view.\nLine spacing adjusts here.")
                    }.padding(8).background(style.layout == .bubble ? Ink.surface : .clear, in: RoundedRectangle(cornerRadius: 12))
                }
                .font(readingSize.bodyFont).fontDesign(style.fontDesign).lineSpacing(style.lineSpacing(readingSize))
                .padding(12).background(ReadingBackground(style: style)).clipShape(RoundedRectangle(cornerRadius: 14))
            }
            Section("Messages") {
                choice("Layout", $style.layout)
                choice("Font", $style.face)
                Picker("Text size", selection: $size) {
                    ForEach(ChatReadingSize.allCases) { Text($0.title).tag($0.rawValue) }
                }
                choice("Line spacing", $style.spacing)
                choice("Density", $style.density)
                Toggle("Show avatars", isOn: $style.avatars)
                Toggle("Streaming effects", isOn: $style.streamingEffects)
                Toggle("Follow-up suggestions", isOn: $style.suggestions)
            }
            Section {
                choice("Background", $style.background)
                if style.background == .custom {
                    ColorPicker("Custom tint", selection: customTint, supportsOpacity: false)
                }
            } footer: {
                Text("Tints stay dark for legibility. Increase Contrast or Reduce Transparency uses the plain canvas. Reduce Motion disables streaming effects.")
            }
            Button("Reset reading options") { style = ReadingStyle(); size = ChatReadingSize.standard.rawValue }
        }.folioForm().navigationTitle("Reading options").navigationBarTitleDisplayMode(.inline)
    }

    private func choice<T: RawRepresentable & CaseIterable & Hashable>(_ title: String, _ value: Binding<T>) -> some View where T.RawValue == String {
        Picker(title, selection: value) {
            ForEach(Array(T.allCases), id: \.self) { Text($0.rawValue.capitalized).tag($0) }
        }
    }

    private var customTint: Binding<Color> {
        Binding(get: { style.tint }, set: { color in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
            var new = style
            new.red = Double(r); new.green = Double(g); new.blue = Double(b)
            style = new
        })
    }
}
