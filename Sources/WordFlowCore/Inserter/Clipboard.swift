import AppKit
import Synchronization

/// Everything that was on the clipboard, so it can be put back after a paste.
@MainActor
struct ClipboardSnapshot {
    private let items: [[(NSPasteboard.PasteboardType, Data)]]

    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    private static let remote = NSPasteboard.PasteboardType("com.apple.is-remote-clipboard")

    /// Nil when the clipboard cannot be read back without asking the user or fetching it from another device.
    init?(_ pasteboard: NSPasteboard) {
        let access = pasteboard.accessBehavior
        guard access != .alwaysDeny, access != .ask else { return nil }
        guard pasteboard.types?.contains(Self.remote) != true else { return nil }
        items = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    func restore(to pasteboard: NSPasteboard) {
        // A copied password must not start syncing to other devices because we put it back.
        let isSecret = items.joined().contains { $0.0 == Self.concealed }
        pasteboard.prepareForNewContents(with: isSecret ? .currentHostOnly : [])
        let restored = items.filter { !$0.isEmpty }.map { types in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { pasteboard.writeObjects(restored) }
    }
}

/// Hands the text over when an app asks for it, and remembers when that was. AppKit may ask on any thread.
private final class TextOffer: NSObject, NSPasteboardItemDataProvider, Sendable {
    private let text: String
    private let reads = Mutex<(first: ContinuousClock.Instant, last: ContinuousClock.Instant)?>(nil)
    var firstRead: ContinuousClock.Instant? { reads.withLock { $0?.first } }
    var lastRead: ContinuousClock.Instant? { reads.withLock { $0?.last } }

    init(_ text: String) { self.text = text }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        let now = ContinuousClock.now
        reads.withLock { $0 = ($0?.first ?? now, now) }
        item.setString(text, forType: type)
    }
}

/// Lends dictated text to the clipboard, notices when an app takes it, then puts the old contents back.
@MainActor
final class ClipboardLoan {
    private let pasteboard: NSPasteboard
    private let snapshot: ClipboardSnapshot
    private let offer: TextOffer
    private let changeCount: Int
    /// When the text was first taken.
    var firstRead: ContinuousClock.Instant? { offer.firstRead }

    init?(_ text: String, on pasteboard: NSPasteboard) {
        guard let snapshot = ClipboardSnapshot(pasteboard) else { return nil }
        self.pasteboard = pasteboard
        self.snapshot = snapshot
        offer = TextOffer(text)

        // Stays on this Mac, and asks clipboard managers not to keep it.
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        let item = NSPasteboardItem()
        item.setDataProvider(offer, forTypes: [.string])
        item.setData(Data(), forType: ClipboardSnapshot.transient)
        item.setData(Data(), forType: ClipboardSnapshot.concealed)
        pasteboard.writeObjects([item])
        changeCount = pasteboard.changeCount
    }

    /// Waits until the text has been taken, or `patience` runs out. Returns whether it was taken.
    func waitUntilRead(settle: Duration = .milliseconds(400), patience: Duration = .milliseconds(1500)) async -> Bool {
        let start = ContinuousClock.now
        while pasteboard.changeCount == changeCount {
            let waited = ContinuousClock.now - start
            // Something else may look at the clipboard first, so always give the target app a moment.
            if let lastRead = offer.lastRead, waited > settle, ContinuousClock.now - lastRead > .milliseconds(150) { return true }
            if waited > patience { return offer.lastRead != nil }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return offer.lastRead != nil
    }

    /// Puts the old contents back, unless something else has used the clipboard since.
    func giveBack() {
        guard pasteboard.changeCount == changeCount else { return }
        snapshot.restore(to: pasteboard)
    }
}
