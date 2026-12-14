import AVFoundation
import Foundation
import Speech

/// On device transcription through Apple's Speech framework.
///
/// Nothing leaves the Mac and nothing is billed. The model lives in the OS, so
/// there is no key to paste, no quota to run out of, and dictation keeps
/// working on a plane. The first use of a language downloads its model once.
///
/// Open, send chunks while the key is held, finish. The whole app targets
/// macOS 26, so there is no availability dance and no second engine to fall
/// back to; the analyzer either works or the take reports why it did not.
final class AppleTranscriber {

    enum TranscriberError: LocalizedError {
        case unavailable
        case noModel(String)
        case notReady
        /// The model ran and finished, and no words came out of it. Silence,
        /// a cough, a press with nothing said. Not a failure.
        case nothingHeard
        /// The model was still loading, or still downloading, when the take
        /// ended.
        case stillPreparing
        case failed(String)

        var isNothingHeard: Bool {
            if case .nothingHeard = self { return true }
            return false
        }

        var errorDescription: String? {
            switch self {
            case .unavailable:
                return "Apple's speech model is not available on this Mac."
            case .noModel(let language):
                return "macOS has no on device speech model for \(language)."
            case .notReady:
                return "Apple's speech model did not finish starting."
            case .nothingHeard:
                return "Incant did not catch any words."
            case .stillPreparing:
                return "The speech model is not ready yet. If this is your first dictation in this language, macOS is still downloading it. Try again in a minute."
            case .failed(let detail):
                return "Apple's speech model failed. \(detail)"
            }
        }
    }

    /// Everything heard so far, settled text plus the part still changing,
    /// delivered on the main queue each time it moves. Set it before `open`.
    var onPartial: ((String) -> Void)?

    /// What the recorder hands us: 16 kHz mono 16-bit, interleaved.
    private static let sourceFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 16_000,
        channels: 1,
        interleaved: true
    )

    private let lock = NSLock()
    private var committed: [String] = []
    private var volatileText = ""
    private var failure: String?
    private var opened = false
    private var ready = false
    private var finishing = false
    private var brokeMidTake = false
    private var pending: [Data] = []

    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var converter: AVAudioConverter?
    private var analyzerFormat: AVAudioFormat?
    private var setupTask: Task<Void, Never>?
    private var resultsTask: Task<Void, Never>?

    var didBreakMidTake: Bool {
        lock.lock()
        defer { lock.unlock() }
        return brokeMidTake
    }

    static var isSupported: Bool { SpeechTranscriber.isAvailable }

    /// How long a finished take waits for a model that is still loading.
    /// Loading has measured under a quarter of a second, so this only runs
    /// out when something much slower, a download, is going on.
    private static let setupPatience: TimeInterval = 8

    /// One language the speech model can transcribe, for the Settings menu.
    struct LanguageChoice: Identifiable, Hashable {
        let id: String
        let name: String
    }

    /// Every language this Mac's speech model supports, named in the Mac's
    /// own language and sorted by that name.
    static func languageChoices() async -> [LanguageChoice] {
        let locales = await SpeechTranscriber.supportedLocales
        var seen = Set<String>()
        var choices: [LanguageChoice] = []
        for locale in locales {
            let id = locale.identifier
            guard seen.insert(id).inserted else { continue }
            let name = Locale.current.localizedString(forIdentifier: id) ?? id
            choices.append(LanguageChoice(id: id, name: name))
        }
        return choices.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Opening

    /// Starts asynchronously so the key press is never blocked. Audio that
    /// arrives before the model is ready is held and flushed in order, which
    /// is why the first word of a take is not lost on a cold start.
    /// `hints` are personal dictionary words, passed to the analyzer as
    /// contextual strings so recognition leans toward them.
    func open(languageCode: String, hints: [String] = []) {
        lock.lock()
        opened = true
        lock.unlock()

        setupTask = Task { [weak self] in
            await self?.setUp(languageCode: languageCode, hints: hints)
        }
    }

    private func setUp(languageCode: String, hints: [String]) async {
        guard SpeechTranscriber.isAvailable else {
            recordFailure("the Speech framework reports no transcriber on this Mac")
            return
        }

        let requested = languageCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let desired = requested.isEmpty ? Locale.current : Locale(identifier: requested)

        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: desired) else {
            recordFailure("no on device model covers \(desired.identifier)")
            return
        }

        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)

        // The model ships with the OS but each language is fetched on first
        // use. This is the one moment the engine touches the network.
        do {
            // Hoisted out of the if-let on purpose. `if let x = try await f()`
            // is valid Swift but trips the tree-sitter grammar the pre-build
            // check uses, and a checker that reports false errors is worse than
            // no checker at all.
            let request = try await AssetInventory.assetInstallationRequest(supporting: [module])
            if let request {
                DebugLog.write("apple: downloading the \(locale.identifier) speech model")
                try await request.downloadAndInstall()
            }
        } catch {
            recordFailure("could not install the speech model: \(error.localizedDescription)")
            return
        }

        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        let (stream, feed) = AsyncStream<AnalyzerInput>.makeStream()
        let engine = SpeechAnalyzer(modules: [module])

        // A hint, not a guarantee. The dictionary's replacement pass after
        // transcription is what makes the spelling dependable, so a failure
        // here is logged and otherwise ignored.
        if !hints.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = hints
            do {
                try await engine.setContext(context)
                DebugLog.write("apple: \(hints.count) dictionary words passed as hints")
            } catch {
                DebugLog.write("apple: the analyzer would not take dictionary hints: \(error.localizedDescription)")
            }
        }

        let reader = Task { [weak self] in
            do {
                for try await result in module.results {
                    self?.absorb(result)
                }
            } catch {
                self?.recordFailure(error.localizedDescription)
            }
        }

        do {
            try await engine.start(inputSequence: stream)
        } catch {
            reader.cancel()
            feed.finish()
            recordFailure("could not start the analyzer: \(error.localizedDescription)")
            return
        }

        var audioConverter: AVAudioConverter?
        if let format, let source = AppleTranscriber.sourceFormat, format != source {
            audioConverter = AVAudioConverter(from: source, to: format)
        }

        lock.lock()
        transcriber = module
        analyzer = engine
        continuation = feed
        analyzerFormat = format
        converter = audioConverter
        resultsTask = reader
        ready = true
        let backlog = pending
        pending = []
        lock.unlock()

        DebugLog.write("apple: ready on \(locale.identifier), \(backlog.count) chunks buffered")
        for chunk in backlog { emit(chunk) }
    }

    // MARK: - Sending

    func send(_ pcm: Data) {
        lock.lock()
        guard opened, !finishing else { lock.unlock(); return }
        if !ready {
            pending.append(pcm)
            lock.unlock()
            return
        }
        lock.unlock()

        emit(pcm)
    }

    private func emit(_ pcm: Data) {
        guard let buffer = makeBuffer(from: pcm) else { return }

        lock.lock()
        let feed = continuation
        let target = analyzerFormat
        let conv = converter
        lock.unlock()

        guard let feed else { return }

        let outbound: AVAudioPCMBuffer
        if let target, target != buffer.format {
            guard let conv, let converted = convert(buffer, with: conv, to: target) else { return }
            outbound = converted
        } else {
            outbound = buffer
        }

        feed.yield(AnalyzerInput(buffer: outbound))
    }

    /// Wraps our raw bytes back into the buffer type the analyzer wants.
    private func makeBuffer(from pcm: Data) -> AVAudioPCMBuffer? {
        guard let source = AppleTranscriber.sourceFormat else { return nil }
        let frames = pcm.count / MemoryLayout<Int16>.size
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(frames)),
              let channel = buffer.int16ChannelData
        else { return nil }

        buffer.frameLength = AVAudioFrameCount(frames)
        pcm.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            channel[0].update(from: base.assumingMemoryBound(to: Int16.self), count: frames)
        }
        return buffer
    }

    private func convert(
        _ buffer: AVAudioPCMBuffer,
        with converter: AVAudioConverter,
        to target: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }

        var supplied = false
        var conversionError: NSError?
        let status = converter.convert(to: out, error: &conversionError) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }

        guard status != .error, out.frameLength > 0 else { return nil }
        return out
    }

    // MARK: - Receiving

    private func absorb(_ result: SpeechTranscriber.Result) {
        let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)

        lock.lock()
        if result.isFinal {
            if !text.isEmpty { committed.append(text) }
            volatileText = ""
        } else {
            volatileText = text
        }
        let settled = committed.joined(separator: " ")
        let live = volatileText
        lock.unlock()

        let soFar = AppleTranscriber.merge(committed: settled, partial: live)
        let report = onPartial
        DispatchQueue.main.async { report?(soFar) }
    }

    private func recordFailure(_ detail: String) {
        lock.lock()
        if failure == nil { failure = detail }
        if !finishing { brokeMidTake = true }
        lock.unlock()
        DebugLog.write("apple: \(detail)")
    }

    // MARK: - Finishing

    /// Unlike the websocket engine there is no settling to guess at.
    /// finalizeAndFinishThroughEndOfInput processes everything we fed it and
    /// then ends the results sequence, so waiting for the reader to drain is
    /// an exact answer rather than a heuristic.
    func finish(timeout: TimeInterval) async throws -> String {
        lock.lock()
        finishing = true
        let setup = setupTask
        lock.unlock()

        // A very short take can end before the model finished loading, so
        // give it a moment. Only a moment: the first use of a language makes
        // macOS download its model, and waiting on that with no limit left
        // the take sitting on "Transcribing" for the length of a download.
        if let setup {
            let loaded = await AppleTranscriber.completes(within: AppleTranscriber.setupPatience) {
                _ = await setup.value
            }
            if !loaded {
                DebugLog.write("apple: the model was not ready \(Int(AppleTranscriber.setupPatience))s after the take ended")
                throw TranscriberError.stillPreparing
            }
        }

        lock.lock()
        let feed = continuation
        let engine = analyzer
        let reader = resultsTask
        let hadFailure = failure
        let wasReady = ready
        lock.unlock()

        guard wasReady, let engine else {
            if let hadFailure { throw TranscriberError.failed(hadFailure) }
            throw TranscriberError.notReady
        }

        feed?.finish()

        // One real deadline over both steps. The old code had no limit on the
        // finalize call at all, and its limit on draining the results was a
        // task group, which quietly waits for every child before it returns,
        // so it was not a limit either. It never stalled in the field, but
        // had the analyzer ever hung here, the whole app would have sat on
        // "Transcribing" until it was relaunched. Now the wait is abandoned
        // at the deadline and whatever text has arrived is used.
        let drained = await AppleTranscriber.completes(within: max(timeout, 0.5)) {
            try? await engine.finalizeAndFinishThroughEndOfInput()
            _ = await reader?.value
        }
        if !drained {
            reader?.cancel()
            Task { await engine.cancelAndFinishNow() }
        }

        lock.lock()
        let settled = committed.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let live = volatileText.trimmingCharacters(in: .whitespacesAndNewlines)
        let error = failure
        lock.unlock()

        if !drained {
            DebugLog.write("apple: hit the \(Int(timeout))s deadline with \(settled.count) chars")
        }

        // An uncommitted volatile result is still real text.
        let merged = AppleTranscriber.merge(committed: settled, partial: live)
        if !merged.isEmpty { return merged }
        if let error { throw TranscriberError.failed(error) }
        // The model was up and ran to the end. It simply heard no words,
        // which used to be reported as the model failing to start.
        throw TranscriberError.nothingHeard
    }

    /// Runs `work` and says whether it finished inside `seconds`. When it
    /// does not, this returns anyway and leaves the work behind.
    private static func completes(
        within seconds: TimeInterval,
        _ work: @escaping @Sendable () async -> Void
    ) async -> Bool {
        let gate = FirstCaller()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let deadline = Task {
                do {
                    try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                } catch {
                    // Cancelled because the work finished first.
                    return
                }
                if gate.claim() { continuation.resume(returning: false) }
            }
            Task {
                await work()
                deadline.cancel()
                if gate.claim() { continuation.resume(returning: true) }
            }
        }
    }

    /// Lets exactly one of two racing tasks answer.
    private final class FirstCaller: @unchecked Sendable {
        private let lock = NSLock()
        private var claimed = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if claimed { return false }
            claimed = true
            return true
        }
    }

    static func merge(committed: String, partial: String) -> String {
        guard !partial.isEmpty else { return committed }
        guard !committed.isEmpty else { return partial }
        if committed.hasSuffix(partial) { return committed }
        return committed + " " + partial
    }

    func cancel() {
        lock.lock()
        let feed = continuation
        let engine = analyzer
        let reader = resultsTask
        let setup = setupTask
        opened = false
        ready = false
        continuation = nil
        analyzer = nil
        lock.unlock()

        feed?.finish()
        setup?.cancel()
        reader?.cancel()
        Task { await engine?.cancelAndFinishNow() }
    }
}
