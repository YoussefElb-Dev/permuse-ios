import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main struct PermuseWidgets: WidgetBundle {
    var body: some Widget {
        QuickAccess()
        StatusWidget()
    }
}

/// An explicit subset keeps activity-only routes out of widget configuration.
private enum Shortcut: String, AppEnum {
    case favorite, recent, prompt, voice, camera, temporary
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Permuse shortcut"
    static var caseDisplayRepresentations: [Shortcut: DisplayRepresentation] = [
        .favorite: "Favorites", .recent: "Recent chats", .prompt: "Quick prompts",
        .voice: "Voice", .camera: "Camera", .temporary: "Temporary chat"
    ]
    var route: WidgetRoute { WidgetRoute(rawValue: rawValue) ?? .prompt }
}

private struct ShortcutIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Permuse shortcut"
    @Parameter(title: "Shortcut", default: .prompt) var shortcut: Shortcut
}

private struct ShortcutEntry: TimelineEntry {
    let date = Date()
    let route: WidgetRoute
}

private struct ShortcutProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ShortcutEntry { ShortcutEntry(route: .prompt) }
    func snapshot(for configuration: ShortcutIntent, in context: Context) async -> ShortcutEntry {
        ShortcutEntry(route: configuration.shortcut.route)
    }
    func timeline(for configuration: ShortcutIntent, in context: Context) async -> Timeline<ShortcutEntry> {
        Timeline(entries: [ShortcutEntry(route: configuration.shortcut.route)], policy: .never)
    }
}

private struct QuickAccess: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "PermuseShortcuts", intent: ShortcutIntent.self, provider: ShortcutProvider()) { entry in
            ShortcutView(route: entry.route)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [Color(red: 0.12, green: 0.12, blue: 0.14), .black],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
        }
        .configurationDisplayName("Permuse shortcuts")
        .description("Choose a shortcut, or use the medium widget for all six. Chats stay in the app.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct ShortcutView: View {
    @Environment(\.widgetFamily) private var family
    let route: WidgetRoute
    private let silver = Color(red: 0.93, green: 0.94, blue: 0.97)
    var body: some View {
        switch family {
        case .systemMedium:
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
                ForEach(WidgetRoute.shortcuts, id: \.self) { item in
                    Link(destination: item.url) {
                        VStack(spacing: 4) {
                            Image(systemName: item.symbol).font(.title3).foregroundStyle(silver).widgetAccentable()
                            Text(item.label).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.72)
                        }.frame(maxWidth: .infinity, minHeight: 52)
                            .background(.white.opacity(0.072), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.13), lineWidth: 0.7) }
                    }.accessibilityLabel(item.label)
                }
            }.foregroundStyle(.white)
        case .accessoryCircular:
            ZStack { AccessoryWidgetBackground(); Image(systemName: route.symbol).font(.title3) }
                .accessibilityLabel(route.label).widgetURL(route.url)
        case .accessoryInline:
            Label(route.label, systemImage: route.symbol).widgetURL(route.url)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 3) {
                Text("Permuse").font(.caption).widgetAccentable()
                Label(route.label, systemImage: route.symbol).font(.headline).minimumScaleFactor(0.75)
            }.widgetURL(route.url)
        default:
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: route.symbol).font(.title).foregroundStyle(silver).widgetAccentable()
                Spacer()
                Text("Permuse").font(.caption).foregroundStyle(silver)
                Text(route.label).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
            }.frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white).widgetURL(route.url)
        }
    }
}

private struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PermuseActivity.self) { context in
            HStack(spacing: 14) {
                Image(systemName: context.state.kind.route.symbol).font(.title2)
                VStack(alignment: .leading) {
                    Text("Permuse").font(.caption).foregroundStyle(.secondary)
                    Text(context.isStale ? "Open to check status" : context.state.kind.title).font(.headline)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.padding().widgetURL(context.state.kind.route.url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: context.state.kind.route.symbol) }
                DynamicIslandExpandedRegion(.center) { Text("Permuse").font(.headline) }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.isStale ? "Open to check status" : context.state.kind.title).font(.subheadline)
                }
            } compactLeading: {
                Image(systemName: context.state.kind.route.symbol)
            } compactTrailing: {
                Image(systemName: context.isStale ? "clock" : "ellipsis")
            } minimal: {
                Image(systemName: context.state.kind.route.symbol)
            }.widgetURL(context.state.kind.route.url)
        }
    }
}
