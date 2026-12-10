# Mando

Control your Mac from your iPhone, iPad or Apple Watch: trackpad and keyboard, live screen with sound, terminals that keep running, a gamepad and an extra display.

## Download

**Mac**, full edition:

```sh
brew tap enrique53xd/mando
brew trust enrique53xd/mando
brew install --cask mando
```

or get `Mando.dmg` from the [latest release](https://github.com/Enrique53xD/mando/releases/latest). It updates itself.

There is also a **Mac App Store edition**. It is sandboxed, so it has no extra display, its terminal goes over SSH and the pointer is always an arrow. [Compare editions and workarounds](docs/EDITIONS.md).

**iPhone, iPad and Apple Watch**: App Store.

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

## Releasing

See [docs/RELEASING.md](docs/RELEASING.md).
