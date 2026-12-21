import SwiftUI

enum ChatReadingSize: String, CaseIterable, Identifiable {
    case standard, large, extraLarge

    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: return "Standard"
        case .large: return "Large"
        case .extraLarge: return "Extra large"
        }
    }
    var bodyFont: Font {
        switch self {
        case .standard: return .body
        case .large: return .system(.title3)
        case .extraLarge: return .system(.title2)
        }
    }
    var lineSpacing: CGFloat {
        switch self {
        case .standard: return 4
        case .large: return 5
        case .extraLarge: return 6
        }
    }
}

private struct ChatReadingSizeKey: EnvironmentKey {
    static let defaultValue = ChatReadingSize.standard
}

extension EnvironmentValues {
    var chatReadingSize: ChatReadingSize {
        get { self[ChatReadingSizeKey.self] }
        set { self[ChatReadingSizeKey.self] = newValue }
    }
}
