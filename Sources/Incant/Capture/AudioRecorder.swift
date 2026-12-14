import AVFoundation
import Foundation

/// Captures the microphone with AVAudioEngine and converts on the fly to the
/// exact format the speech analyzer wants: 16-bit little-endian PCM, 16 kHz,
/// mono.
///
/// Two ways to run. Cold, the default: the engine starts when you press the
/// key and stops when you let go, so the mic is only open while you hold it.
/// Starting the hardware costs about 0.2 seconds, more on the first press.
///
/// Standby: the engine keeps running between takes, and the last fraction of
/// a second is kept in a small rolling buffer that is thrown away as it ages.
/// A press then starts instantly, and the take even includes the moment just
/// before the press, so a first word said as the key goes down is not lost.
/// Nothing is kept beyond that buffer and nothing is written to disk.
final class AudioRecorder {

    enum RecorderError: LocalizedError {
        case noInputDevice
        case converterUnavailable
        case engineFailed(String)

        var errorDescription: String? {
            switch self {
            case .noInputDevice:
                return "No microphone is available. Check System Settings > Sound > Input."
            case .converterUnavailable:
                return "Could not set up audio conversion."
            case .engineFailed:
                // The technical detail goes to the debug log. On screen it
                // was a line of error codes too long for the panel to show.
                return "The microphone did not start. Try again."
            }
        }
    }

    static let sampleRate: Double = 16_000

    /// How much audio from before the press a standby take keeps.
    private static let preRollSeconds: Double = 0.4
    private static let preRollBytes = Int(preRollSeconds * sampleRate) * MemoryLayout<Int16>.size

    /// Fires on the main queue roughly 25 times a second with a 0...1 loudness,
    /// only while a take is being captured.
    var onLevel: ((Float) -> Void)?

    /// Fires about ten times a second with 100 ms of finished PCM, so it can go
    /// to the analyzer while you are still talking. Delivered on a background
    /// queue, never the audio thread.
    ///
    /// Set it with setChunkHandler, never directly, because it is read on
    /// streamQueue while the main thread is free to swap it.
    ///
    /// The handler must not call back into AudioRecorder. It already runs on
    /// streamQueue, and stop() waits on that queue, so reaching back in would
    /// deadlock with the key still held.
    private var onChunk: ((Data) -> Void)?

    func setChunkHandler(_ handler: ((Data) -> Void)?) {
        streamQueue.sync { onChunk = handler }
    }

    /// 100 ms at 16 kHz mono 16-bit.
    private static let streamChunkBytes = 3200

    // Built on first use, never at launch. Touching AVAudioEngine early can
    // raise an Objective-C exception that Swift cannot catch, which unwinds
    // straight out of applicationDidFinishLaunching and silently abandons the
    // rest of the launch sequence. That exact bug once left an earlier
    // version of this app with a dead hotkey, so nothing here runs during
    // launch.
    private lazy var engine = AVAudioEngine()
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: AudioRecorder.sampleRate,
        channels: 1,
        interleaved: true
    )

    private var converter: AVAudioConverter?

    /// Everything below up to `isRecording` is owned by streamQueue and
    /// touched nowhere else. On a fifteen minute take pcm grows past twenty
    /// megabytes, and appending to a buffer that size occasionally reallocates
    /// and copies the whole thing. Doing that on the audio render thread is
    /// how a long hold starts dropping audio, so all of it happens here.
    private let streamQueue = DispatchQueue(label: "com.artchemylabs.incant.stream", qos: .userInitiated)
    private var capturing = false
    private var streamBuffer = Data()
    private var pcm = Data()
    private var frameCount = 0
    private var heldFrames = 0
    private var preRoll = Data()
    private var lastLevelEmit: CFAbsoluteTime = 0

    // Main thread only.
    private(set) var isRecording = false
    private(set) var engineRunning = false
    private var configurationObserver: NSObjectProtocol?

    /// When true, stop() leaves the engine running so the next press is
    /// instant. Set by the controller from the mic readiness setting.
    var keepsEngineWarm = false

    // MARK: - Lifecycle

    func start() throws {
        guard !isRecording else { return }
        let wasWarm = engineRunning
        if !engineRunning { try startEngineReliably() }

        streamQueue.sync {
            // Whatever the rolling buffer holds is audio from just before the
            // press, or from the few milliseconds since a cold start. Either
            // way it is real, so the take starts with it.
            let seed = preRoll
            preRoll.removeAll(keepingCapacity: true)
            pcm = seed
            frameCount = seed.count / MemoryLayout<Int16>.size
            heldFrames = 0
            streamBuffer = seed
            capturing = true
        }

        isRecording = true
        DebugLog.write(wasWarm ? "recorder: warm start" : "recorder: cold start")
    }

    /// Stops capture and hands back everything recorded. `seconds` includes
    /// the pre-roll. `heldSeconds` is only the time the key was down, which is
    /// what the too short check has to use, or a stray tap would pass on the
    /// strength of the pre-roll alone.
    @discardableResult
    func stop() -> (pcm: Data, seconds: Double, heldSeconds: Double) {
        guard isRecording else { return (Data(), 0, 0) }
        isRecording = false

        let stayWarm = keepsEngineWarm
        if !stayWarm {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            engineRunning = false
            // Deliberately not clearing `converter` here. removeTap does not
            // promise that a tap block already running has returned, and
            // consume() both reads and writes this field on the audio thread.
            // start() replaces it before the next take, and consume() rebuilds
            // it whenever the input format changes anyway.
        }

        var data = Data()
        var frames = 0
        var held = 0

        // One block, not two. Between two separate blocks a tap callback still
        // in flight could append to the freshly reset buffer and push newer
        // audio to the analyzer ahead of the tail, garbling the last moment.
        streamQueue.sync {
            data = pcm
            frames = frameCount
            held = heldFrames
            let tail = streamBuffer

            capturing = false
            pcm = Data()
            streamBuffer = Data()
            frameCount = 0
            heldFrames = 0
            preRoll.removeAll(keepingCapacity: true)

            // Push whatever is left so the analyzer has the complete take
            // before it is told to finish.
            if !tail.isEmpty { onChunk?(tail) }
        }

        return (data, Double(frames) / AudioRecorder.sampleRate, Double(held) / AudioRecorder.sampleRate)
    }

    /// Opens the mic without capturing, for the ready modes. Safe to call
    /// repeatedly.
    func enterStandby() throws {
        guard !engineRunning else { return }
        try startEngineReliably()
        DebugLog.write("recorder: standing by")
    }

    /// Closes the mic if no take is running. The orange dot goes away.
    func leaveStandby() {
        guard engineRunning, !isRecording else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engineRunning = false
        streamQueue.sync { preRoll.removeAll(keepingCapacity: false) }
        DebugLog.write("recorder: mic closed")
    }

    // MARK: - Engine

    /// Starts the engine, and if that fails, throws the engine away, builds
    /// a new one, and tries once more.
    ///
    /// In a month of real use three cold starts in a row failed, across
    /// about two hours, with a perfectly normal hardware format, and each one
    /// cost a whole take. An engine that has sat closed can be left holding on to audio
    /// hardware that changed underneath it, and it does not recover by being
    /// asked again. A new engine starts from whatever the Mac has now.
    private func startEngineReliably() throws {
        do {
            try startEngine()
        } catch {
            DebugLog.write("recorder: start failed, building a new engine and trying once more")
            rebuildEngine()
            do {
                try startEngine()
                DebugLog.write("recorder: the new engine started")
            } catch {
                DebugLog.write("recorder: the new engine did not start either")
                throw error
            }
        }
    }

    /// Replaces the engine with a fresh one. Only ever called while the
    /// engine is stopped and its tap is off.
    private func rebuildEngine() {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        // The observer is tied to the old engine object, so it goes with it.
        // startEngine registers a new one for the new engine.
        configurationObserver = nil
        engine.stop()
        engine = AVAudioEngine()
        engineRunning = false
    }

    private func startEngine() throws {
        guard let target = targetFormat else { throw RecorderError.converterUnavailable }

        let input = engine.inputNode
        let hardwareFormat = input.outputFormat(forBus: 0)
        DebugLog.write("recorder: hardware format \(hardwareFormat.sampleRate) Hz, \(hardwareFormat.channelCount) ch")
        // The check that keeps installTap from raising: a format with no
        // channels or no sample rate is what throws the uncatchable exception.
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else {
            DebugLog.write("recorder: no usable input device")
            throw RecorderError.noInputDevice
        }

        converter = AVAudioConverter(from: hardwareFormat, to: target)
        guard converter != nil else { throw RecorderError.converterUnavailable }

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: hardwareFormat) { [weak self] buffer, _ in
            self?.consume(buffer, target: target)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            // Logged in full, because the code is the only clue to why. The
            // first three failures in the field left nothing behind at all.
            let failure = error as NSError
            let detail = "\(failure.domain) \(failure.code), \(failure.localizedDescription)"
            DebugLog.write("recorder: engine would not start: \(detail)")
            throw RecorderError.engineFailed(detail)
        }
        engineRunning = true
        DebugLog.write("recorder: engine started")

        if configurationObserver == nil {
            configurationObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: engine,
                queue: .main
            ) { [weak self] _ in
                self?.recoverFromDeviceChange()
            }
        }
    }

    /// Plugging in headphones, connecting AirPods, or picking another input
    /// stops the engine on the spot. Before this, a take that crossed a device
    /// change kept going in silence, and a warm mic quietly went cold. Restart
    /// on the new device and carry on. A take in progress keeps its audio.
    private func recoverFromDeviceChange() {
        guard engineRunning else { return }
        DebugLog.write("recorder: audio device changed, restarting the engine (recording=\(isRecording))")
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engineRunning = false
        do {
            try startEngine()
        } catch {
            DebugLog.write("recorder: could not restart after the device change, trying a new engine")
            rebuildEngine()
            do {
                try startEngine()
            } catch {
                DebugLog.write("recorder: the new engine did not start either")
            }
        }
    }

    // MARK: - Capture

    private func consume(_ buffer: AVAudioPCMBuffer, target: AVAudioFormat) {
        guard buffer.frameLength > 0 else { return }

        // The hardware can change format mid-session (headphones plugged in,
        // input device switched). Rebuild the converter when that happens.
        let active: AVAudioConverter
        if let existing = converter, existing.inputFormat == buffer.format {
            active = existing
        } else {
            guard let rebuilt = AVAudioConverter(from: buffer.format, to: target) else { return }
            converter = rebuilt
            active = rebuilt
        }

        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }

        var supplied = false
        var conversionError: NSError?
        let status = active.convert(to: output, error: &conversionError) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }

        guard status != .error,
              output.frameLength > 0,
              let samples = output.int16ChannelData
        else { return }

        let frames = Int(output.frameLength)
        let chunk = Data(bytes: UnsafeRawPointer(samples[0]), count: frames * MemoryLayout<Int16>.size)

        // Hand everything else to the serial queue. The audio thread keeps
        // only the conversion.
        streamQueue.async { [weak self] in
            self?.accumulate(chunk, frames: frames)
        }
    }

    /// Runs on streamQueue, never on the audio thread.
    private func accumulate(_ chunk: Data, frames: Int) {
        guard capturing else {
            // Standby. Keep only the last fraction of a second.
            preRoll.append(chunk)
            let excess = preRoll.count - AudioRecorder.preRollBytes
            if excess > 0 { preRoll.removeFirst(excess) }
            return
        }

        pcm.append(chunk)
        frameCount += frames
        heldFrames += frames
        streamBuffer.append(chunk)
        emitLevel(from: chunk)

        guard streamBuffer.count >= AudioRecorder.streamChunkBytes else { return }
        let ready = streamBuffer
        streamBuffer.removeAll(keepingCapacity: true)
        onChunk?(ready)
    }

    private func emitLevel(from chunk: Data) {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastLevelEmit > 0.04 else { return }
        lastLevelEmit = now

        let rms: Double = chunk.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            guard !samples.isEmpty else { return 0 }
            var sum: Double = 0
            for value in samples {
                let normalized = Double(value) / 32768.0
                sum += normalized * normalized
            }
            return (sum / Double(samples.count)).squareRoot()
        }

        // Map roughly -55 dBFS ... 0 dBFS onto 0 ... 1 so quiet speech still
        // moves the bars.
        let decibels = 20 * log10(max(rms, 0.0000001))
        let normalized = Float(max(0, min(1, (decibels + 55) / 55)))

        DispatchQueue.main.async { [weak self] in
            self?.onLevel?(normalized)
        }
    }
}
