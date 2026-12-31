import AppKit

/// How text reaches an app.
public enum InsertionMethod: String, CaseIterable, Codable, Sendable {
    case paste, type, off
}

public enum InsertionResult: Sendable, Equatable {
    case inserted
    /// A password field or secure keyboard entry is active.
    case secure
    /// The app did not take the pasted text.
    case ignored
}

@MainActor
public protocol TextInserting: AnyObject {
    /// When the app took the last inserted text, to measure how long the user waited.
    var delivered: ContinuousClock.Instant? { get }
    func insert(_ text: String, language: String, method: InsertionMethod) async -> InsertionResult
}

/// Puts text at the cursor of the frontmost app, by pasting or by typing.
@MainActor
public final class TextInserter: TextInserting {
    private let pasteboard: NSPasteboard
    public private(set) var delivered: ContinuousClock.Instant?
    /// The app that received the last text, until the user types something themselves.
    private var continuing: pid_t?
    /// Called after an insertion, to learn about the user's next key press through `userTyped`.
    public var onInserted: () -> Void = {}

    public init(pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    public func userTyped() { continuing = nil }

    public func insert(_ text: String, language: String, method: InsertionMethod) async -> InsertionResult {
        if await FocusedField.isSecure() { return .secure }
        let app = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let before = await FocusedField.characterBeforeCursor()
        let follows = app != nil && app == continuing
        let text = Spacing.needsSpace(before: before, continuing: follows, text: text, language: language) ? " " + text : text

        delivered = nil
        let result: InsertionResult
        if method == .paste, let loan = ClipboardLoan(text, on: pasteboard) {
            Keystrokes.paste()
            result = await loan.waitUntilRead() ? .inserted : .ignored
            delivered = loan.firstRead
            loan.giveBack()
        } else {
            await Keystrokes.type(text)
            delivered = .now
            result = .inserted
        }
        if result == .inserted {
            continuing = app
            onInserted()
        }
        return result
    }
}

/// Decides whether dictated text needs a space to separate it from what is already there.
enum Spacing {
    /// `before` is the character left of the cursor, empty at the start of a field, nil when unknown.
    static func needsSpace(before: String?, continuing: Bool, text: String, language: String) -> Bool {
        guard TranscriptJoiner.usesSpaces(language), let first = text.first, first.isLetter || first.isNumber else { return false }
        guard let before else { return continuing }
        guard let last = before.last else { return false }
        return last.isLetter || last.isNumber || ".,!?;:…)]}%。؟،؛।”»".contains(last)
    }
}

/// Keyboard events made by this app. Their modifiers are independent of the keys the user is holding.
@MainActor
enum Keystrokes {
    static func paste() {
        let key = KeyboardLayout.pasteKeyCode()
        for down in [true, false] { post(key: key, down: down, flags: .maskCommand) }
    }

    /// Types text as characters. Never sends Return: it could submit a message or run a command.
    static func type(_ text: String) async {
        for chunk in chunks(singleLine(text)) {
            let units = Array(chunk.utf16)
            for down in [true, false] { post(key: 0, down: down, flags: [], characters: units) }
            // Some apps drop characters that arrive in one burst.
            try? await Task.sleep(for: .milliseconds(4))
        }
    }

    /// Line breaks, tabs and other control characters become single spaces.
    static func singleLine(_ text: String) -> String {
        let separators = CharacterSet.newlines.union(.controlCharacters)
        return text.components(separatedBy: separators).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// One keyboard event carries at most 20 UTF-16 units. Never cuts through a character.
    static func chunks(_ text: String, limit: Int = 20) -> [String] {
        text.reduce(into: [String]()) { result, character in
            if let last = result.last, last.utf16.count + character.utf16.count <= limit {
                result[result.count - 1].append(character)
            } else {
                result.append(String(character))
            }
        }
    }

    private static func post(key: CGKeyCode, down: Bool, flags: CGEventFlags, characters: [UniChar]? = nil) {
        guard let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: key, keyDown: down) else { return }
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: HotkeyMonitor.ownEventMark)
        if let characters { event.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: characters) }
        event.post(tap: .cgSessionEventTap)
    }
}
