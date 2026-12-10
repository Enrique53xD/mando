# Mando

Control your Mac from your iPhone, iPad or Apple Watch: trackpad and keyboard, live screen with sound, terminals that keep running, a gamepad and an extra display.

## Download

- **Mac**: get the DMG from the [latest release](https://github.com/Enrique53xD/mando/releases/latest), drag Mando to Applications and open it. It updates itself.
- **iPhone and iPad**: App Store.

Requires macOS 26 and iOS 26.

## Mac setup (once)

The first time you open Mando, a welcome window appears:

1. Click **Allow** for **Accessibility** (move the pointer and type) and **Screen Recording** (see the screen and hear its sound).
2. Turn on **Open at login**.

After that, Mando lives in the menu bar under the iPhone icon.

## Connecting

| Where | What to do |
|---|---|
| Same Wi-Fi | Open the app on your iPhone and pick your Mac. The first time, accept the connection on the Mac. |
| Over a cable | Turn on Personal Hotspot on the iPhone and plug in the cable. The Mac shows up with an "iPhone" tag. |
| Anywhere | Install [Tailscale](https://tailscale.com/download) on both with the same account. Enter the 100.x.x.x address from the Mac's menu under **Connect by IP**. |

Port: TCP 7420. Allow "Local Network" for the app in iPhone Settings.

## Troubleshooting

- **The Mac doesn't show up**: make sure Mando is open on the Mac and both are on the same network, or use the IP.
- **Black screen**: Screen Recording permission is missing; restart Mando after granting it.
- **The pointer doesn't move**: Accessibility permission is missing.
- **No response away from home**: the Mac is asleep or Tailscale is off. Turn on **Keep Mac awake** in the menu.
- **Forget an iPhone**: Mac menu, **Forget Devices**.

## Building

Requires Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

- Mac: `./install.sh` builds, installs to Applications and opens the app.
- iPhone: run `xcodegen`, open `Mando.xcodeproj`, scheme **MacRemoteiOS**, pick your team under Signing and run.

Set `DEVELOPMENT_TEAM` in `project.yml` to yours; with ad hoc signing macOS forgets the permissions on every build.

## Releasing the Mac app

```sh
git tag -a v1.1.0 -m "- What's new for users"
git push origin v1.1.0
```

GitHub Actions signs with Developer ID, notarizes, builds the DMG and Sparkle's `appcast.xml`, and publishes the release. Installed apps pick it up on their own. Required repository secrets: `DEVELOPER_ID_CERT_P12`, `DEVELOPER_ID_CERT_PASSWORD`, `NOTARYTOOL_API_KEY`, `NOTARYTOOL_KEY_ID`, `NOTARYTOOL_ISSUER_ID` and `SPARKLE_PRIVATE_KEY`.
