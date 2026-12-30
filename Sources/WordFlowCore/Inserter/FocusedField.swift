import ApplicationServices
import Carbon.HIToolbox

/// What can be learned about the text field that has the keyboard.
public enum FocusedField {
    /// True in password fields, on the lock screen, and while any app has secure keyboard entry on.
    @concurrent public static func isSecure() async -> Bool {
        if IsSecureEventInputEnabled() { return true }
        guard let element = focused() else { return false }
        return attribute(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
    }

    /// The character just before the cursor, or nil when the app does not say.
    /// An empty string means the cursor is at the very start.
    @concurrent static func characterBeforeCursor() async -> String? {
        guard let element = focused(),
              let value = attribute(element, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        guard range.location > 0 else { return "" }
        var before = CFRange(location: range.location - 1, length: 1)
        guard let parameter = AXValueCreate(.cfRange, &before) else { return nil }
        var result: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &result)
        return status == .success ? result as? String : nil
    }

    private static func focused() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        // An unresponsive app must not hold up the dictation.
        AXUIElementSetMessagingTimeout(system, 0.1)
        guard let value = attribute(system, kAXFocusedUIElementAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.1)
        return element
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}
