import CoreGraphics
import Testing
@testable import WordFlowCore

struct HoldKeyMachineTests {
    private func run(_ steps: [(HoldKeyMachine.Event, Double)]) -> [HoldKeyMachine.Action] {
        var machine = HoldKeyMachine()
        return steps.compactMap { machine.handle($0.0, at: $0.1) }
    }

    @Test func holdAndReleaseDictates() {
        #expect(run([(.down(otherModifiers: false), 0), (.up, 2)]) == [.start, .finish])
    }

    @Test func recordingStartsAtOnce() {
        #expect(run([(.down(otherModifiers: false), 0)]) == [.start])
    }

    @Test func shortTapIsDiscarded() {
        #expect(run([(.down(otherModifiers: false), 0), (.up, 0.2)]) == [.start, .cancel])
        #expect(run([(.down(otherModifiers: false), 0), (.up, 0.25)]) == [.start, .finish])
    }

    @Test func anotherKeyCancelsOnceAndStaysCancelled() {
        #expect(run([(.down(otherModifiers: false), 0), (.otherKey, 1), (.otherKey, 1.1), (.tick(stillDown: true), 1.2), (.up, 3)]) == [.start, .cancel])
    }

    @Test func escapeCancels() {
        #expect(run([(.down(otherModifiers: false), 0), (.escape, 1), (.up, 2)]) == [.start, .cancel])
    }

    @Test func otherModifierFirstMeansShortcut() {
        #expect(run([(.down(otherModifiers: true), 0), (.up, 2)]) == [])
    }

    @Test func worksAgainAfterEachEnding() {
        var machine = HoldKeyMachine()
        let endings: [[HoldKeyMachine.Event]] = [[.up], [.otherKey, .up], [.escape, .up], [.interrupted], [.tick(stillDown: false)], [.otherKey]]
        for ending in endings {
            #expect(machine.handle(.down(otherModifiers: false), at: 0) == .start)
            for event in ending { _ = machine.handle(event, at: 1) }
        }
        #expect(machine.handle(.down(otherModifiers: false), at: 0) == .start)
    }

    @Test func missedReleaseIsNoticedByTheNextCheck() {
        #expect(run([(.down(otherModifiers: false), 0), (.tick(stillDown: true), 1), (.tick(stillDown: false), 1.25), (.up, 9)]) == [.start, .finish])
    }

    @Test func finishesAfterFiveMinutes() {
        #expect(run([(.down(otherModifiers: false), 0), (.tick(stillDown: true), 299), (.tick(stillDown: true), 300), (.tick(stillDown: true), 301), (.up, 400)]) == [.start, .finish])
    }

    @Test func sleepOrLockDiscards() {
        #expect(run([(.down(otherModifiers: false), 0), (.interrupted, 5), (.up, 6)]) == [.start, .cancel])
    }

    @Test func strayEventsDoNothingWhenIdle() {
        #expect(run([(.up, 0), (.otherKey, 1), (.escape, 2), (.interrupted, 3), (.tick(stillDown: false), 4)]) == [])
    }

    @Test func rightCommandIsNotLeftCommand() {
        let right = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x10)
        let left = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x08)
        #expect(HoldKey.rightCommand.isDown(in: right))
        #expect(!HoldKey.rightCommand.isDown(in: left))
        #expect(!HoldKey.rightCommand.otherModifiers(in: right))
        #expect(HoldKey.rightCommand.otherModifiers(in: right.union(left)))
        #expect(HoldKey.rightCommand.otherModifiers(in: right.union(.maskShift)))
        #expect(!HoldKey.fn.otherModifiers(in: .maskSecondaryFn))
        // Caps Lock being on must not stop dictation.
        #expect(!HoldKey.rightCommand.otherModifiers(in: right.union(.maskAlphaShift)))
    }
}
