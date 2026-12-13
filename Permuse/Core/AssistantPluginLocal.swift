import Foundation

enum AssistantPluginMath: String, CaseIterable {
    case add = "+", subtract = "−", multiply = "×", divide = "÷"

    func apply(_ lhs: Double, _ rhs: Double) throws -> Double {
        let result: Double
        switch self {
        case .add: result = lhs + rhs
        case .subtract: result = lhs - rhs
        case .multiply: result = lhs * rhs
        case .divide:
            guard rhs != 0 else { throw AssistantPluginError("Division by zero has no result.") }
            result = lhs / rhs
        }
        guard lhs.isFinite, rhs.isFinite, result.isFinite else { throw AssistantPluginError("The numbers are outside the supported range.") }
        return result
    }
}

enum AssistantPluginUnit: String, CaseIterable {
    case km = "km", miles = "mi", meters = "m", feet = "ft", kilograms = "kg", pounds = "lb", celsius = "°C", fahrenheit = "°F"

    var family: String {
        switch self {
        case .km, .miles, .meters, .feet: return "Length"
        case .kilograms, .pounds: return "Mass"
        case .celsius, .fahrenheit: return "Temperature"
        }
    }

    private var scale: Double {
        switch self {
        case .km: return 1000
        case .miles: return 1609.344
        case .feet: return 0.3048
        case .pounds: return 0.45359237
        case .fahrenheit: return 5.0 / 9
        default: return 1
        }
    }

    func convert(_ value: Double, to target: Self) throws -> Double {
        guard family == target.family else { throw AssistantPluginError("Choose two units of the same kind.") }
        let base = (value - (self == .fahrenheit ? 32 : 0)) * scale
        let result = base / target.scale + (target == .fahrenheit ? 32 : 0)
        guard value.isFinite, result.isFinite else { throw AssistantPluginError("The number is outside the supported range.") }
        return result
    }
}

enum AssistantPluginLocal {
    static func number(_ text: String, locale: Locale = .current) throws -> Double {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = clean.replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
        guard clean.utf8.count <= 64, let value = Double(normalized), value.isFinite else {
            throw AssistantPluginError("Enter a finite number without grouping separators.")
        }
        return value
    }

    static func offset(_ date: Date, days text: String, calendar: Calendar = .current) throws -> Date {
        guard let days = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), (-36500...36500).contains(days),
              let result = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: date)) else {
            throw AssistantPluginError("Enter a whole number of days between −36500 and 36500.")
        }
        return result
    }
}
