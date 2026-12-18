<p align="center"><img src="docs/logo.png" width="128" alt="Canto"></p>

<h1 align="center">Canto</h1>

<p align="center"><b>A Mac app that reads to you.</b><br>
Web novels, articles, EPUB books and anything you select, read aloud in natural voices, with the clutter left out.</p>

<p align="center">
<a href="../../releases/latest">Download for Apple silicon</a> ·
<a href="#features">Features</a> ·
<a href="#install">Install</a> ·
<a href="#privacy-and-security">Privacy</a>
</p>

![Reader](docs/screenshots/reader.jpg)

| Books | Book page |
| --- | --- |
| ![Bookshelf](docs/screenshots/books.jpg) | ![Book page](docs/screenshots/detail.jpg) |

| New reading | Settings |
| --- | --- |
| ![New reading](docs/screenshots/new.jpg) | ![Settings](docs/screenshots/settings.jpg) |

<sub>Screenshots use original sample books written for this page.</sub>

## What it is

Canto turns reading into listening. Select text in any app and press **⌥⌘R**, point it at the chapter open in your browser, or add your EPUB books, and it reads to you in an ElevenLabs voice (such as Callum), a voice you've designed, or a free voice on your Mac.

What makes it different is that it knows **what not to read**. Web pages are full of menus, ads, "please vote" plugs, author's notes and, on some reading sites, invisible anti-copy characters and watermark lines. Canto strips all of that and reads only the story, then turns the page to the next chapter on its own.

## Features

- **Read anything, anywhere.**
  - Select text in any app and press **⌥⌘R**.
  - Or **right-click → Services → Read with Canto**.
  - With nothing selected, ⌥⌘R reads the main text of the window you're looking at.
- **Web novels.** Reads the chapter open in Safari, Chrome, Arc, Brave or Edge as you see it (including sites that load chapters with JavaScript), and opens the next chapter automatically.
- **Your bookshelf.** Drop in EPUBs. Canto identifies each book (author, first release, genres, cover and summary) from Wikipedia, Open Library and Google Books, shows chapters and listening time, and remembers your place down to the paragraph.
- **Words light up as they're read.** The current passage is highlighted word by word in time with the voice. Click any paragraph, or drag the progress bar, to jump there.
- **Knows what to skip.**
  - Built-in rules and a "main text" finder that work with no AI at all.
  - An optional AI pass with the model of your choice: Ollama on your Mac (free and private), or Gemini, Groq, OpenRouter, DeepSeek, Claude, OpenAI, Grok or Perplexity. Canto falls back to the next one if a model hits its limit.
- **Voices.**
  - Any voice in your ElevenLabs account, including ones you design or clone.
  - Mac voices, or a free local voice model such as Kokoro.
  - Expressiveness and delivery controls for long reads.
- **Lives in your menu bar.** A dropdown with what's playing and quick actions, global shortcuts, and a floating mini player. A full window with Reader, Books and Readings when you want it.
- **Black and gold.** A calm reading design with serif type, five other accent colours, and light mode support.
- **Private by design.** Everything Canto stores is encrypted on your Mac. Optional Sign in with Apple and end-to-end encrypted iCloud sync (see [Privacy](#privacy-and-security)).

## Requirements

- A Mac with **Apple silicon** (M1 or later)
- **macOS 14 Sonoma or later**
- For ElevenLabs voices: an [ElevenLabs](https://elevenlabs.io) account and API key. Mac voices work without one.

## Install

1. Download **Canto-arm64.zip** from [Releases](../../releases/latest) and unzip it.
2. Move **Canto.app** to your Applications folder.
3. The app isn't notarised by Apple yet, so the first time, **right-click Canto.app → Open → Open**. If macOS says the app is damaged, run this once:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Canto.app
   ```
4. When asked, allow **Accessibility** in System Settings → Privacy & Security. Canto needs it to read selected text and windows.
5. Open **Settings → Voices**, paste your ElevenLabs API key and click **Load my ElevenLabs voices**, or pick a Mac voice.

## Using Canto

| How | What it does |
| --- | --- |
| **⌥⌘R** | Read the selection, or the page if nothing is selected |
| **⌥⌘W** | Read the whole front window |
| **⌥⌘P** | Pause / resume |
| **⌥⌘→ / ⌥⌘←** | Next / previous passage |
| **⌥⌘.** | Stop |
| Right-click → **Services → Read with Canto** | Read exactly what you selected |
| Right-click → **Services → Read with Canto (Clean Up First)** | Clean up the selection, then read it |
| Menu bar → Canto | What's playing, and read from selection, browser tab, window or clipboard |
| **Space**, **⌘N**, **⌘O**, **⌘,** | In Canto's window: play/pause, new reading, add books, settings |

If **Read with Canto** doesn't appear under Services, turn it on in System Settings → Keyboard → Keyboard Shortcuts → Services → Text. You can also give it your own shortcut there.

**Free AI clean-up:** install [Ollama](https://ollama.com) and run `ollama pull llama3.2:3b`. Canto uses it automatically. The built-in rules work without it.

**Better free voices:** download a Premium voice in System Settings → Accessibility → Spoken Content → System Voice → Manage Voices, and Canto switches to it.

## Build from source

You need Xcode 16 or later, or the matching Swift toolchain, on an Apple silicon Mac.

```bash
git clone https://github.com/IamTarfeeKham/lark.git
cd lark
./scripts/build-app.sh      # builds build/Canto.app
open build/Canto.app
```

| Command | Result |
| --- | --- |
| `./scripts/build-app.sh` | Builds, signs (hardened runtime) and registers the right-click service |
| `LARK_SIGN_IDENTITY=… LARK_PROFILE=… ./scripts/build-app.sh` | Release build with Sign in with Apple and iCloud ([docs/Release.md](docs/Release.md)) |
| `./scripts/notarize.sh` | Notarises a release build and makes a shareable zip |
| `LARK_DATA_DIR=/tmp/lark open build/Canto.app` | Runs with a separate, throwaway library (for testing) |

## Canto for iPhone

An iPhone app lives in [`ios/`](ios). It needs iOS 26.1 or later and shares Canto's engine (voices, clean-up, EPUB reader, karaoke highlighting) with the Mac app. It has four tabs (Home, Books, Readings, Search), a glass mini player that tucks into the tab bar, lock-screen controls, background audio, and a **Read with Canto** action in Safari's share sheet.

Install it on your own iPhone with a free Apple ID (no paid developer account):

```bash
brew install xcodegen
cd ios
cp local.xcconfig.example local.xcconfig   # put your Personal Team ID in it
xcodegen
open Lark.xcodeproj                        # pick your iPhone, press Run
```

Free-account apps expire after 7 days; re-run from Xcode (or re-sign with SideStore or AltStore) to renew. Add books through the Files picker or by opening an EPUB in Canto. There is no iCloud sync between Mac and iPhone, because that needs the paid account.

## How it works

| Part | What it does |
| --- | --- |
| Capture | Accessibility reads selections and windows; Apple's on-device text recognition reads apps that hide their text. |
| Clean-up | Hidden-character removal, a paragraph scorer that finds the main text, clutter rules, and an optional AI pass that returns only paragraph numbers to skip. |
| Voices | ElevenLabs with per-character timestamps, Mac voices, or a local OpenAI-compatible voice server. |
| Reader | SwiftUI, with the word highlighting drawn by Core Animation (`UI/KaraokePassage.swift`). |
| Books | EPUB unpacking and table of contents parsing, with book details from Wikipedia, Open Library and Google Books. |

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for more.

## Privacy and security

- **No Canto server, no analytics, no tracking.**
- **Encrypted on your Mac.** Your library, imported books, saved audio and word timings are encrypted with AES-256. The key never leaves this Mac and is never synced.
- **Keys stay local.** Your ElevenLabs and AI keys are stored encrypted on this Mac and only sent to their own services.
- **No password prompts.** Builds signed with an Apple developer certificate keep secrets in the macOS Keychain. Builds without one (including the current download) keep them in an encrypted file in Canto's private folder, readable only by your user account, because macOS would otherwise ask for your password after every update.
- **Secure connections only.** Everything goes over https. Plain http is allowed only to services running on your own Mac (Ollama, a local voice server). Web pages and audio are cached in memory, never on disk.
- **Hardened runtime.** The app only has the extra permission it needs to talk to Safari and Chrome.
- **What leaves your Mac, and only when you use it:**
  - Text you ask to hear goes to your voice provider.
  - The opening of each paragraph goes to your AI provider, if you turn AI clean-up on.
  - Book title and author go to Wikipedia, Open Library and Google Books when you add a book.
- **Optional sync** uses Sign in with Apple and your own iCloud private database, with content in CloudKit's end-to-end encrypted fields. It's built in, and switches on in builds signed with an Apple Developer account ([docs/Release.md](docs/Release.md)).

## Limitations

- **Not notarised yet,** so the first launch needs right-click → Open.
- **Sign in with Apple and iCloud sync** need a build signed with an Apple Developer account. The public download keeps everything on one Mac.
- Apple's Siri voices aren't available to other apps; for natural free voices, use a Premium Mac voice or a local model.
- Canto reads only what you can already see. Respect each site's terms and the authors whose work you listen to.

## Roadmap

- Developer ID signing and notarisation, with Sign in with Apple and iCloud sync switched on
- PDF support
- Chapter downloads for offline listening
- An Intel / Universal build

## Credits

- Word-highlight animation adapted from [Encore](https://github.com/IamTarfeeKham/encore).
- Book details from [Wikipedia](https://www.wikipedia.org), [Open Library](https://openlibrary.org) and [Google Books](https://books.google.com).
- Voices by [ElevenLabs](https://elevenlabs.io) and Apple. "ElevenLabs" is a trademark of its owner; Canto is an independent project and isn't affiliated with or endorsed by ElevenLabs or Apple.

## License

[MIT](LICENSE)
