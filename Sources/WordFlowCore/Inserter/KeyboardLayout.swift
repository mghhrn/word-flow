import Carbon.HIToolbox
import Foundation

/// Finds which physical key types a letter while Command is held, so shortcuts work on every keyboard layout.
@MainActor
public enum KeyboardLayout {
    /// The key that means "V" in Command-V on the current layout.
    public static func pasteKeyCode() -> CGKeyCode {
        let sources = [
            TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            // Layouts without Latin letters: apps then look at the Latin layout macOS pairs with them.
            TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
        ]
        for case let source? in sources {
            if let code = keyCode(typing: "v", in: source) { return code }
        }
        return CGKeyCode(kVK_ANSI_V)
    }

    static func keyCode(typing letter: Character, in source: TISInputSource) -> CGKeyCode? {
        (0..<CGKeyCode(128)).first { text(for: $0, in: source, modifiers: cmdKey) == String(letter) }
    }

    /// The characters a key types on the current layout, for showing shortcuts.
    static func text(for code: CGKeyCode, in source: TISInputSource, modifiers: Int = 0) -> String? {
        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            var deadKeys: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, code, UInt16(kUCKeyActionDown),
                UInt32(modifiers >> 8) & 0xFF, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeys, characters.count, &length, &characters)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: characters, count: length)
        }
    }

    public static func label(for code: CGKeyCode) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return text(for: code, in: source)?.uppercased()
    }
}
