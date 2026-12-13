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
                    Button("Search the web") {origin=ToolRoute(studio);answer=nil;note="";ticket=UUID()}
                        .disabled(ToolRoute(studio)==nil || question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            } header:{Text("Your question")} footer:{Text("Only this question goes to " + (studio.routeProvider?.host ?? "your provider") + " for web search. Requires a compatible Responses API model. Provider fees may apply.")}
            if ticket != nil { ProgressView("Searching with " + (studio.routeModel ?? "your model")) }
            if !note.isEmpty {Text(note).font(.callout)}
            if let answer,origin==ToolRoute(studio) {
                Section("Answer") {Text(verbatim:answer.text).textSelection(.enabled)}
                Section("Sources") { ForEach(answer.sources) { s in Link(destination:s.url) {VStack(alignment:.leading){Text(verbatim:s.title);Text(verbatim:s.url.host ?? "Source").font(.caption)}} } }
                Button("Add answer and sources to chat") {do {try studio.appendDeviceText(answer.draft);studio.tab = .chat;dismiss()} catch {note=error.localizedDescription}}
            }
        }.navigationTitle("Search the web").navigationBarTitleDisplayMode(.inline)
        .onAppear {if !seeded {question=studio.assistantInput ?? ""; seeded=true}}
        .onChange(of:phase) {_,p in if p == .background {ticket=nil;answer=nil}}
        .onChange(of:ToolRoute(studio)) {_,_ in ticket=nil;answer=nil;note=""}
        .task(id:ticket) {
            guard let t=ticket,let r=origin,r==ToolRoute(studio),let p=studio.provider(r.provider) else {return}
            defer {if ticket==t {ticket=nil}}
            do {let found=try await PortalClient().search(base:Endpoint.base(p.base),key:studio.vault.get(p.id),model:r.model,question:question)
                try Task.checkCancellation();guard t==ticket,r==ToolRoute(studio) else {return};answer=found
            } catch {if !Task.isCancelled,t==ticket {note=assistantRequestError(error)}}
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
            Section {TextEditor(text:$document).frame(minHeight:155).accessibilityLabel("Canvas document").disabled(ticket != nil)} header:{Text("Document")} footer:{Text("Separate paragraphs with a blank line. Use Return to chat to keep the canvas as your draft.")}
            Section("Revise a paragraph") {
                Picker("Paragraph",selection:$selected) {ForEach(Array(parts.indices),id:\.self){i in Text("\(i+1). " + String(parts[i].prefix(45))).tag(i)}}
                TextField("What should change?",text:$request,axis:.vertical)
                if ticket != nil {ProgressView("Revising…");Button("Cancel revision"){ticket=nil}} else {
                    Button("Suggest a revision") {snapshot=document;origin=ToolRoute(studio);note="";suggestion="";ticket=UUID()}
                        .disabled(ToolRoute(studio)==nil || !parts.indices.contains(selected) || parts[selected].trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || request.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
                Text("Only the selected paragraph and your instruction go to " + (studio.routeProvider?.host ?? "your provider") + ".").font(.footnote).foregroundStyle(.secondary)
            }
            if !suggestion.isEmpty {Section("Proposed revision") {Text(verbatim:suggestion).textSelection(.enabled);Button("Accept revision") {
                guard let next=CanvasRevision.replace(in:document,snapshot:snapshot,at:selected,with:suggestion) else {note="The document changed or is too large. Request a new revision.";return};undo=document;document=next;suggestion=""
            };Button("Discard revision"){suggestion=""}}}
            if !note.isEmpty {Text(note).font(.callout)}
            Section {
                if let previous=undo {Button("Undo accepted revision") {document=previous;undo=nil;suggestion=""}}
                Button("Return to chat with this draft") {guard document.utf8.count<=100_000 else {note="Shorten the document to 100 KB first.";return};studio.draft=document;studio.tab = .chat;dismiss()}
                    .disabled(ticket != nil)
            }
        }.navigationTitle("Writing canvas").navigationBarTitleDisplayMode(.inline)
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
                let result=try await buffer.result();try Task.checkCancellation();guard ticket==t,r==ToolRoute(studio),document==snapshot else {return};suggestion=result
            } catch {if !Task.isCancelled,ticket==t {note=assistantRequestError(error)}}
        }
    }
}
