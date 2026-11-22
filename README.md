# Lark

A Mac app that reads to you. Lark reads web novels, articles, EPUB books and anything you select, in natural voices (ElevenLabs, or free voices on your Mac), and skips the clutter: menus, ads, author's notes, "please vote" plugs and anti-piracy watermarks.

Black and gold, with the passage being read lighting up word by word.

## Features

- **Read anything, anywhere.** Select text and press **⌥⌘R**, or right-click → **Services → Read with Lark**. With nothing selected, Lark reads the main text of the window you're looking at.
- **Web novels.** Reads the chapter open in Safari, Chrome, Arc, Brave or Edge, and turns the page to the next chapter on its own.
- **Your bookshelf.** Add EPUBs and Lark looks up each book (author, first release, genres, cover) from Wikipedia and Open Library, keeps your place, and plays chapter after chapter.
- **Smart clean-up.** Built-in rules plus an optional AI model (Ollama on your Mac, or Gemini, Groq, OpenRouter, DeepSeek, Claude, OpenAI and others; you choose and order them) to drop anything that isn't the story. Hidden copy-protection characters and tracking lines are stripped before reading.
- **Voices.** Any ElevenLabs voice in your account (including ones you design or clone), the Mac's built-in voices, or a local voice server such as Kokoro.
- **Karaoke reader.** Words light up as they're spoken. Click any paragraph or drag the progress bar to jump.
- **Private by design.** Everything Lark stores is encrypted (AES-256, key in your Keychain). Optional Sign in with Apple and iCloud sync are end-to-end encrypted. See [docs/Release.md](docs/Release.md).

## Install (Apple silicon Macs)

1. Download **Lark-arm64.zip** from the latest release on GitHub and unzip it.
2. Move **Lark.app** to your Applications folder.
3. This build isn't notarized by Apple yet, so the first time, **right-click Lark.app → Open → Open**. If macOS says it's damaged, run this once:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Lark.app
   ```
4. When asked, allow **Accessibility** (System Settings → Privacy & Security). Lark needs it to read selected text and windows.

Requires macOS 14 or later on Apple silicon (M1 or newer).

## Build from source

Needs Xcode (or the Xcode command-line tools) on an Apple silicon Mac.

```bash
git clone https://github.com/IamTarfeeKham/lark.git
cd lark
./scripts/build-app.sh
open build/Lark.app
```

## Using Lark

| Keys | Action |
|---|---|
| ⌥⌘R | Read the selection, or the page if nothing is selected |
| ⌥⌘W | Read the whole front window |
| ⌥⌘P | Pause / resume |
| ⌥⌘→ / ⌥⌘← | Next / previous passage |
| ⌥⌘. | Stop |
| Space | Play / pause (in Lark's window) |
| ⌘N / ⌘O / ⌘, | New reading / add books / settings |

**Voices:** Settings → Voices. Paste an ElevenLabs API key and load your voices, or pick a Mac voice. For the most natural free Mac voices, download a Premium voice in System Settings → Accessibility → Spoken Content.

**Clean-up:** Settings → Clean-up. The built-in rules are always on and free. For the AI layer, install [Ollama](https://ollama.com) and run `ollama pull llama3.2:3b`, or enable another provider and paste its key.

## Project layout

| Folder | What's in it |
|---|---|
| `Sources/Lark/App` | App entry, menus, logo and app state |
| `Sources/Lark/Capture` | Reading selections and windows (Accessibility, screen text recognition), hotkeys, right-click service |
| `Sources/Lark/Filter` | Hidden-character stripping, clutter rules, AI providers, finding the main text, web pages |
| `Sources/Lark/Voice` | ElevenLabs, Mac voices, local voice server, player with word timings |
| `Sources/Lark/Store` | Settings, library, books and EPUB import, encryption, Keychain, Sign in with Apple, iCloud sync |
| `Sources/Lark/UI` | Window, sidebar, reader, karaoke view, bookshelf, player bar, settings |
| `scripts` | `build-app.sh` builds and signs the app; `notarize.sh` notarizes a release |
| `docs` | Release and security notes |

## Privacy

Lark has no server and no analytics. Your library, books and saved audio are encrypted on your Mac. Text is sent only to the services you choose (your voice provider, and your AI provider if you turn the AI clean-up on). Book lookups send only the title and author to Wikipedia, Open Library and Google Books.
