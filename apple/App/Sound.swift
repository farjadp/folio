import AVFoundation
import FolioCore

/// The turn of a page and a quiet background. Both are made by calculation here, so there is no recording to license.
@MainActor
final class Sound {
    static let shared = Sound()

    /// Read on the audio thread, where nothing may wait. One writer, and a torn value is at worst one wrong sample.
    private final class State: @unchecked Sendable {
        var level: Float = 0
        var target: Float = 0
        var kind = Ambience.off
        var brown: Float = 0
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
    /// Two, so the end of one page is not cut off by the next.
    private let pages = [AVAudioPlayerNode(), AVAudioPlayerNode()]
    private var stereo: AVAudioFormat?
    private var turns: UInt64 = .random(in: 1 ... 1_000_000)

    /// Call once for a page that really turns. It lands after `seconds`.
    func turnPage(seconds: Double = 0.4, leftward: Bool = true) {
        guard Preferences.shared.pageSound else { return }
        #if DEBUG
        TurnProbe.shared.sounds += 1
        #endif
        guard start(), let stereo else { return }
        turns += 1
        let seed = turns, player = pages[Int(turns % 2)], level = Float(Preferences.shared.volume), rate = stereo.sampleRate
        Task.detached(priority: .userInitiated) {
            let sound = PaperSound.turn(seconds: seconds, rate: rate, seed: seed, leftward: leftward)
            await Self.shared.play(sound, on: player, level: level, format: stereo)
        }
    }

    private func play(_ sound: (left: [Float], right: [Float]), on player: AVAudioPlayerNode, level: Float, format: AVAudioFormat) {
        guard engine.isRunning, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.left.count)), let out = buffer.floatChannelData else { return }
        buffer.frameLength = buffer.frameCapacity
        for i in sound.left.indices {
            out[0][i] = sound.left[i]
            out[1][i] = sound.right[i]
        }
        player.volume = level
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        player.play()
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
        stereo = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)
        for player in pages {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: stereo)
        }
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
                out[i] = max(-1, min(1, sample))
            }
            return noErr
        }
    }
}
