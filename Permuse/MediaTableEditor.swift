import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import Vision

enum TableOCR {
    struct Cell { let text: String; let box: CGRect }
    static let maxRows = 100, maxColumns = 20

    static func read(_ data: Data) async throws -> [[String]] {
        let image = try ImageStudioMedia.raster(data, maxSide: 3072)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        try Task.checkCancellation()
        var cells: [Cell] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            // Vision sometimes reports several columns as one line. Split only
            // across large horizontal gutters, retaining spaces inside a label.
            let words = candidate.string.split(whereSeparator: { $0.isWhitespace })
            var line: [Cell] = []
            for word in words {
                guard let bounds = try? candidate.boundingBox(for: word.startIndex..<word.endIndex) else {
                    line = []; break
                }
                let box = bounds.boundingBox
                if let last = line.last, box.minX - last.box.maxX < max(0.014, box.height * 0.8) {
                    line[line.count - 1] = Cell(text: last.text + " " + String(word), box: last.box.union(box))
                } else { line.append(Cell(text: String(word), box: box)) }
            }
            if line.isEmpty { line.append(Cell(text: candidate.string, box: observation.boundingBox)) }
            cells += line
        }
        return try rows(cells)
    }

    static func rows(_ cells: [Cell]) throws -> [[String]] {
        guard !cells.isEmpty else { throw LocalFailure("No text found. Try a closer, straight-on photo.") }
        let overLimit = LocalFailure("Crop to a smaller table (up to 100 rows and 20 columns).")
        guard cells.count <= maxRows * maxColumns else { throw overLimit }
        // Vision coordinates start at bottom left. Group by vertical overlap,
        // then match sparse rows to the nearest available reference column.
        var groups: [[Cell]] = []
        for cell in cells.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let anchor = groups.last?.first,
               abs(anchor.box.midY - cell.box.midY) <= max(anchor.box.height, cell.box.height) * 0.5 {
                groups[groups.count - 1].append(cell)
            } else { groups.append([cell]) }
        }
        let sorted = groups.map { $0.sorted { $0.box.minX < $1.box.minX } }
        guard sorted.count <= maxRows, let template = sorted.max(by: { $0.count < $1.count }),
              template.count <= maxColumns else { throw overLimit }
        return sorted.map { row in
            var result = Array(repeating: "", count: template.count)
            var start = 0
            for (index, cell) in row.enumerated() {
                let end = template.count - (row.count - index)
                let column = (start...end).min {
                    abs(template[$0].box.minX - cell.box.minX) < abs(template[$1].box.minX - cell.box.minX)
                } ?? start
                result[column] = cell.text; start = column + 1
            }
            return result
        }
    }

    static func csv(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { cell in
                let trimmed = cell.trimmingCharacters(in: .whitespacesAndNewlines)
                let formula = trimmed.first.map { "=+-@".contains($0) } == true && Double(trimmed) == nil
                let safe = (formula ? "'" : "") + cell.replacingOccurrences(of: "\"", with: "\"\"")
                return "\"" + safe + "\""
            }.joined(separator: ",")
        }.joined(separator: "\r\n")
    }
}

private struct TableCSVDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    let data: Data
    init(rows: [[String]]) { data = Data(TableOCR.csv(rows).utf8) }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

@MainActor struct MediaTableEditor: View {
    let scope: MediaScope
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var photo: PhotosPickerItem?
    @State private var rows: [[String]] = []
    @State private var failure: String?
    @State private var exporting = false
    @State private var document: TableCSVDocument?
    @State private var reading = false

    var body: some View {
        List {
            if reading {
                ProgressView("Reading table on this iPhone…")
            } else if rows.isEmpty {
                Section {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("Choose a table photo", systemImage: "photo")
                    }
                    ForEach(Array(studio.draftPhotos.indices), id: \.self) { index in
                        Button("Read draft photo \(index + 1)") {
                            guard studio.draftPhotos.indices.contains(index) else { return }
                            input = studio.draftPhotos[index]
                        }
                    }
                } footer: { Text("For best results crop to the table, with a clear gap between columns.") }
            } else {
                grid
                Section {
                    Button("Add CSV to draft") {
                        do { try scope.append(TableOCR.csv(rows), to: studio); dismiss() }
                        catch { failure = error.localizedDescription }
                    }
                    if !scope.temporary, !scope.protected {
                        Button("Export CSV…") {
                            guard MediaScope(studio) == scope else { return }
                            document = TableCSVDocument(rows: rows); exporting = true
                        }
                    }
                    Button("Discard table", role: .destructive) { rows = [] }
                } footer: { Text("Check every cell. Formula-like text is prefixed with an apostrophe in CSV.") }
            }
            if let failure { Text(verbatim: failure).foregroundStyle(.secondary) }
        }.folioForm().navigationTitle("Table to CSV")
        .task(id: photo) {
            guard let photo else { return }
            reading = true; failure = nil
            do {
                guard let item = try await photo.loadTransferable(type: ImageStudioPhoto.self) else {
                    throw LocalFailure("Choose an available photo.")
                }
                try Task.checkCancellation()
                input = item.png
            } catch { if !Task.isCancelled { failure = error.localizedDescription; reading = false } }
            self.photo = nil
        }
        .task(id: input) {
            guard let input else { return }
            reading = true; failure = nil
            do {
                let values = try await TableOCR.read(input)
                try Task.checkCancellation(); rows = values
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
            reading = false; self.input = nil
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .commaSeparatedText,
                      defaultFilename: "Table") { result in
            document = nil
            if case .failure(let error) = result { failure = error.localizedDescription }
        }
        .modifier(MediaReviewGuard(scope: scope))
    }

    @State private var input: Data?

    private var grid: some View {
        Section("\(rows.count) rows × \(rows.first?.count ?? 0) columns") {
            ScrollView(.horizontal) {
                LazyVStack(alignment: .leading) {
                    ForEach(rows.indices, id: \.self) { row in
                        HStack {
                            Text("\(row + 1)").font(.caption.monospacedDigit()).frame(width: 28)
                            ForEach(rows[row].indices, id: \.self) { column in
                                TextField("Value", text: cell(row, column)).frame(width: 128)
                                    .textFieldStyle(.roundedBorder)
                                    .accessibilityLabel("Row \(row + 1), column \(column + 1)")
                            }
                        }
                    }
                }
            }
            Button("Add row") { rows.append(Array(repeating: "", count: rows.first?.count ?? 1)) }
                .disabled(rows.count >= TableOCR.maxRows)
            Button("Add column") { for i in rows.indices { rows[i].append("") } }
                .disabled((rows.first?.count ?? 0) >= TableOCR.maxColumns)
        }
    }

    private func cell(_ row: Int, _ column: Int) -> Binding<String> {
        Binding(get: { rows.indices.contains(row) && rows[row].indices.contains(column) ? rows[row][column] : "" }, set: { value in
            guard rows.indices.contains(row), rows[row].indices.contains(column) else { return }
            rows[row][column] = value
        })
    }
}
