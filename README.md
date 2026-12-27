# Grove

A to-do app for MacBook and Android that syncs over your own Wi-Fi. No account, no server, no tracking.

**Made by Anshul** · [GitHub](https://github.com/anshu-l) · [LinkedIn](https://www.linkedin.com/in/anshul-kumar-singh-784539287/)

<p>
  <img src="docs/images/mac-widget.jpg" width="49%" alt="The Grove widget on a Mac desktop">
  <img src="docs/images/mac-mine.jpg" width="32%" alt="The yearly heatmap of finished tasks">
</p>
<p>
  <img src="docs/images/phone-tasks-all-light.jpg" width="24%" alt="Tasks on the phone">
  <img src="docs/images/phone-mine-dark.jpg" width="24%" alt="History on the phone">
</p>

## Features

- **Desktop widget** on the Mac with every open task and its due date. Filter by Today, Tomorrow or Next week, drag to reorder.
- **Colours** for urgent and important tasks.
- **Calendar**, and a **yearly heatmap** of finished tasks. Pick a day to see what you did.
- **Quick entry** by typing or speaking: `Submit the report friday 6pm`.
- **Android app** with the same features and two home-screen widgets.
- **Sync** between the two on the same Wi-Fi. Changes made apart are merged.

Needs macOS 14 or later and Android 8 or later. Either app also works on its own.

## Download

Get the files from the [latest release](https://github.com/anshu-l/grove/releases/latest). Grove is free to use.

### Mac

1. Open `Grove-<version>-mac.dmg` and drag **Grove** onto **Applications**.
2. Open it. macOS blocks it the first time, because it is not signed with a paid Apple certificate.
3. Go to **System Settings → Privacy & Security**, scroll down and choose **Open Anyway**.

For voice, turn on **System Settings → Keyboard → Dictation**.

### Android

There are two builds of the same app:

| File | Size | |
|---|---|---|
| `Grove-<version>-android-recommended.apk` | about 14 MB | **Recommended.** The same code as the build used on a real phone |
| `Grove-<version>-android-small.apk` | about 3 MB | Optimised to save space. Newer and less tried |

1. Download one on the phone and open it.
2. Allow your browser to "install unknown apps" when asked. If Play Protect warns about an unknown developer, choose **Install anyway**.
3. On Samsung phones, turn **Auto Blocker** off while installing, then on again.

`SHA256SUMS.txt` in the release lets you check the downloads: `shasum -a 256 <file>`.

## Pair

1. Connect both to the same Wi-Fi.
2. On the Mac, choose **Pair a phone**.
3. On the phone, choose **Pair with a Mac** and scan the code.

The code is the key to your tasks, so do not share a picture of it. After pairing, changes sync by themselves, including ones made while one side was closed or away.

## Use

| On the Mac | |
|---|---|
| **Option + G** | Bring the widget forward; again to send it back |
| Drag a task | Change its priority |
| Right-click a task | Colour, date, delete |
| **+** | Add a task |
| **Tasks / Calendar / Mine** | All tasks, month view, your history |

A new install opens at login; change this in Settings. On the phone the bottom bar has the same **Tasks / Calendar / Mine**, and tasks can be dragged inside the app. Home-screen widgets cannot be dragged.

## Privacy

- Tasks stay on your two devices and travel directly between them, encrypted (AES-256-GCM).
- Others on the same network can see that a Mac runs Grove, and the Mac's local host name. They cannot read anything.
- Voice uses the speech recognition built into your Mac and phone. Where a language is not available on the Mac, Grove asks before sending speech to Apple.

## Good to know

- Some office, college and café networks stop devices from seeing each other. A phone hotspot works.
- On Samsung phones, add Grove to **Battery → Never sleeping apps** so it keeps syncing.
- To save battery, the phone stops listening for a Mac it has not reached for a day. Open Grove to sync again.
- The app is in English. It understands dates and times typed in English, Hindi or a mix, and reads `12/1` as 12 January.
- Tested on an Apple silicon Mac with macOS 15. The Intel build has not been tried.
- There are no automatic updates: download the new release and install it over the old one.

## Build from source

The Mac app needs only the Command Line Tools (`xcode-select --install`):

```sh
git clone https://github.com/anshu-l/grove.git
cd grove/mac && ./build.sh          # dist/Grove.app and dist/Grove.dmg
```

The Android app needs JDK 17 and the Android SDK (`platforms;android-37.1`, `build-tools;36.0.0`):

```sh
cd grove/android && ANDROID_HOME=<sdk path> ./gradlew :app:assembleDebug
```

Tests:

```sh
cd core && npm test                                         # shared rules (Node 22+)
cd mac && ./check.sh                                        # Mac app
cd android && ./gradlew :core:test :app:testDebugUnitTest   # Android app
```

[`SPEC.md`](SPEC.md) describes the behaviour; both apps are tested against the cases in `core/fixtures`. More detail: [Mac](mac/README.md), [Android](android/README.md).

## Licence

Copyright © 2026 Anshul. Free to download and use. You may read the code and build it for yourself, but not redistribute it, publish changed versions or remove the author's credit. See [LICENSE](LICENSE).
