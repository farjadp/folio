import AVFoundation
import FolioCore
import SwiftUI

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

    /// Made again whenever the system stopped it. Players that were cut off once stay silent, even when the engine runs again.
    private var engine: AVAudioEngine?
    private let state = State()
    private var reading = false
    private var isInterrupted = false
    /// Two, so the end of one page is not cut off by the next.
    private var pages: [AVAudioPlayerNode] = []
    private var stereo: AVAudioFormat?
    private var turns: UInt64 = .random(in: 1 ... 1_000_000)

    private init() {
        let center = NotificationCenter.default
        _ = center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let kind = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            MainActor.assumeIsolated { Self.shared.restart(interrupted: kind == .began) }
        }
        // Headphones came or went, or the audio service of the system started again.
        for name in [Notification.Name.AVAudioEngineConfigurationChange, AVAudioSession.mediaServicesWereResetNotification] {
            _ = center.addObserver(forName: name, object: nil, queue: .main) { note in
                let from = (note.object as? AVAudioEngine).map(ObjectIdentifier.init)
                MainActor.assumeIsolated {
                    // An engine that is already replaced has nothing more to say.
                    if from == nil || from == Self.shared.engine.map(ObjectIdentifier.init) { Self.shared.restart(interrupted: Self.shared.isInterrupted) }
                }
            }
        }
    }

    private func restart(interrupted: Bool) {
        isInterrupted = interrupted
        stop()
        if !interrupted { update() }
    }

    /// Call once for a page that really turns. It lands after `seconds`.
    func turnPage(seconds: Double = 0.4, leftward: Bool = true) {
        guard Preferences.shared.pageSound else { return }
        play(seconds: seconds, leftward: leftward)
    }

    /// One page for the settings, also when page sound is off. False when this iPad would not start the sound.
    func playSample() -> Bool { play(seconds: 0.5, leftward: true) }

    /// Zero when the volume buttons are all the way down. The system does not tell apps about silent mode.
    var deviceVolume: Float { AVAudioSession.sharedInstance().outputVolume }

    @discardableResult private func play(seconds: Double, leftward: Bool) -> Bool {
        #if DEBUG
        TurnProbe.shared.sounds += 1
        SoundProbe.shared.reset()
        #endif
        guard start(), let stereo, let engine else { return false }
        turns += 1
        let seed = turns, player = pages[Int(turns % 2)], level = Float(PaperSound.level(volume: Preferences.shared.volume)), rate = stereo.sampleRate
        Task.detached(priority: .userInitiated) {
            let sound = PaperSound.turn(seconds: seconds, rate: rate, seed: seed, leftward: leftward)
            await Self.shared.play(sound, in: engine, on: player, level: level, format: stereo)
        }
        return true
    }

    private func play(_ sound: (left: [Float], right: [Float]), in engine: AVAudioEngine, on player: AVAudioPlayerNode, level: Float, format: AVAudioFormat) {
        guard engine === self.engine, engine.isRunning, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.left.count)), let out = buffer.floatChannelData else { return }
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
        state.kind = wanted
        state.target = wanted == .off ? 0 : Float(Preferences.shared.volume) * 0.5
        if wanted != .off { _ = start() } else if !reading { stop() }
    }

    private func stop() {
        engine?.stop()
        engine = nil
        pages = []
        state.level = 0
    }

    private func start() -> Bool {
        #if DEBUG
        // Tests count the pages that sound. Only the tests about sound need the engine, and `mute` keeps those silent too.
        if ProcessInfo.processInfo.environment["FOLIO_TEST_LIBRARY"] != nil, !SoundProbe.isOn { return false }
        #endif
        if engine?.isRunning == true { return true }
        stop()
        do {
            // Ambient: obeys silent mode and plays along with the reader's own music.
            try AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
            try AVAudioSession.sharedInstance().setActive(true)
            let engine = AVAudioEngine()
            guard build(engine) else { return false }
            try engine.start()
            self.engine = engine
            isInterrupted = false
            return true
        } catch {
            // During a call the system says no. The next page tries again.
            stop()
            return false
        }
    }

    private func build(_ engine: AVAudioEngine) -> Bool {
        let rate = max(engine.outputNode.outputFormat(forBus: 0).sampleRate, 8000)
        guard let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1), let stereo = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return false }
        let source = Self.source(state, format: mono, rate: Float(rate))
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: mono)
        self.stereo = stereo
        pages = [AVAudioPlayerNode(), AVAudioPlayerNode()]
        for player in pages {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: stereo)
        }
        #if DEBUG
        SoundProbe.shared.listen(to: engine)
        if ProcessInfo.processInfo.environment["FOLIO_TEST_LIBRARY"] != nil { Self.mute(engine) }
        #endif
        return true
    }

    #if DEBUG
    /// Nobody hears a test. The probe listens at the main mixer, before this last mixer that lets nothing through.
    private static func mute(_ engine: AVAudioEngine) {
        let last = AVAudioMixerNode()
        engine.attach(last)
        last.outputVolume = 0
        engine.disconnectNodeOutput(engine.mainMixerNode)
        engine.connect(engine.mainMixerNode, to: last, format: nil)
        engine.connect(last, to: engine.outputNode, format: nil)
    }

    enum Event { case interruption, route, mediaReset }
    func imitate(_ event: Event) {
        let center = NotificationCenter.default, session = AVAudioSession.sharedInstance()
        switch event {
        case .interruption:
            engine?.stop()
            center.post(name: AVAudioSession.interruptionNotification, object: session, userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
            center.post(name: AVAudioSession.interruptionNotification, object: session, userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue, AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue])
        case .route:
            engine?.stop()
            center.post(name: .AVAudioEngineConfigurationChange, object: engine)
        case .mediaReset:
            engine?.stop()
            center.post(name: AVAudioSession.mediaServicesWereResetNotification, object: session)
        }
    }
    #endif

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

#if DEBUG
/// What really comes out of the mixer, for the tests: asking for a sound is not the same as hearing one.
final class SoundProbe: @unchecked Sendable {
    static let shared = SoundProbe()
    static var isOn: Bool { ProcessInfo.processInfo.environment["FOLIO_TEST_SOUND"] != nil }

    private let lock = NSLock()
    private var peak: Float = 0
    private var loudest: Float = 0
    private var clipped = 0

    func reset() { lock.withLock { (peak, loudest, clipped) = (0, 0, 0) } }

    func listen(to engine: AVAudioEngine) {
        guard Self.isOn else { return }
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 2400, format: nil) { [self] buffer, _ in
            guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return }
            var top: Float = 0, sum: Float = 0, over = 0
            for channel in 0 ..< Int(buffer.format.channelCount) {
                for i in 0 ..< Int(buffer.frameLength) {
                    let x = abs(data[channel][i])
                    top = max(top, x)
                    sum += x * x
                    if x > 1 { over += 1 }
                }
            }
            lock.withLock {
                peak = max(peak, top)
                loudest = max(loudest, (sum / Float(buffer.frameLength)).squareRoot())
                clipped += over
            }
        }
    }

    /// Peak and loudest moment in dBFS since the last sound was asked for, and samples over full scale.
    var report: String {
        func db(_ x: Float) -> Int { x > 0.00001 ? Int((20 * log10(x)).rounded()) : -100 }
        return lock.withLock { "\(db(peak)) \(db(loudest)) \(clipped)" }
    }
}

/// Buttons for the tests: they do to the engine what the system does to it.
struct SoundProbeView: View {
    @State private var events = 0

    var body: some View {
        HStack(spacing: 0) {
            TimelineView(.periodic(from: .now, by: 0.2)) { _ in Text(verbatim: AVAudioSession.sharedInstance().currentRoute.outputs.isEmpty ? "no output" : SoundProbe.shared.report).accessibilityIdentifier("heard") }
            button("probe interrupt") { Sound.shared.imitate(.interruption) }
            button("probe route") { Sound.shared.imitate(.route) }
            button("probe reset") { Sound.shared.imitate(.mediaReset) }
            button("probe clear") { SoundProbe.shared.reset() }
            Text(verbatim: "\(events)").accessibilityIdentifier("events")
        }
        .font(.system(size: 9))
    }

    private func button(_ name: String, _ action: @escaping () -> Void) -> some View {
        Button { action(); events += 1 } label: { Text(verbatim: name).padding(6) }.accessibilityIdentifier(name)
    }
}
#endif
