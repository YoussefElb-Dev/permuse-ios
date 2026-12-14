import SwiftUI

private struct ToolRoute: Equatable {
    let provider:UUID; let model:String; let thread:UUID?; let epoch:Int
    @MainActor init?(_ studio:Studio) {
        guard !studio.locked,studio.library.lastThread==studio.thread?.id,let p=studio.routeProvider,let m=studio.routeModel else {return nil}
        provider=p.id;model=m;thread=studio.thread?.id;epoch=studio.privacyEpoch
    }
}

struct AssistantWebView:View {
    @EnvironmentObject private var studio:Studio
    @AppMotion private var motion
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var question=""
    @State private var note=""
    @State private var answer:ResearchAnswer?
    @State private var origin:ToolRoute?
    @State private var ticket: UUID?
    @State private var seeded=false
    var body:some View {
        List {
            Section {
                TextField("What do you want to look up?",text:$question,axis:.vertical).lineLimit(2...8).disabled(ticket != nil)
                if ticket != nil { Button("Cancel search") {ticket=nil} } else {
                    Button("Search the web", systemImage: "magnifyingglass") {origin=ToolRoute(studio);answer=nil;note="";ticket=UUID()}
                        .disabled(ToolRoute(studio)==nil || question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
                if ToolRoute(studio) == nil { AssistantToolNote("Choose a provider and model in chat to search the web.") }
            } header:{Text("Your question")} footer:{Text("Only this question goes to " + (studio.routeProvider?.host ?? "your provider") + " for web search. Requires a compatible Responses API model. Provider fees may apply.")}
            if ticket != nil { ProgressView("Searching with " + (studio.routeModel ?? "your model")) }
            if !note.isEmpty { AssistantToolNote(note, icon: "exclamationmark.triangle").transition(motion.appear) }
            if let answer,origin==ToolRoute(studio) {
                Section("Answer") { Text(verbatim: answer.text).font(.body).textSelection(.enabled).transition(motion.appear) }
                Section("Sources") {
                    if answer.sources.isEmpty { AssistantToolNote("The provider returned no source links with this answer.", icon: "link") }
                    ForEach(answer.sources) { s in
                        Link(destination: s.url) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: s.title).font(.body.weight(.medium))
                                Text(verbatim: s.url.host ?? "Source").font(.caption).foregroundStyle(Ink.muted)
                            }.padding(.vertical, 2)
                        }
                    }
                }
                Button("Add answer and sources to chat", systemImage: "text.badge.plus") {
                    do { try studio.appendDeviceText(answer.draft); studio.tab = .chat; dismiss() }
                    catch { withAnimation(motion.feedback) { note = error.localizedDescription } }
                }
            }
        }.folioForm().navigationTitle("Search the web").navigationBarTitleDisplayMode(.inline)
        .onAppear {if !seeded {question=studio.assistantInput ?? ""; seeded=true}}
        .onChange(of:phase) {_,p in if p == .background {ticket=nil;answer=nil}}
        .onChange(of:ToolRoute(studio)) {_,_ in ticket=nil;answer=nil;note=""}
        .task(id:ticket) {
            guard let t=ticket,let r=origin,r==ToolRoute(studio),let p=studio.provider(r.provider) else {return}
            defer {if ticket==t {ticket=nil}}
            do {let found=try await PortalClient().search(base:Endpoint.base(p.base),key:studio.vault.get(p.id),model:r.model,question:question)
                try Task.checkCancellation();guard t==ticket,r==ToolRoute(studio) else {return}
                withAnimation(motion.feedback) { answer = found }
            } catch {if !Task.isCancelled,t==ticket {withAnimation(motion.feedback) { note=assistantRequestError(error) }}}
        }
    }
}

private actor CanvasWords {
    private var text=""
    func append(_ part:String) {if text.utf8.count <= 100_000 {text += part}}
    func result() throws -> String {
        guard !text.isEmpty,text.utf8.count<=100_000 else {throw LocalFailure("The revision is empty or exceeds 100 KB. Try a shorter paragraph.")};return text
    }
}
private func assistantRequestError(_ error:Error) -> String {
    if error is PortalError || error is ResearchFailure || error is LocalFailure || error is KeychainVault.VaultError {return error.localizedDescription}
    return "Could not reach the provider. Check your connection, key and model."
}

struct AssistantCanvasView:View {
    @EnvironmentObject private var studio:Studio
    @AppMotion private var motion
    @ScaledMetric(relativeTo: .body) private var editorHeight: CGFloat = 155
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var document=""
    @State private var request=""
    @State private var note=""
    @State private var suggestion=""
    @State private var snapshot=""
    @State private var selected=0
    @State private var undo:String?
    @State private var origin:ToolRoute?
    @State private var ticket:UUID?
    @State private var seeded=false
    private var parts:[String] {CanvasRevision.paragraphs(document)}
    var body:some View {
        Form {
            Section {
                TextEditor(text:$document).font(.body).scrollContentBackground(.hidden).frame(minHeight:editorHeight)
                    .accessibilityLabel("Canvas document").disabled(ticket != nil)
                    .overlay(alignment: .topLeading) {
                        if document.isEmpty {
                            Text("Write or paste your first paragraph.").font(.body).foregroundStyle(Ink.muted)
                                .padding(.horizontal, 5).padding(.top, 8).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            } header:{Text("Document")} footer:{Text("Separate paragraphs with a blank line. Use Return to chat to keep the canvas as your draft.")}
            Section("Revise a paragraph") {
                Picker("Paragraph",selection:$selected) {ForEach(Array(parts.indices),id:\.self){i in Text("\(i+1). " + String(parts[i].prefix(45))).tag(i)}}
                TextField("What should change?",text:$request,axis:.vertical)
                if ticket != nil {ProgressView("Revising…");Button("Cancel revision"){ticket=nil}} else {
                    Button("Suggest a revision", systemImage: "pencil.line") {snapshot=document;origin=ToolRoute(studio);note="";suggestion="";ticket=UUID()}
                        .disabled(ToolRoute(studio)==nil || !parts.indices.contains(selected) || parts[selected].trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || request.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
                if ToolRoute(studio) == nil { AssistantToolNote("You can edit here offline. Choose a provider and model in chat to request a revision.") }
                Text("Only the selected paragraph and your instruction go to " + (studio.routeProvider?.host ?? "your provider") + ".").font(.footnote).foregroundStyle(Ink.muted)
            }
            if !suggestion.isEmpty {
                Section("Proposed revision") {
                    Text(verbatim: suggestion).textSelection(.enabled).transition(motion.appear)
                    Button("Accept revision", systemImage: "checkmark") {
                        guard let next=CanvasRevision.replace(in:document,snapshot:snapshot,at:selected,with:suggestion) else {note="The document changed or is too large. Request a new revision.";return}
                        let previous = document
                        document = next
                        withAnimation(motion.feedback) { undo = previous; suggestion = "" }
                    }
                    Button("Discard revision") { withAnimation(motion.feedback) { suggestion = "" } }
                }
            }
            if !note.isEmpty { AssistantToolNote(note, icon: "exclamationmark.triangle").transition(motion.appear) }
            Section {
                if let previous=undo {
                    Button("Undo accepted revision", systemImage: "arrow.uturn.backward") {
                        document = previous
                        withAnimation(motion.feedback) { undo = nil; suggestion = "" }
                    }.transition(motion.appear)
                }
                Button("Return to chat with this draft") {guard document.utf8.count<=100_000 else {note="Shorten the document to 100 KB first.";return};studio.draft=document;studio.tab = .chat;dismiss()}
                    .disabled(ticket != nil)
            }
        }.folioForm().navigationTitle("Writing canvas").navigationBarTitleDisplayMode(.inline)
        .onAppear {if !seeded {let seed=studio.assistantInput ?? "";document=seed.isEmpty ? studio.draft : seed;seeded=true}}
        .onChange(of:selected) {_,_ in ticket=nil;suggestion=""}
        .onChange(of:request) {_,_ in ticket=nil;suggestion=""}
        .onChange(of:document) {_,_ in selected=min(selected,max(0,parts.count-1));suggestion=""}
        .onChange(of:phase) {_,p in if p == .background {ticket=nil}}
        .onChange(of:ToolRoute(studio)) {_,_ in ticket=nil;suggestion=""}
        .task(id:ticket) {
            guard let t=ticket,let r=origin,r==ToolRoute(studio),let p=studio.provider(r.provider),parts.indices.contains(selected) else {return}
            defer {if t==ticket {ticket=nil}}
            let paragraph=parts[selected],instruction=request
            do {
                guard paragraph.utf8.count<=80_000,instruction.utf8.count<=4000 else {throw LocalFailure("Shorten the paragraph to 80 KB and the instruction to 4 KB.")}
                let buffer=CanvasWords()
                _=try await studio.client.reply(base:Endpoint.base(p.base),key:studio.vault.get(p.id),model:r.model,context:[.init(role:.system,content:"Rewrite only the supplied paragraph according to the instruction. Return only the replacement, with no preamble."),.init(role:.user,content:"Instruction:\n"+instruction+"\n\nParagraph:\n"+paragraph)],stream:false,effort:nil,requestUsage:false){ part in await buffer.append(part) }
                let result=try await buffer.result();try Task.checkCancellation();guard ticket==t,r==ToolRoute(studio),document==snapshot else {return}
                withAnimation(motion.feedback) { suggestion=result }
            } catch {if !Task.isCancelled,ticket==t { withAnimation(motion.feedback) { note=assistantRequestError(error) } }}
        }
    }
}
