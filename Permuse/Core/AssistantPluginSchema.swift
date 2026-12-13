import CoreFoundation
import Foundation

/// Only offer a form when the entire object schema is representable. Never resolve remote references.
struct AssistantPluginSchema {
    enum Kind: String { case string, number, integer, boolean }
    struct Field: Identifiable {
        let id: String
        let kind: Kind?
        let choices: [String] // JSON literals preserve the types of enum values.
        let required: Bool
        let detail: String
    }
    let fields: [Field]
    let allowsExtra: Bool

    init?(_ json: String) {
        typealias Object = AssistantPluginWire.Object
        let annotations: Set<String> = ["title", "description", "default", "examples", "$comment"]
        guard let root = try? AssistantPluginWire.object(Data(json.utf8)), root["type"] as? String == "object",
              Set(root.keys).isSubset(of: annotations.union(["type", "properties", "required", "additionalProperties", "$schema", "$defs", "$id"])),
              root["additionalProperties"] == nil || root["additionalProperties"] is Bool,
              root["properties"] == nil || root["properties"] is [String: Object],
              root["required"] == nil || root["required"] is [String] else { return nil }
        let props = root["properties"] as? [String: Object] ?? [:]
        let required = Set(root["required"] as? [String] ?? [])
        guard props.count <= 40, required.isSubset(of: Set(props.keys)) else { return nil }
        var parsed: [Field] = []
        for name in props.keys.sorted() {
            guard !name.isEmpty, let prop = props[name],
                  Set(prop.keys).isSubset(of: annotations.union(["type", "enum", "format"])) else { return nil }
            let kind = (prop["type"] as? String).flatMap(Kind.init(rawValue:))
            guard prop["type"] == nil || kind != nil else { return nil }
            var choices: [String] = []
            if let values = prop["enum"] {
                guard let list = values as? [Any], (1...64).contains(list.count) else { return nil }
                for value in list {
                    guard Self.accepts(value, kind: kind), let literal = Self.literal(value) else { return nil }
                    choices.append(literal)
                }
                guard Set(choices).count == choices.count else { return nil }
            } else if kind == .boolean { choices = ["true", "false"] }
            else if kind == nil { return nil }
            parsed.append(Field(id: name, kind: kind, choices: choices, required: required.contains(name), detail: prop["description"] as? String ?? ""))
        }
        fields = parsed
        allowsExtra = root["additionalProperties"] as? Bool ?? true
    }

    func arguments(_ entries: [String: String], requireAll: Bool = true) throws -> String {
        var object: AssistantPluginWire.Object = [:]
        for field in fields {
            guard let raw = entries[field.id], !raw.isEmpty else { continue }
            guard raw.utf8.count <= AssistantPluginWire.argumentLimit else { throw AssistantPluginError("Shorten \(field.id).") }
            if !field.choices.isEmpty {
                guard field.choices.contains(raw) else { throw AssistantPluginError("Choose a listed value for \(field.id).") }
                object[field.id] = try JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed)
            } else {
                switch field.kind {
                case .string: object[field.id] = raw
                case .integer:
                    guard let n = Int64(raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw AssistantPluginError("Enter a whole number for \(field.id).") }
                    object[field.id] = n
                case .number:
                    guard let n = try? AssistantPluginLocal.number(raw) else { throw AssistantPluginError("Enter a finite number for \(field.id).") }
                    object[field.id] = n
                default: throw AssistantPluginError("Use the JSON editor for \(field.id).")
                }
            }
        }
        if requireAll { try validate(object) }
        return try AssistantPluginWire.printJSON(object)
    }

    func validate(_ object: AssistantPluginWire.Object) throws {
        for field in fields {
            guard let value = object[field.id] else {
                if field.required { throw AssistantPluginError("\(field.id) is required.") }
                continue
            }
            guard Self.accepts(value, kind: field.kind) else { throw AssistantPluginError("Check the value type for \(field.id).") }
            if !field.choices.isEmpty, !field.choices.contains(Self.literal(value) ?? "") { throw AssistantPluginError("Choose a listed value for \(field.id).") }
        }
        if !allowsExtra, !Set(object.keys).isSubset(of: Set(fields.map(\.id))) { throw AssistantPluginError("The schema does not allow extra argument names.") }
    }

    private static func accepts(_ value: Any, kind: Kind?) -> Bool {
        if value is String { return kind == nil || kind == .string }
        guard let number = value as? NSNumber else { return false }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return kind == nil || kind == .boolean }
        guard number.doubleValue.isFinite else { return false }
        if kind == .integer {
            var decimal = number.decimalValue, integral = Decimal()
            NSDecimalRound(&integral, &decimal, 0, .down)
            return integral == decimal
        }
        return kind == nil || kind == .number
    }

    private static func literal(_ value: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
