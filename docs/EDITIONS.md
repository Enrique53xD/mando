# Mac editions

Mando for Mac comes in two editions. The iPhone, iPad and Apple Watch app works with both and adapts on its own.

|  | Full edition (GitHub, Homebrew) | App Store edition |
|---|---|---|
| Trackpad, keyboard, gamepad, media keys | Yes | Yes |
| Live screen with sound | Yes | Yes |
| Apple Watch | Yes | Yes |
| Extra display | Yes | No |
| Terminal | Built in, several sessions | Over SSH, several sessions |
| Pointer shape on the phone | Matches the Mac (arrow, hand, text, resize) | Always an arrow |
| Updates | Automatic (Sparkle) | Mac App Store |
| Runs in the App Sandbox | No | Yes |

## Install

**Full edition**

```sh
brew tap enrique53xd/mando
brew trust enrique53xd/mando
brew install --cask mando
```

or download `Mando.dmg` from the [latest release](https://github.com/Enrique53xD/mando/releases/latest) and drag Mando to Applications.

**App Store edition**: install Mando from the Mac App Store.

## Trade-offs and workarounds

### No extra display
macOS can only create a virtual display through a private API, which the App Store does not allow.
**Workaround:** use the full edition. Apple's own Sidecar also works with an iPad.

### Terminal over SSH
A sandboxed app can't give you a real shell, so the phone connects to macOS itself.

1. On the Mac: System Settings > General > Sharing, turn on **Remote Login** and make sure your user is allowed.
2. On the phone: open the **Terminal** tab and sign in with your Mac user name and password.

Each terminal runs inside `screen`, so it keeps going when you close the app. The password is stored in the phone's Keychain. The Mac's SSH key is remembered on first connection; if it changes, Mando refuses to sign in until you reset it.

Limits: the list is kept on the phone and shows numbers instead of the running program, some programs get only 16 colors, and you have to open the terminal again after a dropped connection.

### Pointer is always an arrow
The sandbox can't ask other apps what is under the pointer. Clicking works the same.
**Workaround:** use the full edition.

## Switching editions

Quit and delete the one you have before installing the other: both are called `Mando.app` and both use TCP port 7420. macOS asks for the permissions again, and you pair your phone again.
