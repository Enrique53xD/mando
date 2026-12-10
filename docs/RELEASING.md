# Releasing

## Branches

| Branch | What it is |
|---|---|
| `main` | Full edition. All development happens here. |
| `appstore` | `main` plus the store configuration in `project.yml` (sandbox, `APPSTORE` flag, no Sparkle). |

Code differences live in `main` behind `#if APPSTORE`, so keep `appstore` to configuration only. To update it:

```sh
git checkout appstore && git merge main && git push && git checkout main
```

## Full edition (DMG and Homebrew)

```sh
git tag -a v1.0.0 -m "- First release"
git push origin v1.0.0
```

GitHub Actions signs, notarizes and publishes `Mando-1.0.0.dmg`, `Mando.dmg` and `appcast.xml`. Installed apps update themselves. The Homebrew cask ([homebrew-mando](https://github.com/Enrique53xD/homebrew-mando)) always downloads `Mando.dmg` from the latest release, so it needs no changes.

Repository secrets:

| Secret | Value |
|---|---|
| `DEVELOPER_ID_CERT_P12` | base64 of the Developer ID Application certificate (.p12) |
| `DEVELOPER_ID_CERT_PASSWORD` | its password |
| `NOTARYTOOL_API_KEY` | base64 of an App Store Connect API key (.p8) |
| `NOTARYTOOL_KEY_ID` | that key's ID |
| `NOTARYTOOL_ISSUER_ID` | the team's issuer ID |
| `SPARKLE_PRIVATE_KEY` | already set |

## App Store (iPhone, iPad, Watch and Mac)

Secrets: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (base64, Admin role).

```sh
gh workflow run appstore.yml --ref appstore -f platform=both
```

The upload runs on GitHub because App Store Connect rejects builds made with beta Xcode.

## App Store Connect: first submission

Both platforms use the bundle ID `com.enrique53xd.MacRemote.iOS`, so they live in one app record (universal purchase).

1. Certificates, Identifiers & Profiles: register `com.enrique53xd.MacRemote.iOS` if automatic signing hasn't.
2. App Store Connect > Apps > New App: platforms **iOS and macOS**, that bundle ID, SKU `mando`, language English (U.S.).
3. Fill in the listing below, upload screenshots, pick the builds, and submit.

### Listing

- **Name:** Mando: Remote for Mac
- **Subtitle:** Trackpad, screen and terminal
- **Category:** Utilities
- **Price:** Free
- **Support URL:** https://github.com/Enrique53xD/mando/issues
- **Privacy policy URL:** https://github.com/Enrique53xD/mando/blob/main/PRIVACY.md
- **Keywords:** remote,mac,trackpad,keyboard,mouse,screen,terminal,ssh,gamepad,watch,control

**Description**

> Control your Mac from your iPhone, iPad or Apple Watch.
>
> - Trackpad and keyboard
> - Live view of your Mac's screen, with sound
> - Gamepad with a layout you can edit
> - Media keys, volume and brightness, also from your wrist
> - Terminal over SSH
>
> Requires the free Mando app on your Mac. Your devices connect directly to each other, on your own network or your own VPN. No accounts, no analytics, no ads.

### App Privacy

Data collection: **none**. Nothing leaves the user's devices.

### Export compliance

The app uses only standard encryption (SSH through open source libraries). `ITSAppUsesNonExemptEncryption` is `false`. If App Store Connect asks about distribution in France, either file the French declaration or leave France out.

### Review notes (paste into App Review Information)

> Mando is a remote control for the user's own Mac. It needs the companion Mac app, which is part of this same submission (macOS platform).
>
> To test: 1) Install Mando on a Mac and on an iPhone on the same Wi-Fi. 2) On the Mac, allow Screen Recording and Accessibility when asked. 3) Open Mando on the iPhone, pick the Mac, and type the 6-digit code shown on the Mac.
>
> Why the Mac app asks for Accessibility: its only purpose is to post the mouse and keyboard events that the user sends from their paired phone (CGEvent posting, via CGRequestPostEventAccess). It does not read other apps. Screen Recording is used to show the Mac's screen on the paired phone.
>
> The optional terminal connects over SSH to the user's own Mac using macOS Remote Login.

Attach a short screen recording of pairing and use.

### Screenshots

- iPhone 6.9" and iPad 13": `UITests/TourTests.swift` captures every screen (`TEST_RUNNER_SHOTS=<folder>`).
- Apple Watch: take them on a real watch.
- Mac: 2880x1800, the menu bar panel open.
