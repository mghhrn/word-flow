import AVFAudio
import CoreAudio
import Foundation
import Synchronization

public protocol AudioRecording: Sendable {
    /// Turns the microphone on. `device` is a microphone's UID, or nil for the system's choice.
    func start(device: String?) async throws
    /// The audio up to now as 16 kHz mono, while the recording goes on.
    func soFar() async -> [Float]
    /// Turns the microphone off and returns the audio as 16 kHz mono.
    func stop() async -> [Float]
    /// Turns the microphone off and throws the audio away.
    func cancel() async
    /// The current voice level, 0...1.
    var level: Float { get }
    /// Whether sound is arriving. A Bluetooth microphone can take a while after `start`.
    var isHearing: Bool { get }
}

public enum RecorderError: Error { case noMicrophone, cannotStart }

/// Records from a Core Audio device into memory. The device runs only between `start` and `stop`.
public actor Recorder: AudioRecording {
    public static let sampleRate = 16_000.0

    private struct Segment { var samples: [Float]; var rate: Double }
    struct Capture {
        /// How long pure silence may last before it counts as a muted microphone instead of one waking up.
        /// A Bluetooth headset was seen to need about a second.
        static let patience = Duration.seconds(2)

        var samples: [Float] = []
        var level: Float = 0
        private var firstArrival: ContinuousClock.Instant?
        private var hasSound = false

        /// Real microphones always carry some noise, so exact zeros mean that one is still waking up.
        mutating func arrived(rms: Float, at now: ContinuousClock.Instant = .now) {
            firstArrival = firstArrival ?? now
            if rms > 0 { hasSound = true }
            level = Recorder.meter(rms: rms)
        }

        func isHearing(at now: ContinuousClock.Instant = .now) -> Bool {
            hasSound || firstArrival.map { now - $0 >= Self.patience } ?? false
        }
    }

    private let queue = DispatchSerialQueue(label: "Recorder", qos: .userInteractive)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// Audio arrives here from Core Audio's thread.
    private nonisolated let capture = Mutex(Capture())
    private let ioQueue = DispatchQueue(label: "Recorder IO", qos: .userInteractive)

    private var device: AudioDeviceID?
    private var ioProc: AudioDeviceIOProcID?
    private var rate = 0.0
    private var preferred: String?
    private var watch: AudioObjectPropertyListenerBlock?
    /// The parts of this recording: a new one begins when the microphone changes.
    private var segments: [Segment] = []

    public init() {}

    public nonisolated var level: Float { capture.withLock { $0.level } }
    public nonisolated var isHearing: Bool { capture.withLock { $0.isHearing() } }

    public func start(device uid: String?) throws {
        stopDevice()
        segments = []
        preferred = uid
        try startDevice()
    }

    public func soFar() -> [Float] {
        collect()
        return resampled()
    }

    public func stop() -> [Float] {
        stopDevice()
        defer { segments = [] }
        return resampled()
    }

    private func resampled() -> [Float] { segments.flatMap { Self.resample($0.samples, from: $0.rate) } }

    /// Moves what has arrived into the current segment, so Core Audio's thread never has to copy it.
    private func collect() {
        guard !segments.isEmpty else { return }
        let samples = capture.withLock { capture in
            defer { capture.samples = [] }
            return capture.samples
        }
        segments[segments.count - 1].samples += samples
    }

    public func cancel() {
        stopDevice()
        segments = []
    }

    // MARK: - Device

    private static let watched = [
        AudioDevices.address(kAudioDevicePropertyDeviceIsAlive),
        AudioDevices.address(kAudioDevicePropertyNominalSampleRate),
        AudioDevices.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput),
    ]

    private func startDevice() throws {
        guard let device = AudioDevices.input(preferring: preferred) else { throw RecorderError.noMicrophone }
        guard let format = AudioDevices.inputFormat(device), format.mSampleRate > 0,
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        else { throw RecorderError.cannotStart }

        capture.withLock { $0 = Capture() }
        var proc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, ioQueue) { [weak self] _, input, _, _, _ in
            self?.receive(input)
        }
        guard status == noErr, let proc else { throw RecorderError.cannotStart }
        guard AudioDeviceStart(device, proc) == noErr else {
            AudioDeviceDestroyIOProcID(device, proc)
            throw RecorderError.cannotStart
        }
        self.device = device
        ioProc = proc
        rate = format.mSampleRate
        segments.append(Segment(samples: [], rate: rate))

        let watch: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            Task { await self.deviceChanged(device) }
        }
        for var address in Self.watched { AudioObjectAddPropertyListenerBlock(device, &address, ioQueue, watch) }
        self.watch = watch
    }

    private func stopDevice() {
        guard let device, let ioProc else { return }
        if let watch {
            for var address in Self.watched { AudioObjectRemovePropertyListenerBlock(device, &address, ioQueue, watch) }
        }
        AudioDeviceStop(device, ioProc)
        AudioDeviceDestroyIOProcID(device, ioProc)
        self.device = nil
        self.ioProc = nil
        watch = nil
        collect()
        capture.withLock { $0 = Capture() }
    }

    /// The microphone was unplugged or changed format: keep what was heard and go on with whatever is available now.
    private func deviceChanged(_ changed: AudioDeviceID) {
        guard changed == device else { return }
        let unchanged = AudioDevices.isAlive(changed) && AudioDevices.inputFormat(changed)?.mSampleRate == rate
        if unchanged { return }
        stopDevice()
        try? startDevice()
    }

    private nonisolated func receive(_ input: UnsafePointer<AudioBufferList>) {
        let buffer = input.pointee.mBuffers
        guard let data = buffer.mData, buffer.mNumberChannels > 0 else { return }
        let channels = Int(buffer.mNumberChannels)
        let frames = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / channels
        let samples = data.assumingMemoryBound(to: Float.self)
        // Interfaces with many inputs carry the microphone on the first pair.
        let used = min(channels, 2)
        capture.withLock { capture in
            var energy: Float = 0
            capture.samples.reserveCapacity(capture.samples.count + frames)
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<used { sum += samples[frame * channels + channel] }
                let value = sum / Float(used)
                energy += value * value
                capture.samples.append(value)
            }
            capture.arrived(rms: (energy / Float(max(frames, 1))).squareRoot())
        }
    }

    /// Maps speech loudness, roughly -55 to -15 dBFS, to 0...1.
    static func meter(rms: Float) -> Float {
        min(max((20 * log10(max(rms, 1e-7)) + 55) / 40, 0), 1)
    }

    static func resample(_ samples: [Float], from rate: Double) -> [Float] {
        guard rate != sampleRate, !samples.isEmpty else { return samples }
        guard let source = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let target = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let converter = AVAudioConverter(from: source, to: target),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count)),
              let output = AVAudioPCMBuffer(
                pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(samples.count) * sampleRate / rate) + 1024)
        else { return [] }
        input.frameLength = input.frameCapacity
        samples.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        // The converter calls this block before `convert` returns, on this thread.
        nonisolated(unsafe) var remaining: AVAudioPCMBuffer? = input
        converter.convert(to: output, error: nil) { _, status in
            defer { remaining = nil }
            status.pointee = remaining == nil ? .endOfStream : .haveData
            return remaining
        }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }
}
