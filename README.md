<p align="center">
  <img src="Icon/incant-icon-ember.svg" width="128" height="128" alt="The Incant icon: a gold rune on a dark tile">
</p>

<h1 align="center">Incant</h1>

<p align="center">
  <b>Hold a key, talk, and let go. Your words appear wherever your cursor is.</b><br>
  Dictation for macOS that runs entirely on your Mac. No account, no API key, no subscription.
</p>

<p align="center">
  <a href="https://github.com/primary-user/incant/actions/workflows/build.yml"><img src="https://github.com/primary-user/incant/actions/workflows/build.yml/badge.svg" alt="Build status"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-1E1733" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F08A24" alt="Swift, SwiftUI and AppKit">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-F3B65A" alt="MIT license"></a>
</p>

<!-- Screenshots go here: the pill while dictating, the Dictate tab, and the welcome. -->

## Why another dictation app

Most dictation apps either send your voice to a server or ask you to download
a speech model that weighs more than the app.

Incant does neither. macOS 26 ships with a speech model and a language model
built in, and Incant uses those. So:

- **Nothing to download or manage.** The whole app is about 1.5 MB.
- **Nothing leaves your Mac.** Your voice is turned into text on your own
  machine, and so is the cleanup.
- **Nothing to sign up for.** No account, no key, no trial, no price.
- **It is quick.** Text lands about 0.2 seconds after you let go, or about a
  second when your words are being refined. Those numbers come from a month
  of the author's own daily use.

## What it does

- **Hold to talk, anywhere.** Hold Control and Option in any app, speak, and
  let go. Your words are pasted at the cursor.
- **Your words as you say them.** A small pill at the bottom of the screen
  shows the sentence forming while you talk.
- **Refine my words.** Removes the ums, repeated words and false starts, and
  fixes punctuation, using Apple Intelligence on your Mac. If refining ever
  fails or changes too much, your original words are pasted instead.
- **A dictionary of your own.** Teach it names and jargon once. Right click a
  mistake in History and choose Fix a misheard word.
- **History you control.** Every dictation in both Refined and Original form,
  searchable. Keep it for ever, for 7, 30 or 90 days, or not at all.
- **Gemini or another AI, if you want one.** Apple's model is small and
  sometimes drops a word or rewords you. Switch refining to Gemini and paste a
  free key from Google AI Studio, or pick OpenAI, Groq, OpenRouter, DeepSeek,
  a local Ollama, or any OpenAI compatible endpoint. Entirely optional.
- **Light and dark**, following your Mac or set by hand.

## What you need

| | |
| --- | --- |
| macOS | 26 or later |
| Mac | Apple silicon, M1 or newer |
| For Refine my words | Apple Intelligence turned on in System Settings |
| Internet | Only the first time you dictate in a language, when macOS fetches its speech model. After that Incant works offline. |

Without Apple Intelligence, Incant still types for you. You just get your
words exactly as you said them.

## Install

1. Download the latest Incant DMG from
   [Releases](https://github.com/primary-user/incant/releases).
2. Open it and drag Incant to Applications.
3. Open Incant. macOS will block it the first time and say it cannot check
   the app for malware. Click Done, open **System Settings**, go to **Privacy
   and Security**, scroll down, and click **Open Anyway**.
4. Follow the short welcome. It asks for the Microphone, then Accessibility,
   and then lets you try a sentence.

**Why the warning?** Incant is not signed with a paid Apple developer
certificate, and every app without one gets that message. You only do this
once. If you would rather not trust a download, the whole source is here and
you can build it yourself, which skips the warning altogether.

Incant lives in the menu bar. Look for the rune at the top right of your
screen. It only shows in the Dock while its window is open.

## Using it

**Dictate.** Hold Control and Option, talk, let go. Press Escape while still
holding to throw a take away. Hold as long as you like. A sentence is fine
and so is a whole essay.

**Change the key.** Settings offers four presets or lets you record your own:
two modifiers, a modifier plus a letter, or a single function key.

**Start listening.** By default the mic opens when you press the key, which
takes a moment, so wait for the sound before you talk.

| Mode | What happens | Cost |
| --- | --- | --- |
| While holding (default) | The mic opens on press and closes on release | Wait for the sound before talking |
| 5 min after use | The mic stays ready for 5 minutes after each take | Orange mic dot during those minutes |
| Always | The mic is always ready | Orange dot always on, and AirPods drop to call quality while they are the mic |

In both ready modes a press starts instantly and even keeps the moment just
before it, from a short rolling buffer that is never written to disk.

**Refining.** Short clean sentences skip refining on purpose, because Apple's
speech model already punctuates them and there is nothing left to fix. You
can read and edit the instructions the model is given in Settings.

**Refining with Gemini.** In Settings, set Refine with to AI service and
choose Gemini. Click Get a free key, make a key in Google AI Studio, paste
it, and press Test the service. Flash-Lite, the default, answers in about
half a second. Your key stays in your Mac's Keychain. The text to refine is
sent to Google, so use On this Mac for anything you would rather keep local.

**Updates.** Settings has a Check for updates button. Incant never checks by
itself.

## Privacy

- Your audio is never saved and never sent anywhere.
- Speech recognition and refining both run on your Mac.
- History is a plain file on your Mac. You choose how long it is kept, down
  to not at all.
- If you set up an AI service, the text to refine is sent to that service and
  nothing else is.
- Check for updates asks GitHub whether a newer version exists, and only when
  you click it.
- There is no analytics and no telemetry of any kind.

## Build it yourself

You need Xcode 27 or its command line tools, on macOS 26 or later.

```
git clone https://github.com/primary-user/incant.git
cd incant
./build.sh
```

That compiles the app, assembles `Incant.app`, and offers to install it to
Applications. A build you make yourself is not blocked on first launch.

**Keep your permissions across rebuilds.** By default a build is ad hoc
signed, so macOS treats every rebuild as a new app and asks for Accessibility
again. Make a free signing certificate once and that stops. See
[docs/SIGNING.md](docs/SIGNING.md).

`./package.sh` builds the DMG. It strips local paths from the binary and
refuses to package if it finds a home folder path or an email address inside.

## How it works

Incant is a small Swift app, AppKit for the menu bar and the floating pill,
SwiftUI for the window.

| Part | What it uses |
| --- | --- |
| Speech to text | `SpeechAnalyzer` and `SpeechTranscriber`, streaming while you talk |
| Refining | The Foundation Models framework, Apple's language model on your Mac |
| The key | A poll, an event tap and an event monitor together, so the key keeps working when macOS starves one of them |
| Typing | The clipboard and a Command V keystroke, with your clipboard put back afterwards |

```
Sources/Incant/
  App/       launch, the menu bar item, the window
  Capture/   the microphone, the dictation key, pasting, permissions
  Core/      the dictation loop, both models, history, settings
  UI/        the pill, the tabs, the welcome
```

## If something is wrong

**The dictation key does nothing.** Open System Settings, Privacy and
Security, Accessibility. If Incant is listed, remove it with the minus button
and add it back. macOS drops the permission when an app that is not signed
with a stable certificate is updated.

**My words were not refined.** Short clean takes skip refining on purpose.
Otherwise check that Apple Intelligence is on.

**Nothing is typed at all.** Open Settings in Incant. Under Speech
recognition it says whether the speech model for your language is ready,
still downloading, or not covered.

**The fn key does not work.** Many external keyboards handle fn inside the
keyboard, so macOS never sees it. Pick a different key.

The Help tab inside the app has more.

## Contributing

Issues and pull requests are welcome. Every push is compiled on GitHub, so
you will know within a few minutes whether a change builds.

## License

MIT. See [LICENSE](LICENSE).
