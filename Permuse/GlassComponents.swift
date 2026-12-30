import SwiftUI

/// The mark stays legible if the user switches to a light theme or hides effects.
struct PermuseEmblem: View {
    var width: CGFloat = 194
    var active = true
    var composing = false
    @AppMotion private var motion
    @State private var ready = false

    var body: some View {
        LivingHalo(active: active, markWidth: width, subdued: composing)
            .frame(width: width, height: width * 2 / 3)
            .scaleEffect(ready || motion.reduced ? 1 : 0.86)
            .opacity(ready || motion.reduced ? 1 : 0)
            .onAppear { withAnimation(motion.arrival) { ready = true } }
            .accessibilityHidden(true)
    }
}

private struct ComposerGlyphShift: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var composerGlyphShift: CGFloat {
        get { self[ComposerGlyphShift.self] }
        set { self[ComposerGlyphShift.self] = newValue }
    }
}

struct ComposerGlyph: View {
    let name: String
    var primary = false
    var pulse = false
    var marked = false
    var iconSize: CGFloat = 22
    @AppMotion private var motion
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.composerGlyphShift) private var shift
    @Environment(\.layoutDirection) private var direction
    var body: some View {
        Image(systemName: name)
            .font(.system(size: primary ? 20 : iconSize, weight: primary ? .semibold : .medium))
            .foregroundStyle(primary && enabled ? Ink.canvas : (enabled ? Ink.paper : Ink.muted))
            .contentTransition(motion.glyph)
            .animation(motion.feedback, value: name)
            .frame(width: primary ? 38 : 36, height: primary ? 38 : 36)
            .background(primary ? (enabled ? Ink.accent : Ink.paper.opacity(0.11)) : .clear, in: Circle())
            .background {
                if primary && enabled && !solid && WorkspaceAppearance.shared.glassStrength > 0 {
                    Circle().fill(Color.black.opacity(0.22)).blur(radius: 3).offset(y: 2)
                        .allowsHitTesting(false)
                }
            }
            .overlay { if pulse { SendPulse() } }
            .scaleEffect(primary && !enabled && !motion.reduced ? 0.97 : 1)
            .animation(motion.arrival, value: enabled)
            .overlay(alignment: .bottom) {
                if marked { Circle().fill(Ink.accent).frame(width: 4, height: 4) }
            }
            // Move only the artwork inside its own non-overlapping tap target.
            .offset(x: direction == .rightToLeft ? -shift : shift)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

struct ComposerPanel<Editor: View, Actions: View>: View {
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var type
    var focused: Bool
    var busy: Bool
    var actionSpacing: CGFloat = 2
    var editorTrailingInset: CGFloat = 11
    @ViewBuilder let editor: () -> Editor
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        let horizontal = heightClass == .compact && !type.isAccessibilitySize
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            editor().padding(.leading, 11).padding(.trailing, horizontal ? 0 : editorTrailingInset)
            HStack(spacing: actionSpacing) { actions() }
                .foregroundStyle(Ink.paper)
                .frame(minHeight: 44)
                .fixedSize(horizontal: horizontal, vertical: false)
                .layoutPriority(horizontal ? 1 : 0)
        }
        .padding(.horizontal, 6)
        .padding(.top, horizontal ? 4 : 5)
        .padding(.bottom, horizontal ? 4 : 6)
        // An overlay above native glass can intercept the iOS 26 accessibility
        // hit test while the keyboard moves. Keep decoration below the buttons.
        .background {
            if focused || busy {
                ComposerLight(focused: focused, busy: busy)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .floating(28, prominent: true)
        .buttonStyle(Press())
    }
}

/// Keep a single route hint adjacent to the attachments. Unknown support is
/// explicitly allowed. We never silently switch the provider or drop an image.
struct PhotoRouteHint: View {
    @EnvironmentObject private var studio: Studio
    let selectRoute: () -> Void
    @AppStorage("privacy.shield") private var shield = false
    @State private var showShield = false
    private var model: String? { studio.routeModel }
    private var support: Bool? { model.flatMap { studio.routeProvider?.supportsImages($0) } }

    @ViewBuilder var body: some View {
        if !studio.pendingPhotoImports.isEmpty {
            Label("Preparing photos…", systemImage: "photo.stack").font(.footnote).foregroundStyle(Ink.muted)
                .padding(.horizontal, 10).frame(minHeight: 32)
        } else if !studio.draftPhotos.isEmpty || studio.uploadDraft.map({ UploadContent.imageType(mime: $0.mime, data: $0.data, filename: $0.name) != nil || UploadContent.looksLikeRasterImage(mime: $0.mime, filename: $0.name) }) == true {
            if studio.routeProvider == nil || model == nil || support == false {
                Button(action: selectRoute) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
                        Text(support == false ? "Text-only model. Choose a model with vision." : "Choose a model to send photos.")
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption2.bold())
                    }
                    .font(.footnote.weight(.medium)).foregroundStyle(Ink.paper)
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .background(Ink.raised, in: RoundedRectangle(cornerRadius: 16))
                }.accessibilityIdentifier("photo-route-action")
            } else if shield {
                Button { showShield = true } label: {
                    Label("Review in Privacy Shield", systemImage: "checkmark.shield")
                        .font(.footnote.weight(.medium)).frame(minHeight: 44).padding(.horizontal, 10)
                }
                .sheet(isPresented: $showShield) {
                    NavigationStack {
                        OutgoingReview().toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { showShield = false } }
                        }
                    }.environmentObject(studio)
                }
            }
        }
    }
}
