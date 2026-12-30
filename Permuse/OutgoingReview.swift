import SwiftUI
import Vision
import Network

/// Only the frozen, validated payload drives the confirmation count. A photo
/// attached as an original file is still one image and must never count twice.
extension Studio.ReviewedSend {
    var reviewAction: String {
        let photos = turns.reduce(0) { $0 + $1.imageCount }
        let files = turns.filter { $0.file != nil && $0.imageUpload == nil }.count
        let attachments = photos + files
        if photos > 0 && files == 0 { return photos == 1 ? "Send 1 photo" : "Send \(photos) photos" }
        if files > 0 && photos == 0 { return files == 1 ? "Send 1 file" : "Send \(files) files" }
        return attachments == 0 ? "Send message" : "Send \(attachments) attachments"
    }

    func reviewTitle(at index: Int) -> String {
        if index == turns.count - 1 { return "Your message" }
        switch turns[index].role {
        case .system: return "Instructions"
        case .user: return "Earlier message from you"
        case .assistant: return "Earlier reply"
        }
    }
}

struct ReviewedDestination: View {
    let request: Studio.ReviewedSend
    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Space.sm) {
                Text(verbatim: "\(request.reviewAction) to \(request.provider.name)?")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Text(verbatim: request.provider.host).font(.subheadline.monospaced()).textSelection(.enabled)
                Text(verbatim: request.model).font(.subheadline).textSelection(.enabled).foregroundStyle(Ink.muted)
                if request.historyPhotos > 0 {
                    Text(request.historyPhotos == 1 ? "Includes 1 photo from earlier messages."
                         : "Includes \(request.historyPhotos) photos from earlier messages.")
                        .font(.footnote.weight(.medium)).foregroundStyle(Ink.warning)
                }
            }.fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("Request details") {
                Text(verbatim: request.provider.base).font(.footnote.monospaced()).textSelection(.enabled)
                if request.imageBytes > 0 { LabeledContent("Photo API", value: request.provider.photoAPI) }
                ForEach(request.turns.indices, id: \.self) { i in
                    let turn = request.turns[i]
                    ForEach(turn.images.indices, id: \.self) { n in
                        LabeledContent("Turn \(i + 1) · Photo \(n + 1)", value: turn.images[n].count.formatted() + " bytes")
                    }
                    if let file = turn.file {
                        LabeledContent(file.name, value: file.data.count.formatted() + " bytes")
                    }
                }
            }.font(.subheadline)
        }
    }
}

@MainActor final class ConnectionState: ObservableObject {
    static let shared = ConnectionState()
    private let monitor = NWPathMonitor()
    @Published private(set) var offline = false
    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let offline = path.status != .satisfied
            Task { @MainActor in self?.offline = offline }
        }
        monitor.start(queue: DispatchQueue(label: "app.permuse.network"))
    }
}

struct OutboxObserver: ViewModifier {
    @EnvironmentObject var studio: Studio
    @Environment(\.scenePhase) var phase
    @ObservedObject private var link = ConnectionState.shared
    @State private var show = false
    func body(content: Content) -> some View {
        content.onChange(of: link.offline) { _, offline in
            if !offline && !RequestPolicy.localOnly && !studio.outbox.isEmpty && phase == .active { show = true }
        }.alert("Back online", isPresented: $show) {
            Button("Review outbox") { studio.tab = .chat; presented = true }
            Button("Later", role: .cancel) {}
        } message: { Text("Your queued drafts are ready. Nothing was sent.") }
        .sheet(isPresented: $presented) { NavigationStack { OutboxView(close: { presented = false }, standalone: true) } }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                studio.runConversationExpiry()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }
    @State private var presented = false
}

struct OutboxView: View {
    @EnvironmentObject var studio: Studio
    @ObservedObject private var link = ConnectionState.shared
    let close: () -> Void
    var standalone = false
    var body: some View {
        List {
            Text(link.offline ? "Offline. Nothing will send automatically." : "Open a draft to review and send. Only one editable draft is kept per conversation.")
            Button("Keep current draft in Outbox") { _ = studio.queueForReview() }.disabled(!studio.canSend)
            ForEach(studio.outbox) { thread in
                Section(thread.title) {
                    Text(thread.route.providerName + " · " + thread.route.model)
                    Button("Open draft") {
                        if standalone { close(); studio.requestOpen(thread.id) }
                        else { studio.deferUntilSheetDismiss { studio.requestOpen(thread.id) }; close() }
                    }
                    Button("Unqueue and keep draft") { studio.queuedChats.remove(thread.id) }
                }
            }
        }.folioForm().navigationTitle("Outbox")
    }
}

@MainActor extension Studio {
    var outbox: [ChatThread] { visibleThreads.filter { queuedChats.contains($0.id) && hasUnsentDraft(in: $0.id) } }
    func checkChatLimit(_ p: Provider, model: String, turns: [Turn]) throws {
        let limit = UserDefaults.standard.double(forKey: RequestPolicy.limitKey(p.id))
        guard limit > 0 else { return }
        let book = bench
        let route = ChatRoute(providerID: p.id, providerName: p.name, model: model)
        let events = book.month.filter { $0.route.providerID == p.id }
        let prices = events.compactMap(book.estimate)
        guard !ephemeral, p.requestUsage == true, prices.count == events.count,
              let rate = book.rates[Workbench.key(route)], rate.input >= 0, rate.output >= 0,
              turns.allSatisfy({ $0.images.isEmpty && $0.file == nil }) else {
            throw LocalFailure("Chat spending limit: missing usage, prices, or unmetered content. Check Usage and spending or change your provider limit.")
        }
        let reserve = max(256, UserDefaults.standard.object(forKey: "chat.replyReserve") as? Int ?? 1024)
        let estimate = turns.reduce(0) { $0 + 4 + ($1.content.utf8.count + 3) / 4 }
        let projected = (rate.input * Double(estimate) + rate.output * Double(reserve)) / 1_000_000
        let spent = prices.reduce(0, +)
        guard spent < limit, spent + projected <= limit else { throw LocalFailure("Estimated monthly chat limit reached for this provider.") }
    }
    func validateShield(_ turns: [Turn], provider: Provider, model: String) throws {
        guard UserDefaults.standard.bool(forKey: "privacy.shield") else { return }
        if let approval = shieldApproval, approval.provider == provider, approval.model == model,
           approval.epoch == privacyEpoch, approval.threadID == thread?.id, approval.turns == turns { return }
        if turns.contains(where: { !$0.images.isEmpty || $0.file != nil || Shield.contains($0.content) }) {
            throw LocalFailure("Possible sensitive text or attachments. Open Privacy Shield to scan, redact or approve before sending.")
        }
    }
}

private enum ScreenReview {
    static func scan(_ originals: [Data]) async throws -> ([Data], Int) {
        var copies = [Data](), count = 0
        for data in originals {
            try Task.checkCancellation()
            guard let image = UIImage(data: data), let cg = image.cgImage else { throw LocalFailure("Unreadable photo") }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
            let regions = (request.results ?? []).filter { Shield.contains($0.topCandidates(1).first?.string ?? "") }
            guard !regions.isEmpty else { copies.append(data); continue }
            count += regions.count
            let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
            let size = image.size
            let masked = UIGraphicsImageRenderer(size: size, format: format).image { context in
                image.draw(at: .zero)
                context.cgContext.setFillColor(UIColor.black.cgColor)
                for hit in regions {
                    let r = hit.boundingBox
                    context.cgContext.fill(CGRect(x: r.minX * size.width, y: (1 - r.maxY) * size.height,
                        width: r.width * size.width, height: r.height * size.height).insetBy(dx: -6, dy: -6))
                }
            }
            guard let png = masked.pngData() else { throw LocalFailure("Could not mask this photo.") }
            copies.append(try ImagePrompt.prepare(png))
        }
        return (copies, count)
    }
}

struct OutgoingReview: View {
    @EnvironmentObject var studio: Studio
    @AppStorage(RequestPolicy.localKey) private var local = false
    @AppStorage("privacy.shield") private var enabled = false
    @State private var request: Studio.ReviewedSend?
    @State private var masked = [Data]()
    @State private var status = ""
    @State private var busy = false
    @State private var task: Task<Void, Never>?
    var body: some View {
        Form {
            Section {
                Toggle("Local-only mode", isOn: $local).onChange(of: local) { _, on in
                    if on { studio.stop(); BackupAutomation.shared.suspend() }
                }
                Toggle("Privacy Shield", isOn: $enabled)
            } footer: { Text("Local-only blocks new app network requests and pauses automatic backups. It cannot recall earlier requests or control iOS Files providers. Shield reviews chat sends, not other tools.") }
            Section("Before sending") {
                Button("Scan text and screenshots on device") { scan() }.disabled(!studio.canSend || busy)
                if busy { ProgressView() }
                Text(status).font(.footnote)
                if let request {
                    Text(request.provider.host + " · " + request.model)
                    if request.historyPhotos > 0 {
                        Text("Includes \(request.historyPhotos) photo\(request.historyPhotos == 1 ? "" : "s") from earlier turns, \(Self.size(request.imageBytes)) of images in total. Exclude those messages in Send preview to leave them out.")
                            .font(.footnote).foregroundStyle(Ink.muted)
                    }
                    Text("Review earlier turns in Send preview. OCR scans new photos only. Original files are not scanned. Detection can miss private data.").font(.footnote)
                    ForEach(masked.indices, id: \.self) { i in
                        if let image = UIImage(data: masked[i]) { Image(uiImage: image).resizable().scaledToFit() }
                    }
                    Button("Replace draft with redacted copies") { apply(request, redact: true) }
                    Button("Approve original request once, without sending") { apply(request, redact: false) }
                }
            }
            if !studio.ephemeral {
                Section("Monthly chat limits") {
                    ForEach(studio.library.providers) { provider in LimitRow(provider: provider) }
                    Text("USD • 0 disables. Uses local token prices and reply reserve. Missing usage, temporary chats or media block capped chats. Other tools are not metered. This is an estimate, not a billing guarantee.").font(.caption)
                }
                NavigationLink("Privacy dashboard") { DisclosureList() }
            }
        }.folioForm().navigationTitle("Privacy Shield")
        .onDisappear { task?.cancel() }.onChange(of: studio.privacyEpoch) { _, _ in task?.cancel(); request = nil; masked = []; status = "" }
    }
    private func scan() {
        request = nil; masked = []; busy = true; status = ""
        task = Task { @MainActor in
            defer { busy = false }
            do {
                let snapshot = try studio.prepareReviewedSend()
                let result = try await ScreenReview.scan(snapshot.turns.last?.images ?? [])
                try Task.checkCancellation()
                guard snapshot.epoch == studio.privacyEpoch else { return }
                let count = snapshot.turns.filter { Shield.contains($0.content) }.count
                status = "Potential matches: \(count) text turns, \(result.1) photo lines. Preview shows proposed masks."
                masked = result.0; request = snapshot
            } catch { if !Task.isCancelled { status = error.localizedDescription } }
        }
    }
    private func apply(_ snapshot: Studio.ReviewedSend, redact: Bool) {
        guard let now = try? studio.prepareReviewedSend(), now.turns == snapshot.turns, now.provider == snapshot.provider,
              now.model == snapshot.model, now.threadID == snapshot.threadID, now.epoch == snapshot.epoch else {
            status = "Draft or destination changed. Scan again."; request = nil; return
        }
        if redact {
            studio.draft = Shield.redact(studio.draft); studio.draftPhotos = masked
            studio.shieldApproval = nil; status = "New draft redacted. Review earlier context and scan again to approve photos."
        } else { studio.shieldApproval = snapshot; status = "Approved for one unchanged send. Return to chat to send." }
        request = nil; masked = []
    }
    private static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

private struct LimitRow: View {
    let provider: Provider
    @AppStorage private var amount: Double
    init(provider: Provider) {
        self.provider = provider
        _amount = AppStorage(wrappedValue: 0.0, RequestPolicy.limitKey(provider.id))
    }
    var body: some View {
        LabeledContent(provider.name) { TextField("USD", value: $amount, format: .number).multilineTextAlignment(.trailing).keyboardType(.decimalPad) }
    }
}

private struct DisclosureList: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        let ids = Set(studio.visibleThreads.flatMap { thread in
            thread.messages.flatMap { entry -> [UUID] in
                guard let versions = entry.versions else { return [entry.id] }
                return [entry.id, versions.requestID] + versions.others.map(\.requestID)
            }
        })
        List {
            Text("Confirmed chat replies only. No message text or filenames are stored in this report. Failed requests can still have reached the provider.").font(.caption)
            ForEach(studio.bench.events.reversed().filter { ids.contains($0.id) && $0.disclosure != nil }) { event in
                if let record = event.disclosure {
                    VStack(alignment: .leading) {
                        Text(record.host + " · " + event.route.model).bold()
                        Text(event.date.formatted()).font(.caption)
                        Text("\(record.messages) turns · \(record.photos) photos · \(record.files) files")
                        if record.instructions { Text("Includes instructions") }
                        if record.location { Text("Includes live location") }
                    }
                }
            }
        }.folioForm().navigationTitle("Privacy dashboard")
    }
}
