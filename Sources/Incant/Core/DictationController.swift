import AppKit
import Combine
import Foundation

extension Notification.Name {
    static let incantOpenMainWindow = Notification.Name("incant.openMainWindow")
    static let incantOpenPermissions = Notification.Name("incant.openPermissions")
}

/// The live microphone level, kept apart from DictationController on purpose.
///
/// It changes 25 times a second while you talk. When it lived on the
/// controller, every view watching the controller rebuilt at that rate, the
/// whole main window included, just to move two waveforms. Only the waveforms
/// watch this.
final class LevelMeter: ObservableObject {
    static let shared = LevelMeter()

    @Published private(set) var levels: [Float] = Array(repeating: 0, count: DictationController.barCount)

    private init() {}

    func push(_ level: Float) {
        var next = levels
        if !next.isEmpty { next.removeFirst() }
        next.append(level)
        levels = next
    }

    func reset() {
        guard levels.contains(where: { $0 != 0 }) else { return }
        levels = Array(repeating: 0, count: DictationController.barCount)
    }
}

/// The words heard so far in the take under way, for the floating panel.
/// Kept apart from the controller for the same reason as the level: it moves
/// several times a second and only the panel cares.
final class LiveTranscript: ObservableObject {
    static let shared = LiveTranscript()

    @Published private(set) var text = ""

    private init() {}

    func set(_ next: String) {
        if next != text { text = next }
    }

    func clear() { set("") }
}

/// The modifier keys held right now, for Diagnostics. It changes on every
/// Shift or Command press anywhere on the Mac, so it lives here and only the
/// one diagnostics row watches it.
final class LiveKeys: ObservableObject {
    static let shared = LiveKeys()

    @Published private(set) var held = "none held"

    private init() {}

    func set(_ next: String) {
        if next != held { held = next }
    }
}

/// The whole hold-to-talk loop: key down starts the mic, key up runs
/// transcribe, refine, paste, log. Everything here runs on the main thread;
/// only the model calls hop off it.
final class DictationController: ObservableObject {

    static let shared = DictationController()

    enum Phase: Equatable {
        case idle
        case listening
        case transcribing
        case polishing
        case pasting
        case done
        case cancelled
        case failed
    }

    static let barCount = 34
    private static let minimumSeconds: Double = 0.35
    /// Less audio than this after a real hold means the mic was still opening
    /// for most of it, which is a different thing from a stray tap.
    private static let minimumAudioSeconds: Double = 0.25
    /// Not a length limit, a stuck key safety stop. Fifteen minutes is far
    /// past any real dictation, so this only fires when something went wrong
    /// and the key never came back up. Hold it as long as you are talking.
    private static let maximumSeconds: Double = 900

    /// Status lines that other code compares against. One spelling each, so
    /// rewording one here cannot quietly break the check in refreshHotkey.
    static let readyText = "Ready"
    static let accessibilityText = "Needs Accessibility to paste"
    /// Shown while a cold mic is opening, before the start sound.
    static let startingText = "Starting"

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var statusText: String = DictationController.readyText
    /// Why the last take failed outright. Shown with the status on Dictate.
    @Published private(set) var lastErrorMessage: String?
    /// Why the last take was pasted unrefined. Shown on the refine card.
    @Published private(set) var lastRefineMessage: String?
    @Published private(set) var hotkeyIsActive = false

    // Diagnostics, surfaced on the Dictate tab.
    @Published private(set) var watcherStatus = "Stopped"
    @Published private(set) var secureInputActive = false
    /// The event tap is up, so a bound ordinary key can be kept out of the app
    /// underneath. Modifier only bindings never need this.
    @Published private(set) var canSwallowKeys = false

    private let recorder = AudioRecorder()
    private let hotkey = HotkeyMonitor()
    private let settings = AppSettings.shared
    private let history = HistoryStore.shared

    private var targetApp = "Unknown"
    private var isBusy = false
    private var autoStopTimer: Timer?
    private var idleTimer: Timer?
    private var elapsedTimer: Timer?
    private var listeningStartedAt: Date?
    private var micRequestInFlight = false
    private var lastPermissionNudge: Date?
    private var permissionWatchTimer: Timer?
    private var lastAccessibilityGranted = false
    private var transcriber: AppleTranscriber?
    /// Closes a warm mic once "5 min after use" runs out.
    private var micCooldownTimer: Timer?
    private var cancellables = Set<AnyCancellable>()
    /// When the key went down, by the clock. The too short check uses this,
    /// not the audio captured, because a cold mic can spend most of a real
    /// hold opening.
    private var keyDownAt: CFAbsoluteTime = 0
    /// True between a press on a cold mic and the mic actually starting.
    private var startPending = false
    /// Counts takes, so words from a take that was cancelled cannot land in
    /// the panel after the next one has begun.
    private var takeID = 0
    private var cueCache: [Cue: NSSound] = [:]
    /// When the key last came up, for telling a bouncing key from a second
    /// press.
    private var lastKeyUpAt: CFAbsoluteTime = 0
    /// How many times in a row the permission watch has tried and failed to
    /// bring the event tap up.
    private var tapRetries = 0

    /// Nothing between a held key and pasted words. One definition, so the
    /// sidebar dot and the Dictate tab dot can never disagree.
    var isReady: Bool {
        phase == .idle && hotkeyIsActive && statusText == DictationController.readyText
    }

    /// Cleanup is a courtesy. It never gets to hold the paste hostage.
    ///
    /// The budget scales with how much was said, because a flat four seconds
    /// was fine for a sentence and too tight for a long take, and the miss
    /// reported itself as a network failure. Longer text is more tokens to
    /// generate, not a slower network.
    ///
    /// Past the single request limit the text is split and the pieces go out
    /// a few at a time, so what sets the wait is the number of waves, not the
    /// raw character count. An essay length take lands in about a minute.
    private static func cleanupDeadline(
        for text: String,
        engine: AppSettings.CleanupEngine
    ) -> TimeInterval {
        // The on device model splits harder and runs two chunks at a time
        // rather than three, so the same essay becomes noticeably more waves.
        let limit: Int
        let target: Int
        let lanes: Int
        if engine == .onDevice {
            limit = AppleCleanup.chunkLimit
            target = AppleCleanup.chunkTarget
            lanes = AppleCleanup.maxConcurrentChunks
        } else {
            limit = CustomCleanup.chunkLimit
            target = CustomCleanup.chunkTarget
            lanes = CustomCleanup.maxConcurrentChunks
        }

        if text.count <= limit {
            return min(20, max(5, 4 + Double(text.count) / 150))
        }
        let chunks = max(1, Int(ceil(Double(text.count) / Double(target))))
        let waves = max(1, Int(ceil(Double(chunks) / Double(lanes))))
        return min(120, 10 + Double(waves) * 8)
    }

    /// How long to wait for the final committed transcript once the key comes
    /// up. A short take settles almost at once, a long one has a bigger tail
    /// for the server to close out. The wait returns the moment text lands, so
    /// a generous ceiling costs a normal dictation nothing.
    private static func streamFinishTimeout(for seconds: Double) -> TimeInterval {
        min(30, max(4, seconds * 0.12))
    }

    private init() {}

    // MARK: - Publishers

    /// Explicit publishers for the menu bar item and the floating indicator.
    var phasePublisher: AnyPublisher<Phase, Never> {
        $phase.removeDuplicates().eraseToAnyPublisher()
    }

    var statusTextPublisher: AnyPublisher<String, Never> {
        $statusText.removeDuplicates().eraseToAnyPublisher()
    }

    // MARK: - Setup

    func activate() {
        DebugLog.write("activate() begin")
        wireCallbacks()
        refreshHotkey()
        startPermissionWatch()
        watchMicReadiness()
        DebugLog.write("activate() end")
    }

    /// Everything the hotkey and recorder call back into.
    ///
    /// This runs before anything that could fail, and `refreshHotkey` calls it
    /// again every time, so the listeners can never end up connected to
    /// nothing the way they were when audio setup blew up during launch.
    private func wireCallbacks() {
        recorder.onLevel = { [weak self] level in self?.pushLevel(level) }

        hotkey.binding = settings.hotkeyBinding
        hotkey.onPress = { [weak self] in self?.handleKeyDown() }
        hotkey.onRelease = { [weak self] in self?.handleKeyUp() }
        hotkey.onEscape = { [weak self] in self?.cancelDictation() }
        hotkey.onLiveModifiers = { text in
            LiveKeys.shared.set(text)
        }

        DebugLog.write("callbacks wired, onPress=\(hotkey.onPress != nil)")
    }

    /// Grant Accessibility and the hold key starts working, without needing to
    /// open the window or relaunch. Costs nothing once the tap is live.
    private func startPermissionWatch() {
        permissionWatchTimer?.invalidate()
        lastAccessibilityGranted = Permissions.accessibility == .granted

        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }

            self.secureInputActive = self.hotkeySecureInput

            let granted = Permissions.accessibility == .granted
            let changed = granted != self.lastAccessibilityGranted
            let tapMissing = granted && !self.hotkeyTapRunning
            if !tapMissing { self.tapRetries = 0 }

            // Re-arm when permission appears, or when the event tap still is
            // not up even though it should be.
            guard changed || tapMissing else { return }

            // Re-arming stops every listener first, and stopping one that
            // believes the key is down ends the take. Wait until the take is
            // over; this runs again in three seconds.
            guard !self.recorder.isRecording, !self.startPending else { return }

            // A tap that will not come up is retried five times, then once a
            // minute. Every three seconds for ever wrote seven log lines each
            // time and restarted the listeners for nothing.
            if tapMissing && !changed {
                self.tapRetries += 1
                if self.tapRetries > 5 && self.tapRetries % 20 != 0 { return }
            }

            self.lastAccessibilityGranted = granted
            self.refreshHotkey()
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionWatchTimer = timer
    }

    private var hotkeySecureInput: Bool { hotkey.secureInputActive }
    private var hotkeyTapRunning: Bool { hotkey.tapIsRunning }

    /// Re-arms the event tap. Called at launch, when the hold key changes, and
    /// once Accessibility permission finally shows up.
    @discardableResult
    func refreshHotkey() -> Bool {
        DebugLog.write("refreshHotkey() called")

        // Never while a take is under way, for the reason given in the
        // permission watch. Whoever asked gets the current answer, and the
        // watch re-arms within a few seconds of the take ending.
        if recorder.isRecording || startPending {
            DebugLog.write("  a take is in progress, leaving the listeners alone for now")
            return hotkeyIsActive
        }

        if hotkey.onPress == nil {
            DebugLog.write("  callbacks were missing, wiring them now")
            wireCallbacks()
        }
        hotkey.binding = settings.hotkeyBinding
        let started = hotkey.start()
        hotkeyIsActive = started
        watcherStatus = hotkey.status.summary
        secureInputActive = hotkey.secureInputActive
        canSwallowKeys = hotkey.tapIsRunning
        DebugLog.write("refreshHotkey() -> started=\(started) status=\(watcherStatus)")

        // Recording works without Accessibility now, but pasting does not, so
        // the status line follows the permission rather than the listener.
        let needsAccessibility = Permissions.accessibility != .granted
        if needsAccessibility && phase == .idle {
            statusText = DictationController.accessibilityText
        } else if !needsAccessibility && statusText == DictationController.accessibilityText {
            statusText = DictationController.readyText
        }
        return started
    }

    // MARK: - Key handling

    private func handleKeyDown() {
        DebugLog.write("handleKeyDown: busy=\(isBusy) recording=\(recorder.isRecording) mic=\(Permissions.microphone)")
        guard !recorder.isRecording, !startPending else { return }

        // A second take while the first is still being refined used to be
        // ignored without a word, so anything said into it was lost. Say so.
        if isBusy {
            // A key that bounces on its way up reads as a second press a few
            // hundredths of a second after the release. Nobody is trying to
            // dictate again that fast, so it gets no message.
            if CFAbsoluteTimeGetCurrent() - lastKeyUpAt < 0.4 {
                DebugLog.write("key bounced right after release, ignored")
                return
            }
            DebugLog.write("key pressed while the last take is still finishing, ignored")
            statusText = "Still finishing the last one"
            return
        }

        switch Permissions.microphone {
        case .granted:
            break
        case .notDetermined:
            requestMicrophone()
            return
        case .denied:
            report("Microphone access is off")
            nudgePermissions()
            return
        }

        micCooldownTimer?.invalidate()
        micCooldownTimer = nil

        keyDownAt = CFAbsoluteTimeGetCurrent()
        takeID += 1
        targetApp = TextInjector.frontmostAppName
        LevelMeter.shared.reset()
        LiveTranscript.shared.clear()
        lastErrorMessage = nil
        lastRefineMessage = nil
        cancelIdleTimer()

        // A warm mic starts in a millisecond, so there is nothing to wait for.
        if recorder.engineRunning {
            beginCapture()
            return
        }

        // A cold mic takes anywhere from 0.2 to 0.9 seconds to open, and the
        // open blocks this thread. The panel used to wait behind it, so a
        // press looked like nothing had happened. Show the panel first, give
        // it one frame to draw, then open the mic.
        phase = .listening
        statusText = DictationController.startingText
        startPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self, self.startPending else { return }
            self.startPending = false
            self.beginCapture()
        }
    }

    /// Opens the analyzer and the mic, then says so. The start sound plays
    /// only once the mic is really live, so it is safe to talk on the sound.
    private func beginCapture() {
        // The analyzer is wired up before the mic starts, so the very first
        // audio, including a warm mic's pre-roll, always has somewhere to go.
        // Refining warms up here too, so it loads while the mic is opening.
        startStreaming()
        prewarmRefining()
        do {
            try recorder.start()
        } catch {
            tearDownStreaming()
            report(error.localizedDescription)
            return
        }

        phase = .listening
        statusText = "Listening"
        startElapsedClock()
        playCue(.start)

        autoStopTimer?.invalidate()
        let stopTimer = Timer(timeInterval: DictationController.maximumSeconds, repeats: false) { [weak self] _ in
            self?.handleKeyUp()
        }
        // Common mode, so an open menu or a window resize does not stall it.
        RunLoop.main.add(stopTimer, forMode: .common)
        autoStopTimer = stopTimer
    }

    /// Opens the live transcriber so audio goes up while you are still
    /// talking, instead of all at once when you let go.
    private func startStreaming() {
        guard AppleTranscriber.isSupported else { return }

        let local = AppleTranscriber()
        if settings.showLiveWords {
            let take = takeID
            local.onPartial = { [weak self] words in
                guard let self, self.takeID == take else { return }
                LiveTranscript.shared.set(words)
            }
        }
        local.open(
            languageCode: settings.languageCode,
            hints: PersonalDictionary.hints(from: settings.dictionary)
        )
        transcriber = local
        recorder.setChunkHandler { data in local.send(data) }
    }

    /// Loads Apple's model and the instructions while you are still talking,
    /// so refining starts warm the moment you let go. Free if it goes unused.
    private func prewarmRefining() {
        guard settings.cleanupEnabled, settings.cleanupEngine == .onDevice else { return }
        AppleCleanup.prewarm(systemPrompt: settings.effectivePrompt(for: .onDevice))
    }

    /// Ends a take that produced nothing, without the failure colours or the
    /// error sound. The panel stays up just long enough to say why.
    private func endQuietly(_ message: String, after delay: TimeInterval) {
        takeID += 1
        LiveTranscript.shared.clear()
        phase = .cancelled
        statusText = message
        settleToIdle(after: delay)
    }

    private func tearDownStreaming() {
        recorder.setChunkHandler(nil)
        transcriber?.cancel()
        transcriber = nil
    }

    /// A long hold should not look like a stall. The waveform proves audio is
    /// arriving, and the clock proves how much has been banked, which matters
    /// once you are several minutes into an essay.
    private func startElapsedClock() {
        elapsedTimer?.invalidate()
        listeningStartedAt = Date()

        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.phase == .listening, let began = self.listeningStartedAt else { return }
            self.statusText = "Listening  " + DictationController.clock(Date().timeIntervalSince(began))
        }
        RunLoop.main.add(timer, forMode: .common)
        elapsedTimer = timer
    }

    private func stopElapsedClock() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        listeningStartedAt = nil
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Escape while you are still holding the key. Throw the audio away.
    private func cancelDictation() {
        if startPending {
            startPending = false
            endQuietly("Cancelled", after: 0.8)
            return
        }
        guard recorder.isRecording else { return }

        autoStopTimer?.invalidate()
        autoStopTimer = nil
        stopElapsedClock()
        _ = recorder.stop()
        tearDownStreaming()
        scheduleMicCooldown()

        playCue(.cancel)
        endQuietly("Cancelled", after: 0.8)
    }

    private func handleKeyUp() {
        DebugLog.write("handleKeyUp: recording=\(recorder.isRecording)")
        lastKeyUpAt = CFAbsoluteTimeGetCurrent()
        autoStopTimer?.invalidate()
        autoStopTimer = nil
        stopElapsedClock()

        // Let go before the cold mic had even been asked to open.
        if startPending {
            startPending = false
            DebugLog.write("too short, released before the mic was asked to open")
            endQuietly("Too short", after: 0.9)
            return
        }

        guard recorder.isRecording else { return }
        let held = keyDownAt > 0 ? CFAbsoluteTimeGetCurrent() - keyDownAt : 0
        let captured = recorder.stop()
        scheduleMicCooldown()

        // Time on the key, by the clock. Captured audio is the wrong ruler
        // twice over: a warm mic adds pre-roll from before the press, and a
        // cold mic spends the start of the hold opening. A 1.2 second hold
        // was once thrown away as too short because only 0.3 of it was audio.
        guard held >= DictationController.minimumSeconds else {
            DebugLog.write(String(format: "too short, held %.2fs", held))
            tearDownStreaming()
            // Cancelled rather than idle, so the floating panel stays up long
            // enough to say why nothing happened. Idle hid it instantly.
            endQuietly("Too short", after: 0.9)
            return
        }

        guard captured.heldSeconds >= DictationController.minimumAudioSeconds else {
            DebugLog.write(String(
                format: "held %.2fs but only %.2fs of audio, the mic was still opening",
                held, captured.heldSeconds
            ))
            tearDownStreaming()
            endQuietly("Mic was still starting. Try again", after: 2.0)
            return
        }

        playCue(.stop)
        process(pcm: captured.pcm, seconds: captured.seconds)
    }

    // MARK: - Pipeline

    private func process(pcm: Data, seconds: Double) {
        isBusy = true
        phase = .transcribing
        statusText = "Transcribing"

        let plan = CleanupPlan(
            engine: settings.cleanupEngine,
            systemPrompt: settings.effectivePrompt(for: settings.cleanupEngine),
            customBaseURL: settings.customBaseURL,
            customKey: settings.customKey,
            customModel: settings.customModel
        )
        let shouldClean = settings.cleanupIsActive
        let app = targetApp
        let dictionary = settings.dictionary

        // Hand the live stream off to the task and detach it from the recorder.
        let stream = transcriber
        transcriber = nil
        recorder.setChunkHandler(nil)

        Task { [weak self] in
            let transcribeStart = CFAbsoluteTimeGetCurrent()
            var raw = ""
            let route = "on device"

            // The analyzer has been transcribing all along, so this is the
            // finalise and a short wait for the tail. There is no network
            // engine to fall back to, which is the trade for needing no
            // account: if this fails, the take is gone and we say so.
            guard let stream else {
                await MainActor.run {
                    self?.fail(ServiceError.emptyResult(service: "Incant"))
                }
                return
            }

            do {
                raw = try await stream.finish(
                    timeout: DictationController.streamFinishTimeout(for: seconds)
                )
            } catch {
                stream.cancel()
                // Silence is not a failure. No red, no error sound.
                if let known = error as? AppleTranscriber.TranscriberError, known.isNothingHeard {
                    DebugLog.write(String(format: "nothing heard in %.1fs of audio", seconds))
                    await MainActor.run { self?.heardNothing() }
                    return
                }
                DebugLog.write("transcription failed: \(error.localizedDescription)")
                await MainActor.run { self?.fail(error) }
                return
            }

            guard !raw.isEmpty else {
                await MainActor.run { self?.heardNothing() }
                return
            }

            let transcribeMs = Int((CFAbsoluteTimeGetCurrent() - transcribeStart) * 1000)
            // Roughly 15 characters per second of speech is normal. A rate
            // far under that means the tail went missing.
            let rate = seconds > 0 ? Double(raw.count) / seconds : 0
            DebugLog.write(String(
                format: "transcribe via %@ in %d ms, %d chars from %.1fs audio (%.1f chars/s)",
                route, transcribeMs, raw.count, seconds, rate
            ))

            // Your spellings, before anything else looks at the text, so the
            // gate and refining both see "Incant" rather than "in can't".
            let corrected = PersonalDictionary.apply(dictionary, to: raw)
            if corrected.fixes > 0 {
                DebugLog.write("dictionary fixed \(corrected.fixes) spot(s)")
                raw = corrected.text
            }

            var finalText = raw
            var cleanupApplied = false
            var cleanupMs = 0

            // The transcriber already punctuates and capitalizes. A short take
            // with no fillers and no self-correction is finished as spoken, and
            // a model can only make it worse.
            let worthCleaning = shouldClean && CleanupGate.needsCleanup(raw)
            if shouldClean && !worthCleaning {
                DebugLog.write("cleanup skipped: nothing to clean in \(raw.count) chars")
            }

            if worthCleaning {
                await MainActor.run { self?.enterPolishing() }
                let cleanupStart = CFAbsoluteTimeGetCurrent()
                do {
                    let cleaned = try await DictationController.cleanWithDeadline(text: raw, plan: plan)
                    if DictationController.looksReasonable(cleaned: cleaned, raw: raw) {
                        finalText = cleaned
                        cleanupApplied = true
                    }
                } catch {
                    // Cleanup is best effort. The raw transcript still gets pasted.
                    await MainActor.run { self?.noteCleanupProblem(error) }
                }
                cleanupMs = Int((CFAbsoluteTimeGetCurrent() - cleanupStart) * 1000)
                // "changed" says whether refining altered a single character.
                // Enough of these and the log can answer whether the wait
                // is being paid for.
                DebugLog.write("cleanup via \(plan.serviceName) in \(cleanupMs) ms, applied=\(cleanupApplied), changed=\(finalText != raw)")
            }

            let entry = DictationEntry(
                rawText: raw,
                finalText: finalText,
                cleanupApplied: cleanupApplied,
                audioSeconds: seconds,
                transcribeMs: transcribeMs,
                cleanupMs: cleanupMs,
                targetApp: app
            )

            await MainActor.run { self?.deliver(entry) }
        }
    }

    /// Runs the cleanup call against a wall clock limit. If the model is having a
    /// slow day the raw transcript gets pasted rather than leaving you staring
    /// at a spinner.
    /// Everything the cleanup step needs, gathered on the main thread before
    /// the pipeline task starts.
    struct CleanupPlan {
        let engine: AppSettings.CleanupEngine
        let systemPrompt: String
        let customBaseURL: String
        let customKey: String
        let customModel: String

        var serviceName: String {
            switch engine {
            case .onDevice: return "Apple's model"
            case .custom: return "Your AI service"
            }
        }
    }

    private static func runCleanup(text: String, plan: CleanupPlan) async throws -> String {
        switch plan.engine {
        case .onDevice:
            return try await AppleCleanup.clean(text: text, systemPrompt: plan.systemPrompt)

        case .custom:
            return try await CustomCleanup.clean(
                text: text,
                baseURL: plan.customBaseURL,
                apiKey: plan.customKey,
                model: plan.customModel,
                systemPrompt: plan.systemPrompt
            )
        }
    }

    private static func cleanWithDeadline(text: String, plan: CleanupPlan) async throws -> String {
        let budget = cleanupDeadline(for: text, engine: plan.engine)
        let service = plan.serviceName

        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                try await runCleanup(text: text, plan: plan)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(budget * 1_000_000_000))
                throw ServiceError.timedOut(service: service, seconds: budget)
            }

            guard let first = try await group.next() else {
                throw ServiceError.emptyResult(service: service)
            }
            group.cancelAll()
            return first
        }
    }

    private func enterPolishing() {
        phase = .polishing
        statusText = "Refining"
    }

    private func noteCleanupProblem(_ error: Error) {
        lastRefineMessage = "Refining skipped. " + (error.localizedDescription)
        statusText = "Refining skipped"
    }

    private func heardNothing() {
        isBusy = false
        endQuietly("Didn't catch that", after: 1.4)
    }

    private func deliver(_ entry: DictationEntry) {
        phase = .pasting
        statusText = "Pasting"
        history.record(entry)
        // The panel swaps the words it heard for the words it pasted.
        if settings.showLiveWords { LiveTranscript.shared.set(entry.finalText) }

        // Without Accessibility the paste keystroke goes nowhere, and the old
        // clipboard then came back over the text, so the words were only in
        // History. Leave them on the clipboard and say how to paste them.
        guard Permissions.accessibility == .granted else {
            TextInjector.copy(entry.finalText)
            DebugLog.write("no Accessibility, left \(entry.finalText.count) chars on the clipboard")
            isBusy = false
            phase = .done
            statusText = "Copied. Press \u{2318}V to paste"
            settleToIdle(after: 3.0)
            return
        }

        let pasteStart = CFAbsoluteTimeGetCurrent()
        TextInjector.paste(entry.finalText) { [weak self] in
            guard let self else { return }
            DebugLog.write(String(format: "pasted %d chars in %.0f ms", entry.finalText.count, (CFAbsoluteTimeGetCurrent() - pasteStart) * 1000))
            self.isBusy = false
            self.phase = .done
            self.statusText = entry.cleanupApplied ? "Refined and pasted" : "Pasted"
            self.settleToIdle(after: 1.1)
        }
    }

    private func fail(_ error: Error) {
        DebugLog.write("take failed: \(error.localizedDescription)")
        isBusy = false
        phase = .failed
        lastErrorMessage = error.localizedDescription
        statusText = (error as? ServiceError)?.shortMessage ?? "Dictation failed"
        LiveTranscript.shared.clear()
        playCue(.error)
        settleToIdle(after: 3.0)
    }

    /// A cleanup pass should tidy the transcript, not rewrite or gut it.
    static func looksReasonable(cleaned: String, raw: String) -> Bool {
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // First, and for every length. This used to sit below an early return
        // for short takes, so the one check built to catch "the model wrote
        // something you never said" skipped exactly the inputs most likely to
        // trigger it. In the first field test it caught the one long take and
        // waved three short hallucinations straight through.
        guard DictationController.sharesVocabulary(trimmed, raw: raw) else {
            DebugLog.write("cleanup did not share the speaker's words, pasting raw")
            return false
        }

        // Short takes get a looser length bound, because "um, yeah"
        // legitimately collapses to almost nothing.
        let rawLength = max(raw.count, 1)
        if rawLength < 40 { return trimmed.count <= max(120, rawLength * 4) }
        guard trimmed.count <= rawLength * 3 else { return false }

        // Length alone cannot tell a truncated answer from a heavy but honest
        // cleanup. A filler-dense take that also changed its mind twice lands
        // near a quarter of the characters, while a gutted fragment, a summary,
        // and the model answering the dictation instead of cleaning it all come
        // in under a tenth. The quarter floor only applies to prose; a short
        // take can shrink much further and still be right.
        let floor = rawLength >= 400 ? rawLength / 4 : rawLength / 5
        guard trimmed.count >= floor else {
            DebugLog.write("cleanup returned \(trimmed.count) of \(rawLength) chars, too little to trust, pasting raw")
            return false
        }

        // The better truncation signal is the shape of the ending. A cleanup
        // that ran out of room stops mid clause; a finished one lands on
        // punctuation. Applied unconditionally to prose, because prose ends in
        // a full stop. On anything shorter it is only fair to ask when the raw
        // transcript itself ended cleanly, since a legitimate short result can
        // be a filename, a URL, or a single word with nothing to punctuate.
        if rawLength >= 400 || DictationController.endsCleanly(raw) {
            guard DictationController.endsCleanly(trimmed) else {
                DebugLog.write("cleanup ended mid sentence at \(trimmed.count) of \(rawLength) chars, pasting raw")
                return false
            }
        }

        return true
    }

    private static let terminators: Set<Character> = [".", "!", "?", "\"", "'", ")", "]", "}", ":", "\u{2026}"]

    static func endsCleanly(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespacesAndNewlines).last else { return false }
        return terminators.contains(last)
    }

    /// Lowercased words long enough to carry meaning, so "the", "and" and "you"
    /// cannot prop up the overlap score.
    static func contentWords(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { $0.count >= 4 }
    }

    static func sharesVocabulary(_ cleaned: String, raw: String) -> Bool {
        let words = contentWords(cleaned)
        // One content word is not enough to judge. Two is.
        guard words.count >= 2 else { return true }

        let seen = Set(contentWords(raw))
        let found = words.reduce(into: 0) { total, word in
            if seen.contains(word) { total += 1 }
        }
        // Half, which is generous. Fixing a misheard word legitimately
        // introduces one the transcript never had, and the case this exists to
        // catch shares nothing at all with what was said.
        return Double(found) >= Double(words.count) * 0.5
    }

    // MARK: - Mic readiness

    private func watchMicReadiness() {
        settings.$micReadiness
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] mode in self?.applyMicReadiness(mode) }
            .store(in: &cancellables)
    }

    /// Runs at launch and whenever the setting changes.
    private func applyMicReadiness(_ mode: AppSettings.MicReadiness) {
        recorder.keepsEngineWarm = mode != .whileHolding
        micCooldownTimer?.invalidate()
        micCooldownTimer = nil

        switch mode {
        case .whileHolding:
            recorder.leaveStandby()
        case .afterUse:
            // Nothing to open yet. The mic warms with the next take and the
            // countdown starts when that take ends.
            scheduleMicCooldown()
        case .always:
            openMicForStandby()
        }
    }

    /// Opens the mic ahead of the next press. Deferred a moment so it never
    /// runs inside the launch sequence, where an audio failure once took the
    /// hotkey down with it.
    private func openMicForStandby() {
        guard Permissions.microphone == .granted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self, self.settings.micReadiness == .always, !self.recorder.isRecording else { return }
            do {
                try self.recorder.enterStandby()
            } catch {
                DebugLog.write("could not open the mic for standby: \(error.localizedDescription)")
            }
        }
    }

    /// After a take: close the mic now, in five minutes, or never, as set.
    private func scheduleMicCooldown() {
        micCooldownTimer?.invalidate()
        micCooldownTimer = nil

        let mode = settings.micReadiness
        guard let seconds = mode.warmSeconds else { return }
        guard seconds > 0, recorder.engineRunning else {
            recorder.leaveStandby()
            return
        }

        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            self?.recorder.leaveStandby()
        }
        RunLoop.main.add(timer, forMode: .common)
        micCooldownTimer = timer
    }

    // MARK: - Microphone

    private func requestMicrophone() {
        guard !micRequestInFlight else { return }
        micRequestInFlight = true
        statusText = "Waiting for microphone access"

        Task { [weak self] in
            let granted = await Permissions.requestMicrophone()
            await MainActor.run {
                guard let self else { return }
                self.micRequestInFlight = false
                if granted {
                    // Settles back to plain Ready. It used to stay on this
                    // line, with an amber dot, until the next take.
                    self.statusText = "Ready. Hold the key again."
                    self.settleToIdle(after: 2.5)
                } else {
                    self.report("Microphone access is off")
                    self.nudgePermissions()
                }
            }
        }
    }

    // MARK: - Helpers

    /// Opening the window steals focus, so do it at most once a minute.
    private func nudgePermissions() {
        let now = Date()
        if let last = lastPermissionNudge, now.timeIntervalSince(last) < 60 { return }
        lastPermissionNudge = now
        NotificationCenter.default.post(name: .incantOpenPermissions, object: nil)
    }

    private func report(_ message: String) {
        // Three takes were lost in the field to a message that was shown for
        // two seconds and written down nowhere.
        DebugLog.write("told the user: \(message)")
        phase = .failed
        statusText = message
        settleToIdle(after: 2.6)
    }

    private func pushLevel(_ level: Float) {
        guard phase == .listening else { return }
        LevelMeter.shared.push(level)
    }

    private func settleToIdle(after delay: TimeInterval) {
        cancelIdleTimer()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.phase = .idle
            self.statusText = Permissions.accessibility == .granted ? DictationController.readyText : DictationController.accessibilityText
            LevelMeter.shared.reset()
            LiveTranscript.shared.clear()
        }
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    private func cancelIdleTimer() {
        idleTimer?.invalidate()
        idleTimer = nil
    }

    // MARK: - Sounds

    /// Incant's own four sounds, with the system sound each one replaced as
    /// the fallback if the file is ever missing from the bundle.
    enum Cue: String {
        case start = "IncantStart"
        case stop = "IncantStop"
        case cancel = "IncantCancel"
        case error = "IncantError"

        var fallback: String {
            switch self {
            case .start: return "Pop"
            case .stop: return "Tink"
            case .cancel: return "Funk"
            case .error: return "Basso"
            }
        }
    }

    private func playCue(_ cue: Cue) {
        guard settings.playSounds else { return }
        let sound = cueCache[cue] ?? loadCue(cue)
        sound?.stop()
        sound?.play()
    }

    private func loadCue(_ cue: Cue) -> NSSound? {
        var sound: NSSound?
        if let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav") {
            sound = NSSound(contentsOf: url, byReference: true)
        }
        if sound == nil {
            sound = NSSound(named: NSSound.Name(cue.fallback))
        }
        cueCache[cue] = sound
        return sound
    }
}
