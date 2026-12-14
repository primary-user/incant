import Combine
import Foundation
import Speech

/// Whether Apple's speech model for the chosen language is on this Mac yet,
/// and the download when it is not.
///
/// The model ships with macOS but each language is fetched the first time it
/// is used. Before this existed that happened silently inside someone's first
/// dictation, which just sat on "Transcribing" for as long as the download
/// took. Now the check runs shortly after launch and whenever the language
/// changes, the download starts by itself, and the welcome and Settings both
/// show where it has got to.
final class SpeechModel: ObservableObject {

    static let shared = SpeechModel()

    enum State: Equatable {
        case checking
        case ready
        /// Fraction done, 0 to 1.
        case downloading(Double)
        /// Apple's model does not cover this language. Carries its name.
        case unsupportedLanguage(String)
        /// This Mac cannot run the speech model at all.
        case unavailable
        case failed(String)
    }

    @Published private(set) var state: State = .checking

    private var work: Task<Void, Never>?
    private var languageWatch: AnyCancellable?

    private init() {}

    /// Begins watching the language setting. The first check follows at once.
    /// Called a moment after launch, never during it.
    func start() {
        guard languageWatch == nil else { return }
        languageWatch = AppSettings.shared.$languageCode
            .removeDuplicates()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] code in
                self?.prepare(languageCode: code)
            }
    }

    /// Checks again, for the Try again button.
    func retry() {
        prepare(languageCode: AppSettings.shared.languageCode)
    }

    private func prepare(languageCode: String) {
        work?.cancel()
        work = Task { [weak self] in
            await self?.run(languageCode: languageCode)
        }
    }

    private func run(languageCode: String) async {
        await set(.checking)

        guard SpeechTranscriber.isAvailable else {
            await set(.unavailable)
            return
        }

        let requested = languageCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let desired = requested.isEmpty ? Locale.current : Locale(identifier: requested)
        let name = Locale.current.localizedString(forIdentifier: desired.identifier) ?? desired.identifier

        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: desired) else {
            await set(.unsupportedLanguage(name))
            return
        }

        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let status = await AssetInventory.status(forModules: [module])
        if status == .installed {
            await set(.ready)
            return
        }
        if status == .unsupported {
            await set(.unsupportedLanguage(name))
            return
        }

        do {
            let request = try await AssetInventory.assetInstallationRequest(supporting: [module])
            guard let request else {
                // Nothing left to install.
                await set(.ready)
                return
            }

            DebugLog.write("speech model: downloading \(locale.identifier)")
            await set(.downloading(request.progress.fractionCompleted))

            let observation = request.progress.observe(\.fractionCompleted, options: [.new]) { [weak self] progress, _ in
                let fraction = progress.fractionCompleted
                Task { await self?.set(.downloading(fraction)) }
            }
            defer { observation.invalidate() }

            try await request.downloadAndInstall()
            DebugLog.write("speech model: \(locale.identifier) installed")
            await set(.ready)
        } catch is CancellationError {
            // The language changed mid download. The new check takes over.
            return
        } catch {
            DebugLog.write("speech model: download failed, \(error.localizedDescription)")
            await set(.failed(error.localizedDescription))
        }
    }

    @MainActor
    private func set(_ next: State) {
        // Progress reports arrive on their own schedule, and a late one must
        // not undo "ready" or an error that has already been shown.
        if case .downloading = next {
            switch state {
            case .checking, .downloading: break
            default: return
            }
        }
        if state != next { state = next }
    }
}
