import SwiftUI
import UIKit

/// Hit targets and system insets stay independent of the eight-point scale.
enum Space {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 16
    static let lg: CGFloat = 24
    static let xl: CGFloat = 32
}

enum Ink {
    private static var palette: WorkspacePalette { WorkspaceAppearance.shared.palette }
    static var canvas: Color { WorkspaceAppearance.color(palette.canvas) }
    static var drawer: Color { WorkspaceAppearance.color(palette.drawer) }
    static var surface: Color { WorkspaceAppearance.color(palette.surface) }
    static var raised: Color { WorkspaceAppearance.color(palette.raised) }
    static var paper: Color { WorkspaceAppearance.color(palette.paper) }
    static var line: Color { paper.opacity(0.13) }
    static var muted: Color { WorkspaceAppearance.color(palette.muted) }
    static var accent: Color { WorkspaceAppearance.shared.controlAccent }
    static var ember: Color { WorkspaceAppearance.color(palette.ember) }
    static var warning: Color {
        WorkspaceAppearance.color(WorkspaceAppearance.shared.theme.scheme == .dark ? 0xFFBB75 : 0x815011)
    }
    static var error: Color {
        WorkspaceAppearance.color(WorkspaceAppearance.shared.theme.scheme == .dark ? 0xFF928C : 0x942E28)
    }
    static var selectedSurface: Color { accent.opacity(0.11) }
    static var controlSurface: Color { paper.opacity(0.08) }
    static var placeholder: Color { paper.opacity(0.14) }
    static var focusRing: Color { accent.opacity(0.52) }
    static var success: Color {
        WorkspaceAppearance.color(WorkspaceAppearance.shared.theme.scheme == .dark ? 0x8FDCBC : 0x225D48)
    }
}

/// The parent describes the pending action once, including for groups of photos.
struct LoadingPlaceholder: View {
    var radius: CGFloat = Space.sm

    var body: some View {
        let fill = Ink.placeholder
        MotionClock(running: true) { time in
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(fill)
                .opacity(time == 0 ? 1 : 0.8 + 0.2 * cos(time * .pi))
        }
    }
}

/// Keep neighboring controls in a single sampling pass and keep their edges separate.
struct GlassGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content

    @ViewBuilder var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 3) { content() }
        } else { content() }
        #else
        content()
        #endif
    }
}

struct ToolSymbol: View {
    let name: String
    var size: CGFloat = 36
    var body: some View {
        Image(systemName: name)
            .font(.system(size: size * 0.46, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(Ink.paper)
            .frame(width: size, height: size)
            .background(Ink.controlSurface, in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: size * 0.32, style: .continuous).strokeBorder(Ink.line, lineWidth: 0.6) }
            .accessibilityHidden(true)
    }
}

/// Translucent Apple Liquid Glass surface for floating pills, controls, menus, and sheets.
private struct FloatingSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S
    var prominent: Bool = false
    var interactive: Bool = false

    @ViewBuilder func body(content: Content) -> some View {
        let strength = WorkspaceAppearance.shared.glassStrength
        if opaque || contrast == .increased || strength == 0 {
            content
                .background(Ink.raised, in: shape)
                .overlay {
                    shape.strokeBorder(contrast == .increased ? Ink.muted : Ink.line, lineWidth: 1)
                        .allowsHitTesting(false)
                }
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26, *) {
                let glass = Glass.regular.tint(Ink.raised.opacity(1 - strength * (prominent ? 0.82 : 0.92)))
                content.glassEffect(interactive ? glass.interactive() : glass, in: shape)
            } else { fallback(content) }
            #else
            fallback(content)
            #endif
        }
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(Ink.raised.opacity(1 - 0.72 * WorkspaceAppearance.shared.glassStrength)) }
                    .overlay {
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Ink.paper.opacity(prominent ? 0.085 : 0.055),
                                    Ink.surface.opacity(prominent ? 0.46 : 0.54)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Ink.paper.opacity(0.32), Ink.paper.opacity(0.07), Ink.paper.opacity(0.19)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.85
                )
                .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.18), radius: prominent ? 9 : 5, y: prominent ? 4 : 2)
    }
}

struct InsetPanel: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    var fill: Color = Ink.surface
    var radius: CGFloat = 18

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    func body(content: Content) -> some View {
        let strength = WorkspaceAppearance.shared.glassStrength
        if opaque || contrast == .increased || strength == 0 {
            content
                .background(fill, in: shape)
                .overlay {
                    shape.strokeBorder(contrast == .increased ? Ink.muted : Ink.line, lineWidth: contrast == .increased ? 1.5 : 0.8)
                        .allowsHitTesting(false)
                }
        } else {
            content
                .background {
                    shape.fill(fill)
                        .overlay { shape.fill(LinearGradient(colors: [Ink.paper.opacity(0.045 * strength), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)) }
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Ink.paper.opacity(0.17), Ink.paper.opacity(0.045), Ink.paper.opacity(0.1)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
                    .allowsHitTesting(false)
                }
        }
    }
}

extension View {
    func floating(_ radius: CGFloat = 30, prominent: Bool = false) -> some View {
        modifier(FloatingSurface(shape: RoundedRectangle(cornerRadius: radius, style: .continuous), prominent: prominent))
    }

    func floatingCapsule(prominent: Bool = false, interactive: Bool = false) -> some View {
        modifier(FloatingSurface(shape: Capsule(), prominent: prominent, interactive: interactive))
    }

    func floatingCircle(prominent: Bool = false) -> some View {
        modifier(FloatingSurface(shape: Circle(), prominent: prominent, interactive: true))
    }

    func panel(_ fill: Color = Ink.surface, radius: CGFloat = 18) -> some View {
        modifier(InsetPanel(fill: fill, radius: radius))
    }

    /// Match the bottom dock’s visible surface rather than the full-width tab-bar host.
    func bottomPillWidth(nativeDock: Bool = false) -> some View {
        frame(maxWidth: 620).padding(.horizontal, nativeDock ? 20 : 14)
    }

    func canvas() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Ink.canvas)
            .foregroundStyle(Ink.paper)
    }

    /// Style scrolling lists and forms with the chosen canvas and translucent glass navigation chrome.
    func folioForm() -> some View {
        scrollContentBackground(.hidden)
            .background(Ink.canvas)
            .tint(Ink.accent)
            .listSectionSpacing(Space.lg)
            .environment(\.defaultMinListRowHeight, 48)
            .scrollDismissesKeyboard(.interactively)
    }
}

/// Two-line minimal drawer menu glyph matching the iOS glass burger style.
struct BurgerGlyph: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Capsule().fill(Ink.paper).frame(width: 19, height: 1.75)
            Capsule().fill(Ink.paper).frame(width: 13, height: 1.75)
        }
        .accessibilityHidden(true)
    }
}

struct Press: ButtonStyle {
    @AppMotion private var motion
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.65)
            .scaleEffect(configuration.isPressed ? motion.policy.pressScale : 1)
            .animation(motion.reduced ? nil : .easeOut(duration: configuration.isPressed ? 0.085 : 0.16), value: configuration.isPressed)
    }
}

struct Kicker: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Ink.muted) }
}

struct Seal: View {
    var size: CGFloat = 56
    var tint: Color? = nil
    var body: some View {
        let ink = tint ?? Ink.paper
        let solid = tint != nil
        Canvas { context, bounds in
            context.translateBy(x: bounds.width / 2, y: bounds.height / 2)
            // The tips of the rotated arms extend beyond the 400-unit design square.
            let side = min(bounds.width, bounds.height) * 0.91
            EmblemArtwork.drawSeal(in: context, side: side, ink: ink, solid: solid)
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct ActionLabel: View {
    let title: String; var icon: String = "arrow.right"; var filled = false
    var body: some View {
        HStack {
            Text(title).font(.headline).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Image(systemName: icon).font(.body.weight(.semibold)).accessibilityHidden(true)
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 48)
        .foregroundStyle(filled ? Ink.canvas : Ink.paper)
        .background(filled ? Ink.accent : Ink.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct Intro: View {
    let index: String; let title: String; let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.title2.bold()).tracking(-0.45).accessibilityAddTraits(.isHeader)
            Text(detail).font(.subheadline).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Waiting: View {
    var body: some View {
        HStack(spacing: 10) {
            ThinkingLights()
            Text("Thinking…").font(.subheadline.weight(.medium)).foregroundStyle(Ink.muted)
        }.accessibilityElement(children: .combine).accessibilityLabel("Waiting for reply")
    }
}

struct CopyControl: View {
    var text: String; var label = "Copy"; @State private var copied = false; @State private var sequence = 0; @AppMotion private var motion
    var body: some View {
        Button {
            UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
            withAnimation(motion.feedback) { copied = true; sequence += 1 }
        } label: {
            Label(copied ? "Copied" : label, systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.caption.weight(.medium))
                .foregroundStyle(copied ? Ink.success : Ink.muted)
                .frame(minWidth: 44, minHeight: 44)
                .contentTransition(motion.glyph)
        }
        .buttonStyle(Press())
        .sensoryFeedback(.success, trigger: sequence)
        .task(id: sequence) {
            if copied {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { copied = false }
            }
        }
    }
}

struct NoteBox: View {
    let icon: String; let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).foregroundStyle(Ink.accent).accessibilityHidden(true)
            Text(text).font(.footnote).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.padding(.vertical, 8)
    }
}
