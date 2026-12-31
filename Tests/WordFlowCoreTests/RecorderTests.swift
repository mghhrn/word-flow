import Foundation
import Testing
@testable import WordFlowCore

struct RecorderTests {
    @Test(arguments: [44_100.0, 48_000, 24_000, 16_000, 96_000])
    func resamplingKeepsLengthAndPitch(_ rate: Double) {
        let tone = (0..<Int(rate)).map { Float(sin(2 * .pi * 440 * Double($0) / rate)) * 0.5 }
        let result = Recorder.resample(tone, from: rate)
        #expect(abs(result.count - 16_000) < 40)
        let crossings = zip(result, result.dropFirst()).count { $0 < 0 && $1 >= 0 }
        #expect(abs(crossings - 440) <= 2)
        #expect(abs((result.max() ?? 0) - 0.5) < 0.03)
    }

    @Test func meterFollowsLoudness() {
        #expect(Recorder.meter(rms: 0) == 0)
        #expect(Recorder.meter(rms: 1) == 1)
        #expect(Recorder.meter(rms: 0.01) < Recorder.meter(rms: 0.05))
    }

    @Test func hearsOnlyOnceSoundArrives() {
        let start = ContinuousClock.now
        var capture = Recorder.Capture()
        #expect(!capture.isHearing(at: start + .seconds(5)))  // nothing arrived at all
        capture.arrived(rms: 0, at: start)
        #expect(!capture.isHearing(at: start + .milliseconds(1500)))  // still waking up
        #expect(capture.isHearing(at: start + .seconds(2)))  // muted: don't wait for ever
        capture.arrived(rms: 0.0001, at: start + .milliseconds(510))
        #expect(capture.isHearing(at: start + .milliseconds(510)))
    }
}
