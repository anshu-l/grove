# Grove

A to-do app for MacBook and Android that syncs over your own Wi-Fi. No account, no server, no tracking.

## What it does

- **Desktop widget** on the Mac: every open task with its due date, filtered by Today, Tomorrow or Next week. Drag to reorder.
- **Colours** for urgent and important tasks.
- **Calendar** view, and a **yearly heatmap** of what you finished. Pick any day to see it.
- **Quick entry** by typing or speaking: `Submit the report friday 6pm`.
- **Android app** with the same features and two home-screen widgets.
- **Sync** between the two whenever they are on the same Wi-Fi. Changes made apart are merged.

## Requirements

- A Mac with macOS 14 or later
- A phone with Android 8 or later
- Both on the same Wi-Fi for syncing

## Install on the Mac

```sh
xcode-select --install        # once, if you do not have the Command Line Tools
git clone https://github.com/anshu-l/grove.git
cd grove/mac
./build.sh
cp -R dist/Grove.app /Applications/
open /Applications/Grove.app
```

A copy downloaded rather than built is not signed with a paid Apple certificate. Open it once, then allow it in **System Settings → Privacy & Security → Open Anyway**.

For voice, turn on **System Settings → Keyboard → Dictation**.

## Install on the phone

Needs JDK 17 and the Android SDK (`platforms;android-37.1`, `build-tools;36.0.0`).

```sh
cd grove/android
export ANDROID_HOME=<path to your Android SDK>
./gradlew :app:assembleDebug
```

Copy `app/build/outputs/apk/debug/app-debug.apk` to the phone and open it, allowing "install unknown apps". On Samsung phones, turn **Auto Blocker** off while installing.

## Pair

1. On the Mac, choose **Pair a phone**.
2. On the phone, choose **Pair with a Mac** and scan the code.

The code is the key to your tasks. Do not share a picture of it. After pairing, changes sync by themselves, including ones made while one side was closed or away.

## Use

| On the Mac | |
|---|---|
| **Option + G** | Bring the widget forward; again to send it back |
| Drag a task | Change its priority |
| Right-click a task | Colour, date, delete |
| **+** | Add a task |
| **Tasks / Calendar / Mine** | All tasks, month view, your history |

Grove understands English, Hindi and a mix of both. A new install on the Mac opens at login; change this in Settings.

On the phone, the bottom bar has the same **Tasks / Calendar / Mine**, and tasks can be dragged inside the app. Android home-screen widgets show the same order and colours but cannot be dragged.

## Sync and privacy

- Tasks are stored on your two devices only, and travel directly between them, encrypted (AES-256-GCM).
- Devices on the same network can see that a Mac runs Grove, along with the Mac's local host name. They cannot read anything.
- Some office, college and café networks stop devices from seeing each other. A phone hotspot works.
- On Samsung phones, add Grove to **Battery → Never sleeping apps** so it keeps syncing.
- To save battery, the phone stops listening for a Mac it has not reached for a day. Open Grove on the phone to sync again.

## Development

```sh
cd core && npm test                     # shared rules (Node 22+)
cd mac && ./check.sh                    # Mac app
cd android && ./gradlew :core:test :app:testDebugUnitTest
```

`SPEC.md` describes the behaviour. Both apps are tested against the same cases in `core/fixtures`. More detail: [`mac/README.md`](mac/README.md), [`android/README.md`](android/README.md).
