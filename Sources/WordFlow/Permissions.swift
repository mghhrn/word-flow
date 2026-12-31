import AppKit
import AVFoundation
import Observation

/// The two permissions the app needs, and whether it has them right now.
@MainActor @Observable
final class Permissions {
    private(set) var microphone = false
    private(set) var accessibility = false
    var allGranted: Bool { microphone && accessibility }

    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var askedForAccessibility = false

    enum Page: String {
        case microphone = "Privacy_Microphone"
        case accessibility = "Privacy_Accessibility"
    }

    init() {
        read()
        // Sent when any app's Accessibility access changes, slightly before the new answer is available.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
                try? await Task.sleep(for: .milliseconds(400))
                self?.refresh()
            }
        }
    }

    func refresh() {
        let before = (microphone, accessibility)
        read()
        if before != (microphone, accessibility) { onChange() }
        // There is no notification for microphone access, so look regularly, but only while something is missing.
        if allGranted {
            polling?.cancel()
            polling = nil
        } else if polling == nil {
            polling = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(300))
                    self?.refresh()
                }
            }
        }
    }

    private func read() {
        #if DEBUG
        if isPretending { return }
        #endif
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibility = AXIsProcessTrusted()
    }

    #if DEBUG
    /// For screenshots.
    private var isPretending = false
    func pretend(granted: Bool) {
        isPretending = true
        polling?.cancel()
        (microphone, accessibility) = (granted, granted)
    }
    #endif

    func requestMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                refresh()
            }
        } else {
            open(.microphone)
        }
    }

    func requestAccessibility() {
        // The first request makes macOS list the app and show its own dialog, which leads to the right page.
        if !askedForAccessibility {
            askedForAccessibility = true
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            if !AXIsProcessTrustedWithOptions(options) { return }
        }
        open(.accessibility)
    }

    func open(_ page: Page) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page.rawValue)")!)
    }
}
