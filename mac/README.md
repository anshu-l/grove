# Grove for Mac

Your tasks in the menu bar and your next deadlines on the desktop. Works on its own, or together with Grove on an Android phone on the same Wi-Fi. No account, no server.

Needs macOS 14 or later, on Apple silicon or Intel.

## Install

1. Unzip `Grove-mac.zip` and move `Grove.app` to Applications.
2. Open it. This copy is not signed with a paid Apple Developer account, so macOS blocks it the first time.
3. Open **System Settings, Privacy & Security**, scroll down to the message about Grove and click **Open Anyway**. You do this once per download.

Only do this with a copy you trust: one you built yourself, or one from the project's own page.

Grove has no Dock icon. Look for the ticked circle in the menu bar. Click it for your tasks, right-click it for a short menu.

## Keys

| Key | Does |
|---|---|
| Option Shift Space | Opens Grove from any app, ready to type. Change it in Settings. If macOS already uses it, Grove picks another on first start |
| Up, Down, Space, Return | Choose a task, tick it, open it |
| Command Z | Undo |
| Command F, Command N, Command comma | Search, new task, Settings |
| Esc | Back, then close |

Type naturally: `Dentist friday 4pm for 30 min #home !`. English, Hindi and a mix of both are understood.

## Pair a phone

Settings, Pair a phone, then scan the code with Grove on the phone. From then on both exchange changes by themselves whenever they are on the same Wi-Fi. The code is the key to your tasks: do not share a picture of it.

Many office, college and café networks stop devices from seeing each other. A phone hotspot works.

## What macOS asks, and why

Each question comes when the feature is first used. Everything else works if you say no.

| Question | Why |
|---|---|
| Local network | So the phone can find this Mac |
| Accept incoming connections | Only if the macOS firewall is on. The phone connects to the Mac, so allow it |
| Microphone, speech recognition | Only when you speak tasks. Sound is never saved. If your language is not available on the Mac, Grove asks before sending speech to Apple |
| Notifications | When you set the first reminder |
| Keychain password | Possibly after an update, see below |

## After an update

Your tasks are not touched. The pairing key is in the macOS Keychain, which recognises an app by its signature, and without a paid developer account that changes with every version. macOS may ask whether Grove may read its own key: enter your Mac password and choose **Always Allow**. If you decline, or the key cannot be read, Grove says so, and you pair the phone again.

## Your data

Everything is in `~/Library/Application Support/Grove`.

- `grove.sqlite`: your tasks. The file is not encrypted; FileVault protects it when the Mac is off.
- `Backups`: one copy a day, the last seven. To use one: Settings, Import. Newer edits in Grove are kept.
- `Damaged ...`: only if Grove ever finds a broken task file. It keeps that file, opens the newest backup and tells you.

To remove Grove: unpair in Settings, quit, delete the app and that folder.

## Limits

- Sync needs both devices on the same network, with the Mac awake.
- What others on the same Wi-Fi can see: that some Mac runs Grove, a random id that stays the same, and the Mac's local host name (the one in System Settings, General, Sharing), which macOS adds to every service it announces. Change that name if it contains yours. The content is encrypted.
- The desktop widget is Grove's own window, so it is not in the macOS widget gallery.
- No automatic updates.

## Build

Needs the Command Line Tools (`xcode-select --install`). Xcode is not needed, and nothing is downloaded.

```sh
./build.sh                    # dist/Grove.app and dist/Grove-mac.zip, both processor types
GROVE_ARCHS=arm64 ./build.sh  # one type, faster
./check.sh                    # rules, storage, encryption and sync, against ../core/fixtures (needs node)
.build/debug/GroveShots --check          # keyboard and pages; first: source support/flags.sh, swift build --product GroveShots
.build/debug/GroveShots <folder> [name]  # pictures and text contrast; waits until nobody is using the Mac
```

`GROVE_HOME=<folder>` runs a copy with its own data, away from your real tasks and Keychain. `GROVE_LOOPBACK=1` keeps it off the network.
