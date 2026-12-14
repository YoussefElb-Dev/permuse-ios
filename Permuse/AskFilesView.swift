import SwiftUI

struct AskFilesView: View {
    @EnvironmentObject private var studio:Studio
    let close:()->Void
    @State private var query=""
    @State private var question=""
    @State private var hits:[FilePassage]=[]
    @State private var chosen:[FilePassage]=[]
    @State private var error:String?
    var body:some View {
        List {
            Section { TextField("Find words in imported files",text:$query).textInputAutocapitalization(.never).accessibilityIdentifier("passage-query") } footer: { Text("Search the text of files already imported to this workspace. Select the passages you want your model to read.") }
            if !query.isEmpty { Section("Matching passages") {
                if hits.isEmpty {Text("No matching passages.").foregroundStyle(.secondary)}
                ForEach(hits) {hit in Button {toggle(hit)} label:{ VStack(alignment:.leading,spacing:6){
                    Label(hit.filename + " · " + hit.citation,systemImage:chosen.contains(where:{$0.id==hit.id}) ? "checkmark.circle.fill":"circle").font(.caption)
                    Text(verbatim:hit.text).foregroundStyle(.primary)
                } } }
                if hits.count==60 {Text("Showing the first 60 matches. Refine the search for more.").font(.footnote)}
            } }
            Section("Your question") {
                TextField("What would you like to know?",text:$question,axis:.vertical)
                Text("\(chosen.count) passages selected").font(.footnote)
                if !chosen.isEmpty {Button("Clear selection") {chosen=[]}}
                Button("Add question and passages to draft") {add()}.disabled(chosen.isEmpty || question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                if let error {Text(error).font(.footnote)}
            }
        }.folioForm().navigationTitle("Ask your files").navigationBarTitleDisplayMode(.inline)
        .task(id:query) {
            let files=studio.bench.files.filter{studio.thread?.project == nil || $0.project==studio.thread?.project};let term=query
            hits=[];guard !term.isEmpty else {return}
            do {try await Task.sleep(for:.milliseconds(220));let task=Task.detached(priority:.userInitiated){FilePassages.search(files,query:term)};let result=await withTaskCancellationHandler {await task.value} onCancel:{task.cancel()};try Task.checkCancellation();hits=result} catch {}
        }
    }
    private func toggle(_ hit:FilePassage){if let i=chosen.firstIndex(where:{$0.id==hit.id}){chosen.remove(at:i)}else{chosen.append(hit)}}
    private func add(){
        let visible=Set(studio.bench.files.filter{studio.thread?.project == nil || $0.project == studio.thread?.project}.map(\.id))
        guard chosen.allSatisfy({visible.contains($0.id.file)}) else {error="A selected file is no longer available. Select the passages again.";return}
        let context=chosen.map{"[Source: " + $0.filename + "]\n" + $0.citation + " " + $0.text}.joined(separator:"\n\n")
        do {try studio.appendDeviceText(question + "\n\nUse the selected excerpts as reference and cite their page or section labels.\n\n" + context);close()}catch{self.error=error.localizedDescription}
    }
}
