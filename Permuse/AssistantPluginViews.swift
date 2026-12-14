import SwiftUI

struct PluginsView: View {
    @EnvironmentObject private var studio: Studio

    var body: some View { AssistantPluginHome(origin: AssistantPluginDraftOrigin(studio)) }
}

/// Capture before running any tool. Checking and appending are one synchronous main-actor operation.
@MainActor struct AssistantPluginDraftOrigin {
    private let owner: ObjectIdentifier
    private let thread: UUID?
    private let epoch: Int
    private let accessible: Bool

    init(_ studio: Studio) {
        owner = ObjectIdentifier(studio)
        thread = studio.library.lastThread
        epoch = studio.privacyEpoch
        accessible = !studio.locked && studio.library.lastThread == studio.thread?.id
    }

    func matches(_ studio: Studio) -> Bool {
        accessible && !studio.locked && owner == ObjectIdentifier(studio) && epoch == studio.privacyEpoch &&
            thread == studio.library.lastThread && thread == studio.thread?.id
    }

    func append(_ text: String, to studio: Studio) throws {
        guard matches(studio) else { throw AssistantPluginError("The conversation or lock status changed. Reopen Plugins from the intended chat and run the tool again.") }
        try studio.appendDeviceText(text)
    }
}

private struct AssistantPluginHome: View {
    @EnvironmentObject private var studio: Studio
    @State private var origin: AssistantPluginDraftOrigin
    init(origin: AssistantPluginDraftOrigin) { _origin = State(initialValue: origin) }

    var body: some View {
        if !origin.matches(studio) {
            ContentUnavailableView("Conversation changed", systemImage: "lock", description: Text("Reopen Plugins from the unlocked conversation you want to use."))
        } else { tools }
    }

    private var tools: some View {
        List {
            Section {
                ForEach(AssistantPluginLocalKind.allCases, id: \.self) { kind in
                    NavigationLink { AssistantPluginLocalView(kind: kind, append: append) } label: {
                        AssistantToolEntry(title: kind.rawValue, detail: kind.detail, icon: kind.icon)
                    }.accessibilityLabel(Text(verbatim: kind.rawValue))
                        .accessibilityHint(Text(verbatim: kind.detail))
                }
            } header: { Text("On this iPhone") } footer: { Text("These tools work offline. You decide which results to add to your draft.") }
            Section {
                NavigationLink { AssistantPluginRemoteView(append: append) } label: {
                    AssistantToolEntry(title: "Connect to an MCP server", detail: "Inspect a server’s tools before running a call.", icon: "network")
                }.accessibilityLabel("Connect to an MCP server")
                    .accessibilityHint("Inspect a server’s tools before running a call.")
            } header: { Text("Remote tools") } footer: {
                Text("Connect to see a server’s tools. You review the destination and arguments each time you run one.")
            }
        }
        .folioForm().navigationTitle("Plugins")
    }

    private func append(_ text: String) throws { try origin.append(text, to: studio) }
}

private enum AssistantPluginLocalKind: String, CaseIterable {
    case calculator = "Calculator", units = "Convert units", date = "Date offset"
    var icon: String {
        switch self { case .calculator: return "plus.forwardslash.minus"; case .units: return "ruler"; case .date: return "calendar" }
    }
    var detail: String {
        switch self {
        case .calculator: return "Calculate with two numbers."
        case .units: return "Convert a quantity between compatible units."
        case .date: return "Count forward or back from a date."
        }
    }
}

private struct AssistantPluginLocalView: View {
    let kind: AssistantPluginLocalKind
    let append: (String) throws -> Void
    @Environment(\.dynamicTypeSize) private var type
    @AppMotion private var motion
    @State private var lhs = "12"
    @State private var rhs = "4"
    @State private var quantity = "1"
    @State private var days = "7"
    @State private var operation = AssistantPluginMath.add
    @State private var from = AssistantPluginUnit.miles
    @State private var to = AssistantPluginUnit.km
    @State private var day = Date()
    @State private var result: AssistantPluginOutput?
    @State private var failure: String?

    var body: some View {
        Form {
            Section("Inputs") {
                switch kind {
                case .calculator:
                    numberField("First number", $lhs)
                    if type.isAccessibilitySize { operationPicker.pickerStyle(.menu) }
                    else { operationPicker.pickerStyle(.segmented) }
                    numberField("Second number", $rhs)
                case .units:
                    numberField("Quantity", $quantity)
                    Picker("From", selection: Binding(get: { from }, set: { unit in
                        from = unit
                        if unit.family != to.family { to = AssistantPluginUnit.allCases.first { $0.family == unit.family && $0 != unit } ?? unit }
                    })) {
                        ForEach(AssistantPluginUnit.allCases, id: \.self) { Text($0.family + " · " + $0.rawValue).tag($0) }
                    }
                    Picker("To", selection: $to) {
                        ForEach(AssistantPluginUnit.allCases.filter { $0.family == from.family }, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                case .date:
                    DatePicker("Starting date", selection: $day, displayedComponents: .date)
                    numberField("Days to add", $days)
                    Text("Use a negative number to count backwards.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                Button("Run on this iPhone", systemImage: "equal.circle", action: run)
                if let failure { AssistantToolNote(failure, icon: "exclamationmark.triangle").transition(motion.appear) }
            }
        }
        .folioForm().navigationTitle(kind.rawValue)
        .sheet(item: $result) { result in
            NavigationStack { AssistantPluginResultEditor(result: result, append: append) }
        }
    }

    private var operationPicker: some View {
        Picker("Operation", selection: $operation) {
            ForEach(AssistantPluginMath.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    @ViewBuilder private func numberField(_ label: String, _ text: Binding<String>) -> some View {
        if type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.subheadline).foregroundStyle(Ink.muted).accessibilityHidden(true)
                TextField(label, text: text).keyboardType(.numbersAndPunctuation).accessibilityLabel(label)
            }
        } else {
            LabeledContent(label) { TextField(label, text: text).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing) }
        }
    }

    private func format(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(1...12))) }

    private func run() {
        failure = nil
        do {
            let text: String
            switch kind {
            case .calculator:
                let a = try AssistantPluginLocal.number(lhs), b = try AssistantPluginLocal.number(rhs)
                text = "\(format(a)) \(operation.rawValue) \(format(b)) = \(format(try operation.apply(a, b)))"
            case .units:
                let value = try AssistantPluginLocal.number(quantity)
                text = "\(format(value)) \(from.rawValue) = \(format(try from.convert(value, to: to))) \(to.rawValue)"
            case .date:
                let date = try AssistantPluginLocal.offset(day, days: days)
                text = "\(day.formatted(date: .abbreviated, time: .omitted)) offset by \(days) days: \(date.formatted(date: .abbreviated, time: .omitted))"
            }
            result = .init(text: text)
        } catch { withAnimation(motion.feedback) { failure = error.localizedDescription } }
    }
}

struct AssistantPluginDraftReview {
    var text: String
    private(set) var added = false
    var canAdd: Bool { !added && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    init(text: String) { self.text = text }

    mutating func add(using append: (String) throws -> Void) throws {
        guard canAdd else { return }
        try append(text)
        added = true
    }
}

struct AssistantPluginResultEditor: View {
    @Environment(\.dismiss) private var dismiss
    @AppMotion private var motion
    @ScaledMetric(relativeTo: .body) private var editorHeight: CGFloat = 150
    let result: AssistantPluginOutput
    let append: (String) throws -> Void
    @State private var review: AssistantPluginDraftReview
    @State private var failure: String?

    init(result: AssistantPluginOutput, append: @escaping (String) throws -> Void) {
        self.result = result
        self.append = append
        _review = State(initialValue: AssistantPluginDraftReview(text: result.text))
    }

    var body: some View {
        Form {
            if result.isError { AssistantToolNote("The tool reported an error.", icon: "exclamationmark.triangle") }
            if let note = result.note { Text(note).font(.footnote).foregroundStyle(Ink.muted) }
            if !result.text.isEmpty {
                Section {
                    TextEditor(text: $review.text).font(.body).scrollContentBackground(.hidden)
                        .frame(minHeight: editorHeight).accessibilityLabel("Result to add")
                        .privacySensitive().disabled(review.added)
                } header: { Text("Edit result") } footer: { Text("Only this text will be added to the composer. You can edit it again before sending.") }
                Button {
                    do { try review.add(using: append); failure = nil }
                    catch { withAnimation(motion.feedback) { failure = error.localizedDescription } }
                } label: {
                    Label(review.added ? "Added to draft" : "Add to draft", systemImage: review.added ? "checkmark.circle.fill" : "text.badge.plus")
                        .contentTransition(motion.glyph).animation(motion.feedback, value: review.added)
                }
                .disabled(!review.canAdd)
            } else {
                AssistantToolNote("The tool returned no text to add to the draft. Choose Done to go back.", icon: "text.alignleft")
            }
            if let failure { AssistantToolNote(failure, icon: "exclamationmark.triangle").transition(motion.appear) }
        }
        .folioForm().navigationTitle("Tool result").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}
