import AppKit
import Observation
import SwiftUI
import WordFlowCore

@MainActor @Observable
final class IndicatorModel {
    enum Content: Equatable { case hidden, recording, processing, message(String) }

    var content = Content.hidden
    var languageCode: String?
    /// Recent voice levels, newest first.
    var levels = [Float](repeating: 0, count: 5)
}

/// The small capsule near the bottom of the screen.
struct IndicatorView: View {
    let model: IndicatorModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if model.content != .hidden {
                HStack(spacing: 10) {
                    switch model.content {
                    case .message(let text):
                        Text(text).font(.callout)
                    default:
                        VoiceBars(levels: model.levels, processing: model.content == .processing)
                        if let code = model.languageCode {
                            Text(code).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .frame(minWidth: 72, minHeight: 34)
                .glassEffect(.regular, in: .capsule)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.content)
        .accessibilityHidden(true)  // Messages are announced instead.
    }
}

/// Thin bars that rise with the voice from the middle outwards, and rest as dots while the text is worked out.
private struct VoiceBars: View {
    let levels: [Float]
    let processing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false

    var body: some View {
        HStack(spacing: 3) {
            ForEach(-4...4, id: \.self) { position in
                Capsule()
                    // Not .primary: on glass that is a faint tint for shapes, although it is solid for text.
                    .fill(Color(nsColor: .labelColor).opacity(processing && dimmed ? 0.35 : 1))
                    .frame(width: 2.5, height: height(at: abs(position)))
            }
        }
        .frame(height: 20)
        .animation(reduceMotion ? nil : .linear(duration: 0.08), value: levels)
        .onChange(of: processing, initial: true) {
            guard processing, !reduceMotion else { return dimmed = false }
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { dimmed = true }
        }
    }

    private func height(at distance: Int) -> CGFloat {
        guard !processing else { return 3.5 }
        return 2.5 + CGFloat(levels[distance]) * 17.5 * (1 - CGFloat(distance) * 0.13)
    }
}

/// Shows the capsule in a panel that never takes focus, never blocks a click and floats over every Space.
@MainActor
final class Indicator {
    let model = IndicatorModel()
    private let panel: NSPanel
    private let level: @MainActor () -> Float
    private var sampling: Task<Void, Never>?
    private var hiding: Task<Void, Never>?
    private var messageUntil: ContinuousClock.Instant?
    private var phase = DictationController.Phase.idle

    #if DEBUG
    var panelForScreenshots: NSPanel { panel }
    #endif

    init(level: @escaping @MainActor () -> Float) {
        self.level = level
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 72),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        panel.setAccessibilityElement(false)
        panel.contentView = NSHostingView(rootView: IndicatorView(model: model))
    }

    func show(_ phase: DictationController.Phase, languageCode: String?) {
        self.phase = phase
        if phase == .recording {
            messageUntil = nil
            model.languageCode = languageCode
        }
        sampling?.cancel()
        if phase == .recording { sampling = Task { [weak self] in await self?.sample() } }
        update()
    }

    func show(message: String) {
        messageUntil = .now + .seconds(2.5)
        update(message: message)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    private func update(message: String? = nil) {
        hiding?.cancel()
        if phase == .recording {
            present(.recording)
        } else if let message {
            present(.message(message))
            hide(after: .seconds(2.5))
        } else if let messageUntil, messageUntil > .now {
            hide(after: messageUntil - .now)
        } else if phase == .processing {
            present(.processing)
        } else {
            hide(after: .zero)
        }
    }

    private func present(_ content: IndicatorModel.Content) {
        if !panel.isVisible || content == .recording { place() }
        panel.orderFrontRegardless()
        model.content = content
    }

    private func hide(after delay: Duration) {
        hiding = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            messageUntil = nil
            if phase == .processing { return present(.processing) }
            model.content = .hidden
            try? await Task.sleep(for: .milliseconds(300))  // the fade
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }

    /// Bottom centre of the screen in use, above the Dock.
    private func place() {
        guard let screen = NSScreen.main else { return }
        let area = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: screen.frame.midX - panel.frame.width / 2, y: area.minY + 8))
    }

    private func sample() async {
        model.levels = model.levels.map { _ in 0 }
        while !Task.isCancelled {
            model.levels = [level()] + model.levels.dropLast()
            try? await Task.sleep(for: .milliseconds(40))
        }
    }
}
