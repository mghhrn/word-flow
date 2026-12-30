import CoreGraphics

/// The key you hold to dictate.
public enum HoldKey: String, CaseIterable, Codable, Sendable {
    case rightCommand, rightOption, fn, f13

    public var title: String {
        switch self {
        case .rightCommand: "Right Command"
        case .rightOption: "Right Option"
        case .fn: "Fn (Globe)"
        case .f13: "F13"
        }
    }

    var keyCode: Int64 {
        switch self {
        case .rightCommand: 54
        case .rightOption: 61
        case .fn: 63
        case .f13: 105
        }
    }

    /// The generic modifier flag this key sets, or nil for an ordinary key.
    var modifier: CGEventFlags? {
        switch self {
        case .rightCommand: .maskCommand
        case .rightOption: .maskAlternate
        case .fn: .maskSecondaryFn
        case .f13: nil
        }
    }

    /// The flag bit that tells this physical key from its twin on the left side (IOLLEvent.h).
    private var ownBit: UInt64 {
        switch self {
        case .rightCommand: 0x10
        case .rightOption: 0x40
        case .fn: CGEventFlags.maskSecondaryFn.rawValue
        case .f13: 0
        }
    }

    func isDown(in flags: CGEventFlags) -> Bool { flags.rawValue & ownBit != 0 }

    /// Whether a modifier other than this key is held. Left and right twins count as different keys.
    func otherModifiers(in flags: CGEventFlags) -> Bool {
        var others: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand]
        if let modifier { others.remove(modifier) }
        if !flags.isDisjoint(with: others) { return true }
        let leftTwin: UInt64 = switch self {
        case .rightCommand: 0x08
        case .rightOption: 0x20
        case .fn, .f13: 0
        }
        return flags.rawValue & leftTwin != 0
    }
}
