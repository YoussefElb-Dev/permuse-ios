import SwiftUI

private extension PhotoMarkupEdit.Tool {
    var symbol: String {
        switch self {
        case .crop: return "crop"
        case .draw: return "pencil.tip"
        case .arrow: return "arrow.up.right"
        case .blur: return "drop.halffull"
        case .cover: return "rectangle.fill"
        case .text: return "textformat"
        }
    }

    var hint: String {
        switch self {
        case .crop: return "Drag a rectangle around the part to keep."
        case .draw: return "Draw on the photo with your finger."
        case .arrow: return "Drag toward the detail you want to point out."
        case .blur: return "Drag to blur. Use Cover to hide private details."
        case .cover: return "Drag a black rectangle over private details."
        case .text: return "Tap the photo where you want to add text."
        }
    }
}

@MainActor struct PhotoMarkupEditor: View {
    let target: PhotoMarkupTarget
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var vertical
    @State private var source: CGImage?
    @State private var preview: CGImage?
    @State private var edits = [PhotoMarkupEdit]()
    @State private var tool = PhotoMarkupEdit.Tool.crop
    @State private var ink = PhotoMarkupEdit.InkColor.red
    @State private var points = [CGPoint]()
    @State private var textLocation = CGPoint.zero
    @State private var typing = false
    @State private var text = ""
    @State private var job: Task<Void, Never>?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                if vertical == .compact {
                    HStack(spacing: 12) {
                        picture
                        ScrollView { controls }.scrollBounceBehavior(.basedOnSize)
                            .frame(width: 250)
                    }
                } else {
                    picture
                    controls
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 8).canvas()
            .navigationTitle("Mark up photo").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(edits.isEmpty || job != nil || !points.isEmpty)
                        .accessibilityHint("Replaces this draft attachment. The original stays unchanged.")
                        .accessibilityIdentifier("markup-save")
                }
            }
            .alert("Add text", isPresented: $typing) {
                TextField("Label", text: $text)
                Button("Add") {
                    apply(PhotoMarkupEdit(tool: .text, points: [textLocation], ink: ink,
                                          text: text.trimmingCharacters(in: .whitespacesAndNewlines)))
                }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", role: .cancel) {}
            }
            .alert("Photo changes", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK") { failure = nil }
            } message: { Text(failure ?? "") }
        }
        .privacySensitive().accessibilityHidden(phase != .active).allowsHitTesting(phase == .active)
        .overlay { if phase != .active { Color.black.ignoresSafeArea() } }
        .onAppear {
            studio.pendingPhotoImports.insert(target.id)
            if source == nil {
                perform {
                    let photo = try await PhotoMarkupEdit.load(target.source)
                    try Task.checkCancellation()
                    source = photo
                    preview = photo
                }
            }
        }
        .onDisappear {
            job?.cancel()
            studio.pendingPhotoImports.remove(target.id)
        }
        .onChange(of: phase) { _, state in
            if state != .active { points.removeAll() }
            if state == .background { job?.cancel(); dismiss() }
        }
        .onChange(of: vertical) { _, _ in points.removeAll() }
        .onChange(of: studio.privacyEpoch) { _, _ in dismiss() }
        .onChange(of: studio.draftSession) { _, _ in dismiss() }
    }

    private var picture: some View {
        ZStack {
            Color.black
            if let preview {
                Image(decorative: preview, scale: 1)
                    .resizable().scaledToFit()
                    .overlay {
                        GeometryReader { frame in
                            ZStack {
                                Color.clear
                                if !points.isEmpty { overlay(size: frame.size) }
                            }
                            .contentShape(Rectangle())
                            .gesture(gesture(in: frame.size))
                            .onChange(of: frame.size) { _, _ in points.removeAll() }
                        }
                    }
                    .clipped()
            } else if job == nil {
                ContentUnavailableView("Photo unavailable", systemImage: "photo")
            }
            if job != nil { ProgressView().tint(.white).padding().background(.black.opacity(0.75), in: Circle()) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .allowsHitTesting(job == nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Photo to edit").accessibilityHint(tool.hint)
        .accessibilityIdentifier("markup-canvas")
    }

    @ViewBuilder private func overlay(size: CGSize) -> some View {
        let edit = PhotoMarkupEdit(tool: tool, points: points, ink: ink)
        let box = edit.region(in: size)
        if tool == .draw || tool == .arrow {
            Path(edit.line(in: size))
                .stroke(Color(uiColor: ink.color), style: StrokeStyle(lineWidth: edit.lineWidth(in: size), lineCap: .round, lineJoin: .round))
        } else if tool != .text {
            if tool == .crop {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: size))
                    path.addRect(box)
                }.fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
            } else {
                Path(box).fill(.black.opacity(tool == .cover ? 1 : 0.45))
            }
            Path(box).stroke(.white, style: StrokeStyle(lineWidth: 1.5, dash: [6, 3]))
        }
    }

    private func gesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard job == nil else { return }
                let point = PhotoMarkupEdit.normalize(value.location, in: size)
                if tool == .draw { points.append(point) }
                else { points = [PhotoMarkupEdit.normalize(value.startLocation, in: size), point] }
            }
            .onEnded { value in
                defer { points.removeAll() }
                guard !points.isEmpty, job == nil else { return }
                let point = PhotoMarkupEdit.normalize(value.location, in: size)
                if tool == .text {
                    textLocation = point
                    text = ""
                    typing = true
                    return
                }
                let path = tool == .draw ? points + [point] : [points[0], point]
                let edit = PhotoMarkupEdit(tool: tool, points: path, ink: ink)
                let region = edit.region(in: size)
                if !tool.usesInk && min(region.width, region.height) < 5 { return }
                if tool == .arrow && max(region.width, region.height) < 5 { return }
                apply(edit)
            }
    }

    private var controls: some View {
        VStack(spacing: 6) {
            Text(tool.hint).font(.footnote).foregroundStyle(Ink.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(PhotoMarkupEdit.Tool.allCases, id: \.self) { item in
                        Button { tool = item } label: {
                            VStack(spacing: 5) {
                                Image(systemName: item.symbol).font(.body)
                                Text(item.rawValue).font(.caption.weight(.medium))
                            }
                            .frame(minWidth: 50, minHeight: 54)
                            .background(tool == item ? Ink.raised : .clear, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .accessibilityAddTraits(tool == item ? .isSelected : [])
                        .accessibilityIdentifier("markup-" + item.rawValue)
                    }
                }
            }.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            HStack(spacing: 0) {
                Button(action: undo) {
                    Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Undo").disabled(edits.isEmpty).accessibilityIdentifier("markup-undo")
                Spacer(minLength: 2)
                if tool.usesInk {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 0) {
                            ForEach(PhotoMarkupEdit.InkColor.allCases, id: \.self) { color in
                                Button { ink = color } label: {
                                    Circle().fill(Color(uiColor: color.color)).frame(width: 22, height: 22)
                                        .padding(4)
                                        .overlay(Circle().strokeBorder(ink == color ? Ink.paper : Ink.line, lineWidth: 2))
                                        .frame(width: 44, height: 44).contentShape(Rectangle())
                                }
                                .accessibilityLabel(color.rawValue)
                                .accessibilityAddTraits(ink == color ? .isSelected : [])
                            }
                        }
                        Picker("Ink", selection: $ink) {
                            ForEach(PhotoMarkupEdit.InkColor.allCases, id: \.self) { color in
                                Text(color.rawValue).tag(color)
                            }
                        }.pickerStyle(.menu)
                    }
                }
                Spacer(minLength: 2)
                Button {
                    preview = source
                    edits.removeAll()
                } label: {
                    Text("Reset").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.disabled(edits.isEmpty)
            }
        }
        .foregroundStyle(Ink.paper)
        .disabled(job != nil || preview == nil || !points.isEmpty)
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard job == nil else { return }
        job = Task {
            defer { job = nil }
            do { try await action() }
            catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }

    private func apply(_ edit: PhotoMarkupEdit) {
        guard let preview else { return }
        perform {
            let result = try await PhotoMarkupEdit.render([edit], on: preview)
            try Task.checkCancellation()
            self.preview = result
            edits.append(edit)
        }
    }

    private func undo() {
        guard let source, !edits.isEmpty else { return }
        perform {
            let result = try await PhotoMarkupEdit.render(Array(edits.dropLast()), on: source)
            try Task.checkCancellation()
            preview = result
            edits.removeLast()
        }
    }

    private func save() {
        guard let preview, !edits.isEmpty else { return }
        perform {
            let jpeg = try await PhotoMarkupEdit.encode(preview)
            guard phase == .active else { return }
            try target.apply(jpeg, to: studio)
            dismiss()
        }
    }
}
