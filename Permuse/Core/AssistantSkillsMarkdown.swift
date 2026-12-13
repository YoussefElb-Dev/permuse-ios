import Foundation

/// One UTF-8 document, no dependencies or executable capabilities. Metadata other than
/// name/description and our display title is ignored; links, code and paths stay literal.
enum AssistantSkillsMarkdown {
    static let maxBytes = 32 * 1024

    static func export(_ skill: AssistantSkill) throws -> String {
        let skill = try skill.normalized()
        func quoted(_ value: String) throws -> String {
            String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        }
        // Agent Skills names use 1–64 lowercase letters, digits and single hyphens.
        let folded = skill.name.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX")).lowercased()
        let words = folded.utf8.split { !(97...122).contains($0) && !(48...57).contains($0) }
        let slug = String(words.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "-").prefix(64))
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let title = slug == skill.name ? "" : "metadata:\n  permuse-title: \(try quoted(skill.name))\n"
        return "---\nname: \(slug.isEmpty ? "permuse-skill" : slug)\ndescription: \(try quoted(skill.summary))\n\(title)---\n\n\(skill.instructions)\n"
    }

    static func parse(_ data: Data, filename: String = "SKILL.md") throws -> AssistantSkill {
        guard data.count <= maxBytes, var text = String(data: data, encoding: .utf8) else {
            throw AssistantSkillsError("Choose a UTF-8 Markdown or text file no larger than 32 KiB.")
        }
        if text.first == "\u{FEFF}" { text.removeFirst() }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var name = "", summary = "", body = lines[...]
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            guard let end = lines.indices.dropFirst().first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == "---" && !indented(lines[$0]) }) else {
                throw AssistantSkillsError("Close the SKILL.md header with a second --- line.")
            }
            var seen = Set<String>(), i = 1, inMetadata = false
            var displayTitle: String?
            while i < end {
                let line = lines[i]; i += 1
                if !indented(line), !line.isEmpty { inMetadata = line.trimmingCharacters(in: .whitespaces) == "metadata:" }
                if inMetadata && line.hasPrefix("  permuse-title:") {
                    let value = line.dropFirst("  permuse-title:".count).trimmingCharacters(in: .whitespaces)
                    displayTitle = try? JSONDecoder().decode(String.self, from: Data(value.utf8))
                }
                guard !indented(line), let colon = line.firstIndex(of: ":") else { continue }
                let key = line[..<colon].trimmingCharacters(in: .whitespaces)
                guard key == "name" || key == "description" else { continue }
                guard seen.insert(key).inserted else { throw AssistantSkillsError("Duplicate \(key) in SKILL.md.") }
                var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if [">", ">-", ">+", "|", "|-", "|+"].contains(value) {
                    var pieces: [String] = []
                    while i < end && (indented(lines[i]) || lines[i].isEmpty) {
                        let piece = lines[i].trimmingCharacters(in: .whitespaces)
                        if !piece.isEmpty { pieces.append(piece) }; i += 1
                    }
                    value = pieces.joined(separator: " ")
                } else if value.first == "\"" {
                    guard let decoded = try? JSONDecoder().decode(String.self, from: Data(value.utf8)) else {
                        throw AssistantSkillsError("Invalid quoted \(key) in SKILL.md.")
                    }
                    value = decoded
                } else if value.first == "'" {
                    guard value.count >= 2, value.last == "'" else { throw AssistantSkillsError("Unclosed quote in \(key).") }
                    value = String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
                }
                if key == "name" { name = value } else { summary = value }
            }
            if !name.isEmpty, let displayTitle { name = displayTitle }
            body = lines[(end + 1)...]
        } else if let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }), lines[first].hasPrefix("# ") {
            name = String(lines[first].dropFirst(2)); body = lines[(first + 1)...]
        } else {
            let stem = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
            name = stem.lowercased() == "skill" || stem.isEmpty ? "Imported skill" : stem
        }
        return try AssistantSkill(name: name, summary: summary, instructions: body.joined(separator: "\n")).normalized()
    }

    private static func indented(_ line: String) -> Bool { line.first == " " || line.first == "\t" }
}
