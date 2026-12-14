// swift-tools-version:5.9
import PackageDescription

// macOS 26 is the floor because both halves of the app are OS features that
// arrived in it: SpeechAnalyzer for transcription and FoundationModels for
// cleanup. With no network engine to fall back to there is nothing an older
// system could run, so the version is declared honestly rather than failing
// at launch. The string form is used because the .v26 case does not exist in
// this tools version.
let package = Package(
    name: "Incant",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Incant",
            path: "Sources/Incant"
        )
    ]
)
