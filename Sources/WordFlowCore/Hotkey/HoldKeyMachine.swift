import Foundation

/// Decides what a hold of the dictation key means. Pure: it is told the time and what happened.
public struct HoldKeyMachine: Sendable {
    public enum Event: Sendable, Equatable {
        case down(otherModifiers: Bool)
        case up
        /// Any other key, including other modifiers.
        case otherKey
        case escape
        /// The Mac slept or locked, or the hold key was changed.
        case interrupted
        /// Regular check while holding.
        case tick(stillDown: Bool)
    }

    public enum Action: Sendable, Equatable { case start, finish, cancel }

    private enum State: Equatable {
        case idle
        case holding(since: TimeInterval)
        /// The key is still down, but this hold is over.
        case spent
    }

    public static let minimumHold: TimeInterval = 0.25
    public static let maximumHold: TimeInterval = 5 * 60

    private var state = State.idle

    public init() {}

    public var isHolding: Bool { if case .holding = state { true } else { false } }

    public mutating func handle(_ event: Event, at now: TimeInterval) -> Action? {
        switch (state, event) {
        case (.idle, .down(let others)), (.spent, .down(let others)):
            // With another modifier already down this is the start of a shortcut, not a dictation.
            state = others ? .spent : .holding(since: now)
            return others ? nil : .start
        case (.holding(let since), .up), (.holding(let since), .tick(stillDown: false)):
            state = .idle
            return now - since < Self.minimumHold ? .cancel : .finish
        case (.holding(let since), .tick(stillDown: true)):
            guard now - since >= Self.maximumHold else { return nil }
            state = .spent
            return .finish
        case (.holding, .otherKey), (.holding, .escape):
            state = .spent
            return .cancel
        case (.holding, .interrupted):
            state = .idle
            return .cancel
        case (.spent, .up), (.spent, .interrupted):
            state = .idle
            return nil
        default:
            return nil
        }
    }
}
