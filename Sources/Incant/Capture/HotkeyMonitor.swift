import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics

/// Watches for the push to talk keys.
///
/// Three independent listeners run at once, because on a freshly signed app any
/// one of them can be silently starved by macOS:
///
///   1. Polling, on a GCD timer. Every 25 ms it asks the window server which
///      keys are held. This asks a question rather than waiting to be told, so
///      it keeps working even when event delivery to this process is blocked.
///      It is the primary path for every binding shape.
///   2. A CGEventTap. The only listener that can swallow a keystroke, so it is
///      what keeps a bound ordinary key out of the app underneath.
///   3. NSEvent global and local monitors. Cannot swallow anything, but they
///      use yet another mechanism and sometimes survive when a tap does not.
///
/// All three feed the same state machine and the same press guard, so hearing
/// the same key three times is harmless.
final class HotkeyMonitor {

    enum Status: Equatable {
        case stopped
        case notTrusted
        case running(poll: Bool, tap: Bool, monitors: Bool)

        /// Polling alone is enough for every binding.
        var isRunning: Bool {
            if case .running(let poll, let tap, let monitors) = self { return poll || tap || monitors }
            return false
        }

        var summary: String {
            switch self {
            case .stopped:
                return "Stopped"
            case .notTrusted:
                return "Waiting on Accessibility permission"
            case .running(let poll, let tap, let monitors):
                var parts: [String] = []
                if poll { parts.append("poll") }
                if tap { parts.append("event tap") }
                if monitors { parts.append("monitor") }
                if parts.isEmpty { return "Started, but nothing is listening" }
                return "Listening via " + parts.joined(separator: ", ")
            }
        }
    }

    struct Counters: Equatable {
        var poll = 0
        var tap = 0
        var monitor = 0

        var summary: String { "poll \(poll)  ·  tap \(tap)  ·  monitor \(monitor)" }
    }

    // MARK: - Callbacks

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    /// Escape pressed while recording. The controller decides what to do.
    var onEscape: (() -> Void)?
    /// Every key event seen, already formatted, for the diagnostics panel.
    var onSample: ((String) -> Void)?
    /// The modifiers held right now, whenever that changes.
    var onLiveModifiers: ((String) -> Void)?
    /// How many events each listener has seen.
    var onCounters: ((Counters) -> Void)?
    /// Heartbeat from the poll timer. Proves the timer is alive and shows the
    /// raw flag word, so a dead timer and a constant reading look different.
    var onPollTick: ((Int, String) -> Void)?

    // MARK: - State

    private(set) var status: Status = .stopped
    var isActive: Bool { status.isRunning }

    var tapIsRunning: Bool {
        if case .running(_, let tap, _) = status { return tap }
        return false
    }

    /// Another app has taken secure input, which starves event taps.
    /// Compared against true so it compiles whether Carbon hands back a Bool
    /// or a DarwinBoolean.
    var secureInputActive: Bool { IsSecureEventInputEnabled() == true }

    /// Read from the poll queue and written from the main thread, so it gets
    /// its own lock. Kept separate from `lock` so the two never nest.
    private let bindingLock = NSLock()
    private var storedBinding = HotkeyBinding.controlOption

    var binding: HotkeyBinding {
        get {
            bindingLock.lock()
            defer { bindingLock.unlock() }
            return storedBinding
        }
        set {
            bindingLock.lock()
            storedBinding = newValue
            bindingLock.unlock()
        }
    }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var globalMonitor: Any?
    private var localMonitor: Any?

    private let pollQueue = DispatchQueue(label: "com.artchemylabs.incant.poll", qos: .userInteractive)
    private var pollSource: DispatchSourceTimer?

    /// How long the binding has to read as released before we believe it.
    ///
    /// Three listeners can each report a release, and every one of them used to
    /// end the take on a single sample. Hold two modifiers for three minutes
    /// and your hand shifts; one of them lifts for forty milliseconds and the
    /// dictation stopped dead, pasted, and left you talking to nothing. Key
    /// chatter on a mechanical board does the same thing.
    ///
    /// The wait scales with how long you have been holding, because the two
    /// costs are lopsided. Early on a release is almost certainly real and the
    /// snappiness is worth more. Once you are well into a take, losing the rest
    /// of it costs far more than a quarter second of patience ever could.
    private static let shortHoldDebounce: CFTimeInterval = 0.06
    private static let longHoldDebounce: CFTimeInterval = 0.25
    private static let longHoldAfter: CFTimeInterval = 20

    private let lock = NSLock()
    private var isDown = false
    /// Mirrors pollSource, but guarded by the lock, because the poll queue and
    /// the tap thread both have to know whether anything is left to confirm a
    /// pending release.
    private var pollingActive = false
    private var downSince: CFAbsoluteTime = 0
    private var releasePendingSince: CFAbsoluteTime = 0
    private var releaseSource = ""
    private var swallowedTriggerDown = false
    private var lastSampleAt: CFAbsoluteTime = 0
    private var lastCounterPublish: CFAbsoluteTime = 0
    private var counters = Counters()

    // Poll queue only, so no locking needed for these.
    private var lastPolledFlags: CGEventFlags = []
    private var lastPolledMask: ModifierMask = []
    private var lastTriggerDown = false
    private var pollTicks = 0
    private var lastTickPublish: CFAbsoluteTime = 0

    private static let escapeKeyCode = 53

    // MARK: - Lifecycle

    @discardableResult
    func start() -> Bool {
        DebugLog.write("HotkeyMonitor.start() begin, binding=\(binding.label)")
        stop()

        // Polling needs no permission at all, so it starts regardless.
        let pollStarted = startPolling()
        DebugLog.write("  startPolling -> \(pollStarted)")

        let trusted = AXIsProcessTrusted()
        DebugLog.write("  AXIsProcessTrusted -> \(trusted)")

        guard trusted else {
            status = pollStarted ? .running(poll: true, tap: false, monitors: false) : .notTrusted
            return pollStarted
        }

        let tapStarted = startTap()
        let monitorsStarted = startMonitors()
        DebugLog.write("  startTap -> \(tapStarted), startMonitors -> \(monitorsStarted)")

        status = .running(poll: pollStarted, tap: tapStarted, monitors: monitorsStarted)
        DebugLog.write("HotkeyMonitor.start() end, status=\(status.summary)")
        return status.isRunning
    }

    func stop() {
        lock.lock()
        let wasDown = isDown
        isDown = false
        pollingActive = false
        downSince = 0
        releasePendingSince = 0
        releaseSource = ""
        swallowedTriggerDown = false
        lock.unlock()

        if wasDown {
            let release = onRelease
            DispatchQueue.main.async { release?() }
        }

        pollSource?.cancel()
        pollSource = nil

        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        tap = nil
        source = nil

        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil

        status = .stopped
    }

    deinit {
        stop()
    }

    // MARK: - Listener one: polling

    /// A GCD timer rather than a Foundation Timer. It does not depend on the
    /// main run loop being in any particular mode, and it keeps ticking while
    /// the main thread is busy.
    private func startPolling() -> Bool {
        // Reset on the poll queue, which is the only place these are touched.
        pollQueue.async { [weak self] in
            self?.lastPolledFlags = []
            self?.lastPolledMask = []
            self?.lastTriggerDown = false
        }

        let timer = DispatchSource.makeTimerSource(queue: pollQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(25), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in
            self?.poll()
        }
        timer.resume()
        pollSource = timer
        lock.lock()
        pollingActive = true
        lock.unlock()
        return true
    }

    private func poll() {
        pollTicks += 1
        let current = binding

        // Live state rather than event history. NSEvent.modifierFlags is
        // deliberately not consulted; it can go stale in a process that
        // receives no events, and a stale reading would leave a recording
        // stuck open, which is worse than not firing.
        let flags = KeyProbe.rawFlags
        let mask = KeyProbe.modifierMask()

        // An ordinary key in the binding is polled by key code too, so a
        // binding like Control Option Space works from here as well.
        var triggerDown = true
        if let code = current.keyCode, !current.keyIsModifier {
            triggerDown = KeyProbe.isDown(CGKeyCode(code))
        }

        publishTick(flags: flags, mask: mask)

        let changed = mask != lastPolledMask
            || flags != lastPolledFlags
            || triggerDown != lastTriggerDown

        if changed {
            DebugLog.trace("poll change: mask=\(mask.rawValue) flags=0x\(String(flags.rawValue, radix: 16)) trigger=\(triggerDown)")
            lastPolledMask = mask
            lastPolledFlags = flags
            lastTriggerDown = triggerDown

            bump(\.poll)
            note(mask: mask, code: nil, source: "poll")

            let symbols = mask.symbols
            let live = symbols.isEmpty ? "none held" : symbols.joined(separator: " ")
            let report = onLiveModifiers
            DispatchQueue.main.async { report?(live) }
        }

        let satisfied = matches(mask, binding: current)
            && sideSatisfied(binding: current)
            && triggerDown

        if !currentlyDown() {
            if satisfied { setDown(true) }
        } else if satisfied {
            // Whatever thought you had let go was wrong, or you recovered
            // before the wait ran out. Either way the take carries on.
            cancelPendingRelease()
        } else {
            requestRelease(source: "poll")
        }

        // The poll is the only listener that reads live key state rather than
        // reacting to an event, so it is the one that gets to confirm.
        settlePendingRelease()
    }

    // MARK: - Release debounce

    /// Records that something believes the key came up. Nothing ends here.
    private func requestRelease(source: String) {
        lock.lock()
        guard isDown else { lock.unlock(); return }
        let alreadyPending = releasePendingSince > 0
        if !alreadyPending {
            releasePendingSince = CFAbsoluteTimeGetCurrent()
            releaseSource = source
        }
        let polling = pollingActive
        lock.unlock()

        // With no poll timer there is nothing to confirm it later, and a
        // recording stuck open is worse than one that ends early.
        if !polling {
            setDown(false)
            return
        }
        if !alreadyPending { DebugLog.trace("release pending via \(source)") }
    }

    private func cancelPendingRelease() {
        lock.lock()
        let pendingFor = releasePendingSince > 0 ? CFAbsoluteTimeGetCurrent() - releasePendingSince : 0
        let source = releaseSource
        releasePendingSince = 0
        releaseSource = ""
        lock.unlock()

        if pendingFor > 0 {
            DebugLog.write(String(
                format: "recovered a %.0f ms dropout on the hold key (reported by %@), still recording",
                pendingFor * 1000, source
            ))
        }
    }

    /// Called from the poll tick. Ends the take only once the key has read as
    /// released continuously for the whole wait.
    private func settlePendingRelease() {
        lock.lock()
        guard isDown, releasePendingSince > 0 else { lock.unlock(); return }
        let now = CFAbsoluteTimeGetCurrent()
        let pendingFor = now - releasePendingSince
        let heldFor = downSince > 0 ? now - downSince : 0
        lock.unlock()

        let wait = heldFor > HotkeyMonitor.longHoldAfter
            ? HotkeyMonitor.longHoldDebounce
            : HotkeyMonitor.shortHoldDebounce

        if pendingFor >= wait { setDown(false) }
    }

    private func publishTick(flags: CGEventFlags, mask: ModifierMask) {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastTickPublish > 0.4 else { return }
        lastTickPublish = now

        let hex = String(format: "0x%llX", flags.rawValue)
        let ticks = pollTicks

        if ticks <= 3 {
            DebugLog.write("poll tick \(ticks) flags=\(hex) mask=\(mask.rawValue)")
        }

        let report = onPollTick
        DispatchQueue.main.async { report?(ticks, hex) }
    }

    /// For the side specific presets, ask that exact physical key.
    private func sideSatisfied(binding: HotkeyBinding) -> Bool {
        guard binding.keyIsModifier, let code = binding.keyCode else { return true }
        return KeyProbe.isDown(CGKeyCode(code))
    }

    // MARK: - Listener two: the event tap

    private func startTap() -> Bool {
        let mask = CGEventMask(
            (1 << CGEventType.flagsChanged.rawValue)
                | (1 << CGEventType.keyDown.rawValue)
                | (1 << CGEventType.keyUp.rawValue)
        )

        // Passive unless we actually have to swallow a key.
        let options: CGEventTapOptions = binding.isModifierOnly ? .listenOnly : .defaultTap

        guard let created = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: options,
            eventsOfInterest: mask,
            callback: incantTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        let loopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), loopSource, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)

        tap = created
        source = loopSource
        return true
    }

    // MARK: - Listener three: NSEvent monitors

    private func startMonitors() -> Bool {
        let types: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp]

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: types) { [weak self] event in
            self?.ingest(event)
        }

        // Also fires while Incant itself is focused, which the global one does not.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: types) { [weak self] event in
            self?.ingest(event)
            return event
        }

        return globalMonitor != nil || localMonitor != nil
    }

    private func ingest(_ event: NSEvent) {
        let mask = ModifierMask(modifierFlags: event.modifierFlags)
        let code = Int(event.keyCode)
        bump(\.monitor)

        switch event.type {
        case .flagsChanged:
            _ = process(type: .flagsChanged, mask: mask, code: code, source: "monitor")
        case .keyDown:
            _ = process(type: .keyDown, mask: mask, code: code, source: "monitor")
        case .keyUp:
            _ = process(type: .keyUp, mask: mask, code: code, source: "monitor")
        default:
            break
        }
    }

    // MARK: - Shared state machine

    /// Returns true when the event should be swallowed.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Bool {
        // macOS disables a tap that takes too long or when input settings
        // change. Turning it straight back on keeps the hotkey alive.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }

        bump(\.tap)
        let mask = ModifierMask(eventFlags: event.flags)
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        return process(type: type, mask: mask, code: code, source: "tap")
    }

    private func process(type: CGEventType, mask: ModifierMask, code: Int, source: String) -> Bool {
        note(mask: mask, code: code, source: source)

        switch type {
        case .flagsChanged:
            return handleFlagsChanged(mask: mask, code: code)
        case .keyDown:
            return handleKeyDown(mask: mask, code: code)
        case .keyUp:
            return handleKeyUp(code: code)
        default:
            return false
        }
    }

    /// Every required modifier has to be held, and nothing else. The fn bit is
    /// ignored unless the binding asks for it, because macOS sets it by itself
    /// for arrow keys, the function row, and a number of external keyboards.
    private func matches(_ mask: ModifierMask, binding: HotkeyBinding) -> Bool {
        guard mask.isSuperset(of: binding.modifiers) else { return false }
        var extras = mask.subtracting(binding.modifiers)
        extras.subtract(.fn)
        return extras.isEmpty
    }

    private func handleFlagsChanged(mask: ModifierMask, code: Int) -> Bool {
        let current = binding

        if current.isModifierOnly {
            if !currentlyDown() {
                let sideMatches = current.keyCode == nil || code == current.keyCode
                if matches(mask, binding: current) && sideMatches { setDown(true) }
            } else if !matches(mask, binding: current) {
                requestRelease(source: "tap")
            }
        } else if currentlyDown() && !matches(mask, binding: current) {
            // Letting go of the modifiers ends a key based binding too.
            requestRelease(source: "tap")
        }
        return false
    }

    private func handleKeyDown(mask: ModifierMask, code: Int) -> Bool {
        let current = binding

        if let target = current.keyCode, !current.keyIsModifier, code == target {
            // Not our combination. Let the key through untouched so the app
            // underneath still sees a normal press.
            guard matches(mask, binding: current) else { return false }

            if !currentlyDown() { setDown(true) }

            let swallow = !current.isModifierOnly
            if swallow {
                lock.lock()
                swallowedTriggerDown = true
                lock.unlock()
            }
            return swallow
        }

        if currentlyDown() && code == HotkeyMonitor.escapeKeyCode {
            let escape = onEscape
            DispatchQueue.main.async { escape?() }
            return !current.isModifierOnly
        }

        return false
    }

    private func handleKeyUp(code: Int) -> Bool {
        let current = binding
        guard let target = current.keyCode, !current.keyIsModifier, code == target else { return false }

        if currentlyDown() { requestRelease(source: "keyUp") }

        // Only swallow the key up if the matching key down was swallowed.
        // Otherwise an app that saw the press would never see the release.
        lock.lock()
        let swallow = swallowedTriggerDown
        swallowedTriggerDown = false
        lock.unlock()
        return swallow
    }

    private func currentlyDown() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isDown
    }

    private func setDown(_ down: Bool) {
        lock.lock()
        guard down != isDown else {
            lock.unlock()
            return
        }
        isDown = down
        let now = CFAbsoluteTimeGetCurrent()
        var heldFor: CFTimeInterval = 0
        if down {
            downSince = now
        } else {
            heldFor = downSince > 0 ? now - downSince : 0
            downSince = 0
        }
        releasePendingSince = 0
        releaseSource = ""
        lock.unlock()

        if down {
            DebugLog.write("setDown(true)")
        } else {
            DebugLog.write(String(format: "setDown(false) after holding %.1fs", heldFor))
        }

        let press = onPress
        let release = onRelease
        DispatchQueue.main.async {
            if down {
                press?()
            } else {
                release?()
            }
        }
    }

    // MARK: - Diagnostics

    private func bump(_ keyPath: WritableKeyPath<Counters, Int>) {
        let now = CFAbsoluteTimeGetCurrent()

        lock.lock()
        counters[keyPath: keyPath] += 1
        let snapshot = counters
        let shouldPublish = now - lastCounterPublish > 0.25
        if shouldPublish { lastCounterPublish = now }
        lock.unlock()

        guard shouldPublish else { return }
        let report = onCounters
        DispatchQueue.main.async { report?(snapshot) }
    }

    private func note(mask: ModifierMask, code: Int?, source: String) {
        let now = CFAbsoluteTimeGetCurrent()

        lock.lock()
        guard now - lastSampleAt > 0.08 else {
            lock.unlock()
            return
        }
        lastSampleAt = now
        lock.unlock()

        let symbols = mask.symbols
        let held = symbols.isEmpty ? "none" : symbols.joined(separator: " ")

        var text = held
        if let code {
            let name = HotkeyBinding.modifierKeyName(code) ?? HotkeyBinding.keyName(for: code)
            text += "  ·  \(name) (\(code))"
        }
        text += "  ·  via \(source)"

        let report = onSample
        DispatchQueue.main.async { report?(text) }
    }
}

/// Free function because a CGEventTap callback cannot capture context; the
/// monitor comes back through `userInfo`.
private let incantTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
    let swallow = monitor.handle(type: type, event: event)
    return swallow ? nil : Unmanaged.passUnretained(event)
}
