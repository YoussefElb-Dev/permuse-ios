import SwiftUI

private struct PermuseSendMessageKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var permuseSendMessage: (() -> Void)? {
        get { self[PermuseSendMessageKey.self] }
        set { self[PermuseSendMessageKey.self] = newValue }
    }
}

struct PermuseCommands: Commands {
    @FocusedObject private var studio: Studio?
    @FocusedValue(\.permuseSendMessage) private var sendMessage

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Send Message") {
                sendMessage?()
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(sendMessage == nil)

            Button("Search Conversations") {
                studio?.focusLibrarySearch = true
                studio?.tab = .library
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(studio == nil || studio?.ephemeral == true)
        }

        CommandMenu("Navigate") {
            Button("Chat") { studio?.tab = .chat }
                .keyboardShortcut("1", modifiers: .command)
                .disabled(studio == nil || studio?.ephemeral == true)
            Button("Images") { studio?.tab = .images }
                .keyboardShortcut("2", modifiers: .command)
                .disabled(studio == nil || studio?.ephemeral == true)
            Button("Explore") { studio?.tab = .explore }
                .keyboardShortcut("3", modifiers: .command)
                .disabled(studio == nil || studio?.ephemeral == true)
            Button("Library") { studio?.tab = .library }
                .keyboardShortcut("4", modifiers: .command)
                .disabled(studio == nil || studio?.ephemeral == true)
            Button("Providers") { studio?.tab = .providers }
                .keyboardShortcut("5", modifiers: .command)
                .disabled(studio == nil || studio?.ephemeral == true)
        }
    }
}
