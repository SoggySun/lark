# Architecture

Canto is a Swift Package (`Package.swift`) with one executable target. `scripts/build-app.sh` wraps the binary into `Canto.app` using `Support/Info.plist`, draws the app icon, signs it (hardened runtime) and registers the right-click service.

```
Sources/Canto/
  App/      entry point, menus, app state (the reading pipeline), logo and Dock icon
  Capture/  selected text, window text, screen text recognition, hotkeys, right-click service, shortcuts
  Filter/   hidden-character stripping, clutter rules, AI providers, main-text finder, web pages
  Voice/    ElevenLabs, Mac voices, local voice server, audio cache, player
  Store/    settings, library, books (EPUB), book info lookups, encryption, Keychain, account, iCloud sync
  UI/       window, sidebar, reader, karaoke view, bookshelf, player bar, menu bar, settings
```

## The reading pipeline (`App/AppState.swift`)

Every way of starting a reading (hotkey, right-click, browser tab, pasted link or text, book chapter) ends in the same steps:

1. **Capture.** `Capture/TextCapture.swift` reads the selection through Accessibility (falling back to a quiet ⌘C), or the whole window's text, including the page's "Next" link. Apps that hide their text are read with Apple's on-device text recognition (`Capture/ScreenOCR.swift`).
2. **Sanitize.** `Filter/TextSanitizer.swift` strips zero-width characters, variation selectors and tracking lines that some sites add to copied text.
3. **Find the story.** `Filter/ProseFinder.swift` scores each paragraph (prose counts for it, interface labels count against it) and keeps the best-scoring stretch, so menus, settings panels and comments fall away without any AI.
4. **Clean up.** `Filter/RuleFilter.swift` removes known clutter ("Next chapter", Patreon plugs, translator notes). Optionally `Filter/ContentCleaner.swift` asks an AI model for the numbers of paragraphs to skip; it sends only the start of each paragraph and gets back a short list, so it costs very little. Providers are tried in your chosen order and fall back on errors or rate limits.
5. **Speak.** `Voice/SpeechPlayer.swift` splits the text into paragraph-sized passages and plays them, fetching the next two ahead of time.

## Voices and word timing (`Voice/`)

- **ElevenLabs** uses the `with-timestamps` endpoint, which returns the audio plus the time of every character. Requests are limited to two at once (`AsyncGate`) and retried on "too many requests".
- **Mac voices** use `AVSpeechSynthesizer`. Timings are estimated up front and corrected as each word is spoken.
- **Local servers** (OpenAI-compatible, such as Kokoro) are timed by spreading words over the audio's length.

`UI/KaraokePassage.swift` draws the passage being read with Core Animation: each word is revealed by a soft gradient sweep, letters lift slightly as they light, and the spoken word glows. Animations are anchored to the player's clock, so they run at full refresh rate with no per-frame work on the main thread.

## Books (`Store/Books.swift`, `Store/BookInfoService.swift`)

EPUBs are unpacked with `ditto`, then the package file, spine and table of contents (EPUB 3 nav or EPUB 2 NCX) give the chapter order and titles. Pages without real text (covers, title pages) are skipped. Book details come from Wikipedia, Open Library and Google Books, matched carefully by title and author, plus an optional AI model for web novels the catalogues don't cover.

## Web novels in the browser

Canto reads the page as the browser shows it (many reading sites load chapters with JavaScript, so downloading the page again would miss the story). For the next chapter it uses the page's "Next" link, or the next number in the address, tells the browser to open it over Apple Events, waits until the new chapter has loaded, and keeps reading.

## Storage and security (`Store/SecureStore.swift`, `Store/Keychain.swift`)

- Everything Canto writes (library, books, audio, timings) is sealed with AES-256-GCM. The key is created on first launch and never leaves the Mac. If it can't be read, Canto doesn't replace it or save anything.
- Secrets (that key and your API keys) live in one Keychain item when Canto is signed with a developer certificate (a Team ID), since macOS then keeps "Always Allow" across updates. Ad-hoc builds keep them in `secrets.sealed`, encrypted with a key in `.lark-key`, both owner-only files in Canto's folder; otherwise macOS would ask for the login password after every update. Secrets found in the Keychain are moved over once.
- The web cache is kept in memory only.
- Network: https only, except to services on the same Mac (`NetworkPolicy`).
- Hardened runtime, with only the Apple Events entitlement (to talk to browsers).

## Account and sync (`Store/Account.swift`, `Store/CloudSync.swift`)

Sign in with Apple, then sync through the user's own iCloud private database, with all content in CloudKit's encrypted fields (end-to-end encrypted). Book files and API keys never leave the Mac. These features switch on only when the app is signed with the right capabilities; see [Release.md](Release.md).
