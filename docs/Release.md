# Releasing Canto with Sign in with Apple and iCloud sync

The code is already in Canto. These steps give the app the Apple capabilities it needs; until then, the profile menu says "Sign in with Apple isn't set up yet" and nothing touches iCloud.

## 1. Join the Apple Developer Program

developer.apple.com/programs ($99 per year). Approval can take a day or two. You need it for Sign in with Apple, iCloud, and for releasing a Mac app that opens without warnings.

## 2. Register Canto's App ID and iCloud container

In developer.apple.com → Certificates, Identifiers & Profiles:

1. **Identifiers → +** → *iCloud Containers* → identifier `iCloud.app.lark.reader`.
2. **Identifiers → +** → *App IDs* → *App* → Bundle ID `app.lark.reader` (explicit). Turn on:
   - **Sign In with Apple**
   - **iCloud** → *Include CloudKit support* → **Configure** → tick `iCloud.app.lark.reader`
3. **Certificates → +** → **Developer ID Application** (for releasing outside the Mac App Store). Install it by double-clicking.
4. **Profiles → +** → **Developer ID** (under Distribution) → choose the App ID `app.lark.reader` and the certificate → download `Canto.provisionprofile`.

## 3. Build a signed release

```bash
export LARK_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
export LARK_PROFILE="$HOME/Downloads/Canto.provisionprofile"
./scripts/build-app.sh
```

## 4. Notarize (so it opens on other people's Macs)

One time, store your notarization credentials (use an app-specific password from appleid.apple.com):

```bash
xcrun notarytool store-credentials lark-notary --apple-id YOU@example.com --team-id TEAMID
```

Then for each release:

```bash
./scripts/notarize.sh
```

This produces `build/Canto-release.zip`, ready to share.

## 5. Before the first public release

- In CloudKit Console (icloud.developer.apple.com), deploy the schema to **Production**. Canto creates its record types (`Reading`, `BookProgress`, `Preferences`) the first time a development build syncs.
- Test with two Macs signed in to the same Apple ID: start a reading on one and check that it appears on the other, with your place.

## What's protected, and how

| Data | On this Mac | In iCloud |
|---|---|---|
| Library, readings, book progress | AES-256 encrypted; key in this Mac's Keychain only | CloudKit encrypted fields (end-to-end; Apple can't read them) |
| Imported books (EPUB text, covers) | AES-256 encrypted | Not uploaded |
| Saved audio and word timings | AES-256 encrypted | Not uploaded |
| ElevenLabs and AI keys | Keychain (this Mac only, never synced) | Not uploaded |
| Sign in with Apple | Only Apple's anonymous user ID and your name | Canto has no server; nothing is sent to us |

Network: https only, except to services running on your own Mac. The app uses the hardened runtime, with a single exception for talking to Safari and Chrome.
