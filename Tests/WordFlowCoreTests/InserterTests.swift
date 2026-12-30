import AppKit
import Carbon.HIToolbox
import Testing
@testable import WordFlowCore

/// Uses private pasteboards, never the real clipboard.
@MainActor
struct ClipboardTests {
    private let pasteboard = NSPasteboard(name: NSPasteboard.Name("wordflow.test.\(UUID().uuidString)"))
    private let quick = Duration.milliseconds(30)

    private func contents() -> [[String: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.map { ($0.rawValue, item.data(forType: $0) ?? Data()) })
        }
    }

    @Test func restoresTextImagesAndFiles() async throws {
        let rich = NSPasteboardItem()
        rich.setString("before", forType: .string)
        rich.setString("<b>before</b>", forType: .html)
        let image = NSPasteboardItem()
        image.setData(Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0) }), forType: .png)
        let file = NSPasteboardItem()
        file.setString("file:///System/Library/CoreServices/Finder.app/", forType: .fileURL)
        pasteboard.clearContents()
        pasteboard.writeObjects([rich, image, file])
        let before = contents()

        let loan = try #require(ClipboardLoan("dictated", on: pasteboard))
        #expect(pasteboard.string(forType: .string) == "dictated")
        #expect(pasteboard.types?.contains(ClipboardSnapshot.transient) == true)
        #expect(pasteboard.types?.contains(ClipboardSnapshot.concealed) == true)
        #expect(await loan.waitUntilRead(settle: quick))
        loan.giveBack()
        #expect(contents() == before)
        #expect(before.count == 3)
        pasteboard.releaseGlobally()
    }

    @Test func restoresAnEmptyClipboard() throws {
        pasteboard.clearContents()
        let loan = try #require(ClipboardLoan("dictated", on: pasteboard))
        loan.giveBack()
        #expect(pasteboard.string(forType: .string) == nil)
        pasteboard.releaseGlobally()
    }

    @Test func leavesNewerContentsAlone() async throws {
        pasteboard.clearContents()
        pasteboard.setString("before", forType: .string)
        let loan = try #require(ClipboardLoan("dictated", on: pasteboard))
        pasteboard.clearContents()
        pasteboard.setString("copied meanwhile", forType: .string)
        _ = await loan.waitUntilRead(settle: quick)
        loan.giveBack()
        #expect(pasteboard.string(forType: .string) == "copied meanwhile")
        pasteboard.releaseGlobally()
    }

    @Test func noticesWhenNothingTookTheText() async throws {
        pasteboard.clearContents()
        let loan = try #require(ClipboardLoan("dictated", on: pasteboard))
        #expect(await loan.waitUntilRead(settle: quick, patience: .milliseconds(80)) == false)
        pasteboard.releaseGlobally()
    }
}

@MainActor
struct KeystrokeTests {
    @Test func typingNeverContainsReturn() {
        #expect(Keystrokes.singleLine("one\ntwo\r\nthree\u{2028}four\tfive\u{3}") == "one two three four five")
    }

    @Test func chunksKeepCharactersWhole() {
        let text = String(repeating: "👩‍👩‍👧‍👦é", count: 9) + "plain text that goes on for a while"
        let chunks = Keystrokes.chunks(text)
        #expect(chunks.joined() == text)
        #expect(chunks.allSatisfy { $0.utf16.count <= 20 })
    }

    /// Command-V has a key on every layout macOS ships, directly or through its Latin partner.
    @Test func everyLayoutCanPaste() throws {
        let filter = [kTISPropertyInputSourceType: kTISTypeKeyboardLayout] as CFDictionary
        let layouts = try #require(TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])
        #expect(layouts.count > 100)
        var found: [String: CGKeyCode] = [:]
        for layout in layouts {
            guard let property = TISGetInputSourceProperty(layout, kTISPropertyInputSourceID) else { continue }
            let id = Unmanaged<CFString>.fromOpaque(property).takeUnretainedValue() as String
            found[id] = KeyboardLayout.keyCode(typing: "v", in: layout)
        }
        #expect(found["com.apple.keylayout.US"] == 9)
        #expect(found["com.apple.keylayout.Dvorak"] == 47)
        #expect(found["com.apple.keylayout.DVORAK-QWERTYCMD"] == 9)
        #expect(found["com.apple.keylayout.Russian"] == 9)
        #expect(found["com.apple.keylayout.Persian-ISIRI2901"] != nil)
    }
}
