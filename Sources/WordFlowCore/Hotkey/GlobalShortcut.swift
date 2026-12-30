import AppKit
import Carbon.HIToolbox

/// A key with modifiers, such as Control-Option-L.
public struct KeyShortcut: Codable, Equatable, Sendable {
    public var keyCode: UInt16
    /// `NSEvent.ModifierFlags`, limited to Control, Option, Shift and Command.
    public var modifiers: UInt

    public static let switchLanguage = KeyShortcut(
        keyCode: UInt16(kVK_ANSI_L), modifiers: NSEvent.ModifierFlags([.control, .option]).rawValue)

    public init(keyCode: UInt16, modifiers: UInt) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Nil unless it holds Control, Option or Command: a plain key would be lost for typing.
    public init?(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        let flags = flags.intersection([.control, .option, .shift, .command])
        guard !flags.isDisjoint(with: [.control, .option, .command]) else { return nil }
        self.init(keyCode: keyCode, modifiers: flags.rawValue)
    }

    private var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var carbonModifiers: UInt32 {
        [(NSEvent.ModifierFlags.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
            .reduce(0) { flags.contains($1.0) ? $0 | UInt32($1.1) : $0 }
    }

    /// For example "⌃⌥L".
    @MainActor public var label: String {
        let symbols = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { flags.contains($0.0) }.map(\.1).joined()
        let named = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
        return symbols + (named[Int(keyCode)] ?? KeyboardLayout.label(for: keyCode) ?? "Key \(keyCode)")
    }
}

/// One system-wide shortcut. Needs no permission.
@MainActor
public final class GlobalShortcut {
    private var hotKey: EventHotKeyRef?
    private let action: () -> Void

    public init(action: @escaping () -> Void) {
        self.action = action
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, info in
            MainActor.assumeIsolated { Unmanaged<GlobalShortcut>.fromOpaque(info!).takeUnretainedValue().action() }
            return noErr
        }, 1, &type, Unmanaged.passRetained(self).toOpaque(), nil)  // lives as long as the app
    }

    /// Replaces the shortcut; nil turns it off. Returns false when the combination is taken.
    @discardableResult
    public func set(_ shortcut: KeyShortcut?) -> Bool {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        guard let shortcut else { return true }
        let id = EventHotKeyID(signature: 0x574F_5244, id: 1)
        return RegisterEventHotKey(
            UInt32(shortcut.keyCode), shortcut.carbonModifiers, id, GetApplicationEventTarget(), 0, &hotKey) == noErr
    }
}
