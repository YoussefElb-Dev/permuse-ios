import SwiftUI
import UIKit

enum Ink {
    private static var palette: WorkspacePalette { WorkspaceAppearance.shared.palette }
    static var canvas: Color { WorkspaceAppearance.color(palette.canvas) }
    static var drawer: Color { WorkspaceAppearance.color(palette.drawer) }
    static var surface: Color { WorkspaceAppearance.color(palette.surface) }
    static var raised: Color { WorkspaceAppearance.color(palette.raised) }
    static var paper: Color { WorkspaceAppearance.color(palette.paper) }
    static var line: Color { paper.opacity(0.14) }
    static var muted: Color { WorkspaceAppearance.color(palette.muted) }
    static var accent: Color { WorkspaceAppearance.shared.accent }
    static var ember: Color { WorkspaceAppearance.color(palette.ember) }
}

/// Translucent Apple Liquid Glass surface for floating pills, controls, menus, and sheets.
private struct FloatingSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S
    var prominent: Bool = false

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
                content.glassEffect(.regular.tint(Ink.raised.opacity(1 - strength)), in: shape)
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
                    .overlay { shape.fill(Ink.raised.opacity(1 - WorkspaceAppearance.shared.glassStrength)) }
                    .overlay {
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(prominent ? 0.12 : 0.08),
                                    Ink.surface.opacity(prominent ? 0.42 : 0.52)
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
                        colors: [.white.opacity(0.28), .white.opacity(0.06), .white.opacity(0.16)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.85
                )
                .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.26), radius: prominent ? 12 : 8, y: prominent ? 5 : 3)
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
                    shape.fill(.ultraThinMaterial)
                        .overlay { shape.fill(fill.opacity(1 - 0.32 * strength)) }
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.18), .white.opacity(0.05), .white.opacity(0.11)],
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

    func floatingCapsule(prominent: Bool = false) -> some View {
        modifier(FloatingSurface(shape: Capsule(), prominent: prominent))
    }

    func floatingCircle(prominent: Bool = false) -> some View {
        modifier(FloatingSurface(shape: Circle(), prominent: prominent))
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
            .environment(\.defaultMinListRowHeight, 46)
    }
}

/// Two-line minimal drawer menu glyph matching the iOS glass burger style.
struct BurgerGlyph: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Capsule().fill(Ink.paper).frame(width: 17, height: 1.8)
            Capsule().fill(Ink.paper).frame(width: 11, height: 1.8)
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
            .opacity(enabled ? (configuration.isPressed ? 0.74 : 1) : 0.5)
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
        if let tint {
            Image("Seal").renderingMode(.template).resizable().scaledToFit()
                .foregroundStyle(tint).frame(width: size, height: size).accessibilityHidden(true)
        } else {
            Image("Seal").resizable().scaledToFit()
                .frame(width: size, height: size).accessibilityHidden(true)
        }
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
        .background(filled ? Ink.accent : Ink.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct Intro: View {
    let index: String; let title: String; let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(.largeTitle, design: .serif)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.subheadline).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Waiting: View {
    @AppMotion private var motion
    @Environment(\.scenePhase) private var phase
    @State private var glow = false
    var body: some View {
        HStack(spacing: 9) {
            if motion.reduced || phase != .active {
                Circle().fill(Ink.accent).frame(width: 8, height: 8).accessibilityHidden(true)
            } else {
                Circle().fill(Ink.accent).frame(width: 8, height: 8)
                    .opacity(glow ? 0.45 : 1)
                    .scaleEffect(glow ? 0.85 : 1.12)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) { glow = true }
                    }
                    .accessibilityHidden(true)
            }
            Text("Waiting for reply…").font(.subheadline).foregroundStyle(Ink.muted)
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
                .foregroundStyle(copied ? Ink.accent : Ink.muted)
                .frame(minHeight: 44)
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
