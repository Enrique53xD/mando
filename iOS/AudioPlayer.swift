import AVFoundation

/// Plays the Mac's sound. Keeps little audio queued (at most ~0.2 s)
/// so it doesn't drift out of sync with the picture.
final class AudioPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: WireAudio.sampleRate,
                                       channels: AVAudioChannelCount(WireAudio.channels))!
    private let lock = NSLock()
    private var queuedFrames = 0
    private var running = false
    private var generation = 0

    private let maxQueued = Int(WireAudio.sampleRate * 0.2)
    /// Cushion of silence at the start or after a gap, so small network delays don't cause clicks.
    private let cushion = AVAudioFrameCount(WireAudio.sampleRate * 0.04)

    init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    // start/stop are called on the main thread. The lock only protects the counters and is NEVER
    // held while stopping the engine: node.stop() fires the pending buffers' callbacks,
    // which take the lock, and holding it there deadlocked the app.

    func start() {
        guard !lock.withLock({ running }) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        do { try engine.start() } catch { return }
        node.play()
        lock.withLock {
            running = true
            queuedFrames = 0
        }
    }

    func stop() {
        let wasRunning = lock.withLock {
            let r = running
            running = false
            queuedFrames = 0
            generation += 1  // callbacks from old buffers no longer count
            return r
        }
        guard wasRunning else { return }
        node.stop()
        engine.stop()
    }

    /// Receives interleaved stereo Int16 PCM (network queue).
    func play(_ data: Data) {
        let frames = data.count / (2 * WireAudio.channels)
        guard frames > 0 else { return }
        let (ok, empty) = lock.withLock { (running && queuedFrames < maxQueued, queuedFrames == 0) }
        guard ok, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let ch = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        data.withUnsafeBytes { raw in
            for i in 0..<frames {
                for c in 0..<WireAudio.channels {
                    let s = raw.loadUnaligned(fromByteOffset: (i * WireAudio.channels + c) * 2, as: Int16.self)
                    ch[c][i] = Float(Int16(littleEndian: s)) / 32768
                }
            }
        }
        if empty, let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cushion) {
            silence.frameLength = cushion  // AVAudioPCMBuffer starts zeroed
            schedule(silence)
        }
        schedule(buffer)
    }

    private func schedule(_ buffer: AVAudioPCMBuffer) {
        let n = Int(buffer.frameLength)
        let gen: Int? = lock.withLock {
            guard running else { return nil }
            queuedFrames += n
            return generation
        }
        guard let gen else { return }
        node.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            self.lock.withLock { if self.generation == gen { self.queuedFrames -= n } }
        }
    }
}
