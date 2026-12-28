import SwiftUI

@MainActor struct ImageModelPicker: View {
    @ObservedObject var studio: Studio
    let providerID: UUID
    let editing: Bool
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var manual = ""

    var body: some View {
        NavigationStack {
            if let provider = studio.provider(providerID) {
                let choices = ImageModelChoices(provider: provider, editing: editing)
                List {
                    Section {
                        if let automatic = choices.automatic {
                            modelRow("", title: "Auto", detail: automatic)
                        } else if !studio.scanning.contains(providerID) {
                            Text("No automatic match. Choose a model below or refresh the list.")
                                .font(.subheadline).foregroundStyle(Ink.muted)
                        }
                        if studio.scanning.contains(providerID) {
                            HStack { ProgressView(); Text("Checking available models…") }
                        } else {
                            Button("Refresh models", systemImage: "arrow.clockwise") { studio.refresh(providerID) }
                                .disabled(RequestPolicy.localOnly)
                        }
                        if let note = studio.discoveryNotes[providerID] {
                            Text(verbatim: note).font(.footnote).foregroundStyle(Ink.muted)
                        }
                    } header: { Text(verbatim: provider.name) }

                    modelSection("Suggested", choices.suggested)
                    modelSection("Common IDs · availability unknown", choices.presets)
                    Section {
                        DisclosureGroup("Enter a custom ID") {
                            TextField("Exact image model ID", text: $manual)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .accessibilityIdentifier("image-model-manual")
                            let id = manual.trimmingCharacters(in: .whitespacesAndNewlines)
                            Button("Use this ID") { choose(id) }.disabled(!ImageStudioRecipe.validModel(id))
                        }
                    } footer: {
                        Text(editing ? "Your provider must support image edits with this model." :
                             "Your provider must support image generation with this model.")
                    }
                    modelSection("Other models · image output unknown", choices.unconfirmed)
                }
                .folioForm()
                .searchable(text: $search, prompt: "Search models")
                .navigationTitle("Image model")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
                .onAppear { manual = selection }
            }
        }
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private func modelSection(_ title: String, _ ids: [String]) -> some View {
        let matches = ids.filter { ModelName.matches($0, query: search) }
        if !matches.isEmpty {
            Section {
                ForEach(matches, id: \.self) { id in
                    modelRow(id, title: ModelName.display(id), detail: id)
                }
            } header: { Text(title) }
        }
    }

    private func modelRow(_ id: String, title: String, detail: String) -> some View {
        Button { choose(id) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).foregroundStyle(Ink.paper)
                    Text(verbatim: detail).font(.footnote.monospaced()).foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 4)
                if selection == id { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityAddTraits(selection == id ? .isSelected : [])
        .accessibilityIdentifier(id.isEmpty ? "image-auto" : "image-choice-" + id)
    }

    private func choose(_ id: String) {
        selection = id
        dismiss()
    }
}
