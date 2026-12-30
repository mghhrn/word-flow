import CoreGraphics
import Foundation

/// Watches the keyboard for the hold key with an event tap on its own thread, so a busy main thread never delays typing.
///
/// Everything mutable is only touched on that thread; `perform` is the way in.
public final class HotkeyMonitor: @unchecked Sendable {
    public enum Output: Sendable, Equatable {
        case action(HoldKeyMachine.Action)
        /// Some other key was pressed outside a hold: the user is typing.
        case typed
    }

    /// Marks keyboard events this app creates, so the tap ignores them.
    public static let ownEventMark: Int64 = 0x574F_5244

    public let outputs: AsyncStream<Output>
    private let send: AsyncStream<Output>.Continuation

    private var key: HoldKey
    private var machine = HoldKeyMachine()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var ticker: CFRunLoopTimer?
    private var reportTyping = false
    private var runLoop: CFRunLoop!

    public init(key: HoldKey) {
        self.key = key
        (outputs, send) = AsyncStream.makeStream()
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            runLoop = CFRunLoopGetCurrent()
            // A port with no traffic keeps the run loop alive while there is no tap.
            RunLoop.current.add(Port(), forMode: .default)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Hotkey"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    /// Creates the event tap. Reports false when Accessibility has not been granted.
    public func start() async -> Bool {
        await withCheckedContinuation { done in
            perform { done.resume(returning: self.installTap()) }
        }
    }

    /// Removes the tap. Needed at once when Accessibility is revoked: a dead tap can block typing.
    public func stop() {
        perform {
            self.feed(.interrupted)
            self.removeTap()
        }
    }

    public func setKey(_ key: HoldKey) {
        perform {
            self.feed(.interrupted)
            self.key = key
        }
    }

    /// Ends any hold without a transcription, for sleep and lock.
    public func interrupt() {
        perform { self.feed(.interrupted) }
    }

    /// Asks for one `.typed` output at the next ordinary key press.
    public func reportNextKey() {
        perform { self.reportTyping = true }
    }

    // MARK: - On the hotkey thread

    private func perform(_ work: @escaping @Sendable () -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, work)
        CFRunLoopWakeUp(runLoop)
    }

    private func installTap() -> Bool {
        if let tap, CGEvent.tapIsEnabled(tap: tap) { return true }
        removeTap()
        let types: [CGEventType] = [.flagsChanged, .keyDown, .keyUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        let callback: CGEventTapCallBack = { _, type, event, info in
            let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(info!).takeUnretainedValue()
            return monitor.receive(type, event) ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(runLoop, source, .defaultMode)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    private func removeTap() {
        if let source { CFRunLoopRemoveSource(runLoop, source, .defaultMode) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
    }

    /// Returns true to swallow the event.
    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            // Events may have been missed meanwhile.
            tick()
            return false
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.ownEventMark { return false }

        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if code == key.keyCode {
            if key.modifier != nil {
                guard type == .flagsChanged else { return false }
                feed(key.isDown(in: event.flags) ? .down(otherModifiers: key.otherModifiers(in: event.flags)) : .up)
                return false
            }
            if type == .keyUp { feed(.up) }
            if type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                feed(.down(otherModifiers: key.otherModifiers(in: event.flags)))
            }
            return true
        }

        guard type != .keyUp else { return false }
        if type == .keyDown, reportTyping {
            reportTyping = false
            send.yield(.typed)
        }
        let isEscape = type == .keyDown && code == 53
        let wasHolding = machine.isHolding
        feed(isEscape ? .escape : .otherKey)
        // Escape only cancels the dictation; it should not also close the window underneath.
        return isEscape && wasHolding
    }

    private func feed(_ event: HoldKeyMachine.Event) {
        let action = machine.handle(event, at: ProcessInfo.processInfo.systemUptime)
        updateTicker()
        if let action { send.yield(.action(action)) }
    }

    /// The timer runs only during a hold, so an idle app does no work.
    private func updateTicker() {
        if machine.isHolding, ticker == nil {
            ticker = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 0.25, 0.25, 0, 0) { [unowned self] _ in tick() }
            CFRunLoopAddTimer(runLoop, ticker, .defaultMode)
        } else if !machine.isHolding, let ticker {
            CFRunLoopTimerInvalidate(ticker)
            self.ticker = nil
        }
    }

    private func tick() {
        guard machine.isHolding else { return }
        let down = if let modifier = key.modifier {
            CGEventSource.flagsState(.combinedSessionState).contains(modifier)
        } else {
            CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(key.keyCode))
        }
        feed(.tick(stillDown: down))
    }
}
