import SwiftUI

struct ImageStudioFilter {
    var query = ""
    var day: Date?

    func matches(in items: [ImageStudioItem], calendar: Calendar = .current) -> [ImageStudioItem] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || day != nil else { return items }
        return items.filter { item in
            if let day, !calendar.isDate(item.date, inSameDayAs: day) { return false }
            return text.isEmpty || item.recipe.prompt.localizedCaseInsensitiveContains(text)
                || ModelName.matches(item.recipe.model, query: text)
                || item.recipe.style?.rawValue.localizedCaseInsensitiveContains(text) == true
                || item.providerName.localizedCaseInsensitiveContains(text)
        }
    }
}

struct ImageStudioSearch: View {
    @Binding var filter: ImageStudioFilter
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted).accessibilityHidden(true)
                TextField("Prompt or model", text: $filter.query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                    .accessibilityLabel("Search saved images").accessibilityIdentifier("image-search")
                if !filter.query.isEmpty {
                    Button { filter.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel("Clear search")
                }
                Button { filter.day = filter.day == nil ? Date() : nil } label: {
                    Image(systemName: filter.day == nil ? "calendar" : "calendar.badge.checkmark")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(filter.day == nil ? "Filter by date" : "Clear date filter")
                .accessibilityIdentifier("image-search-date")
            }
            .padding(.leading, 12).padding(.trailing, 4)
            .panel(Ink.surface, radius: 14)
            if let day = filter.day {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    DatePicker("Saved on", selection: Binding(get: { filter.day ?? day }, set: { filter.day = $0 }),
                               displayedComponents: .date)
                    Button("All dates") { filter.day = nil }.frame(minHeight: 44)
                }.font(.subheadline)
            }
        }
    }
}

struct ImageStudioPair: Identifiable {
    let first: ImageStudioItem
    let second: ImageStudioItem
    var id: UUID { first.id }

    init?(_ first: ImageStudioItem, _ second: ImageStudioItem) {
        guard first.id != second.id else { return nil }
        self.first = first
        self.second = second
    }
}

struct ImageStudioComparison: View {
    let pair: ImageStudioPair
    let gallery: ImageStudioGallery
    @State private var swapped = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let left = swapped ? pair.second : pair.first
        let right = swapped ? pair.first : pair.second
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        picture(left, label: "A")
                        picture(right, label: "B")
                    }
                    let layout = type.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
                        : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                    layout {
                        details(left, label: "A")
                        details(right, label: "B")
                    }
                }
                .padding(14).frame(maxWidth: 720).frame(maxWidth: .infinity)
            }
            .background(Ink.canvas)
            .navigationTitle("Compare images")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { swapped.toggle() } label: {
                        Image(systemName: "arrow.left.arrow.right")
                    }.accessibilityLabel("Swap sides")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .privacySensitive()
    }

    private func picture(_ item: ImageStudioItem, label: String) -> some View {
        Rectangle().fill(Ink.surface).aspectRatio(0.8, contentMode: .fit)
            .overlay {
                ImageStudioPicture(item: item, gallery: gallery, thumbnail: false)
                    .id(item.id)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Image \(label)")
    }

    private func details(_ item: ImageStudioItem, label: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(label) · \(item.recipe.model)").font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(item.date, format: .dateTime.month(.abbreviated).day().hour().minute()).font(.caption).foregroundStyle(Ink.muted)
            if let style = item.recipe.style { Text(style.rawValue).font(.caption.weight(.medium)).foregroundStyle(Ink.accent) }
            Text(verbatim: item.recipe.prompt).font(.subheadline).textSelection(.enabled)
        }
        .foregroundStyle(Ink.paper).frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
