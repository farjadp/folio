import AVFoundation

/// The turn of a page and a quiet background. Both are made by calculation here, so there is no recording to license.
@MainActor
final class Sound {
    static let shared = Sound()

    /// Read on the audio thread, where nothing may wait. One writer, and a torn value is at worst one wrong sample.
    private final class State: @unchecked Sendable {
        var level: Float = 0
        var target: Float = 0
        var kind = Ambience.off
        /// Samples since the page began to turn.
        var turn = Int.max
        var turnLevel: Float = 0
        var brown: Float = 0
        var smooth: Float = 0
        var seed: UInt32 = 0x9E37_79B9
        func noise() -> Float {
            seed ^= seed << 13
            seed ^= seed >> 17
            seed ^= seed << 5
            return Float(seed) / Float(UInt32.max) * 2 - 1
        }
    }

    private let engine = AVAudioEngine()
    private let state = State()
    private var isBuilt = false
    private var reading = false

    func turnPage() {
        guard Preferences.shared.pageSound, start() else { return }
        state.turnLevel = Float(Preferences.shared.volume)
        state.turn = 0
    }

    /// The background plays only while a book is open.
    func setReading(_ now: Bool) {
        reading = now
        update()
    }

    func update() {
        let wanted = reading ? Preferences.shared.ambience : .off
        if wanted == .off {
            state.target = 0
            guard isBuilt, engine.isRunning, !Preferences.shared.pageSound || !reading else { return }
            engine.pause()
            state.level = 0
            return
        }
        state.kind = wanted
        state.target = Float(Preferences.shared.volume) * 0.5
        _ = start()
    }

    private func start() -> Bool {
        if !isBuilt { build() }
        guard !engine.isRunning else { return true }
        // Ambient: obeys the silent switch and plays along with the reader's own music.
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        try? engine.start()
        return engine.isRunning
    }

    private func build() {
        isBuilt = true
        let rate = max(engine.outputNode.outputFormat(forBus: 0).sampleRate, 8000)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return }
        let source = Self.source(state, format: format, rate: Float(rate))
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
    }

    private nonisolated static func source(_ s: State, format: AVAudioFormat, rate: Float) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frames, buffers in
            guard let out = UnsafeMutableAudioBufferListPointer(buffers).first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            for i in 0 ..< Int(frames) {
                let white = s.noise()
                // Slow change of level, so nothing clicks.
                s.level += (s.target - s.level) * 0.0001
                s.brown = (s.brown + 0.02 * white) / 1.02
                var sample = s.kind == .brown ? s.brown * 3.5 : s.brown * 1.2 + white * 0.07
                if s.kind == .rain, abs(white) > 0.9997 { sample += white * 0.25 }
                sample *= s.level
                if s.turn < Int(rate * 0.32) {
                    let t = Float(s.turn) / (rate * 0.32)
                    s.smooth += (white - s.smooth) * (0.15 + 0.35 * t)
                    sample += s.smooth * sin(.pi * t) * sin(.pi * t) * 0.5 * s.turnLevel
                    s.turn += 1
                }
                out[i] = max(-1, min(1, sample))
            }
            return noErr
        }
    }
}
