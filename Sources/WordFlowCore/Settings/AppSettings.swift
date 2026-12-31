import Foundation
import Observation

/// The user's choices, kept in UserDefaults. Nothing dictated is ever stored here.
@MainActor @Observable
public final class AppSettings {
    @ObservationIgnored private let defaults: UserDefaults

    public var holdKey: HoldKey { didSet { defaults.set(holdKey.rawValue, forKey: "holdKey") } }
    /// A microphone's UID, or nil to follow the system.
    public var microphone: String? { didSet { defaults.set(microphone, forKey: "microphone") } }
    public var playsSounds: Bool { didSet { defaults.set(playsSounds, forKey: "playsSounds") } }
    public var language: String { didSet { defaults.set(language, forKey: "language") } }
    /// Cycles through the installed languages. Nil when turned off.
    public var languageShortcut: KeyShortcut? {
        didSet { defaults.set(languageShortcut.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: "languageShortcut") }
    }
    /// Languages dictated in so far. The indicator names the language once there are two.
    public private(set) var usedLanguages: Set<String> { didSet { defaults.set(usedLanguages.sorted(), forKey: "usedLanguages") } }
    /// Built-in languages the user asked for, besides English.
    public var addedLanguages: Set<String> { didSet { defaults.set(addedLanguages.sorted(), forKey: "addedLanguages") } }
    public var words: [String] { didSet { defaults.set(words, forKey: "words") } }
    /// Bundle identifier to insertion method, for apps that do not use the default.
    public var appMethods: [String: InsertionMethod] {
        didSet { defaults.set(appMethods.mapValues(\.rawValue), forKey: "appMethods") }
    }
    public var hasFinishedSetup: Bool { didSet { defaults.set(hasFinishedSetup, forKey: "hasFinishedSetup") } }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        holdKey = defaults.string(forKey: "holdKey").flatMap(HoldKey.init) ?? .rightCommand
        microphone = defaults.string(forKey: "microphone")
        playsSounds = defaults.bool(forKey: "playsSounds")
        language = defaults.string(forKey: "language") ?? Catalogue.fallbackLanguage
        languageShortcut = if let saved = defaults.data(forKey: "languageShortcut") {
            try? JSONDecoder().decode(KeyShortcut.self, from: saved)
        } else {
            .switchLanguage
        }
        usedLanguages = Set(defaults.stringArray(forKey: "usedLanguages") ?? [])
        addedLanguages = Set(defaults.stringArray(forKey: "addedLanguages") ?? [])
        words = defaults.stringArray(forKey: "words") ?? []
        appMethods = (defaults.dictionary(forKey: "appMethods") as? [String: String] ?? [:]).compactMapValues(InsertionMethod.init)
        hasFinishedSetup = defaults.bool(forKey: "hasFinishedSetup")
    }

    public func method(for bundleID: String?) -> InsertionMethod { bundleID.flatMap { appMethods[$0] } ?? .paste }

    public func noteUse(of language: String) {
        if !usedLanguages.contains(language) { usedLanguages.insert(language) }
    }
}
