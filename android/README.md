# Grove for Android

One personal task list: what is due on the home screen, new tasks by voice or one typed line, a calendar, a yearly heatmap of what you finished, and direct sync with a Mac on the same Wi-Fi. Kotlin, Jetpack Compose, plain SQLite. Android 8 and later.

- `core/`: the rules, without Android: records, clock, merge, repeats, what Today shows, understanding text, encryption and the sync exchange. Judged by the shared fixtures in `../core/fixtures`.
- `app/`: storage, screens, widgets, reminders, speech, finding the Mac.

## Use

- **Tasks** opens with the plan for today. The chips above it show All, Tomorrow, Next week and Completed. In All, Tomorrow and Next week, hold a task and drag it to change the order; the home-screen widgets and the Mac follow it.
- **Calendar** puts every task on the day it is due. Pick a day and type: a task that names no day of its own lands there.
- **Mine** counts what you finished. Tap a square of the year to see that day, each task with its deadline and whether it was met.
- **Colours**: red for urgent, orange for important, blue and green as you like. Choose one while typing or in a task.
- Everything else (lists, search, reminders, sync, settings) is under the three dots.

## Build

Needs JDK 17 and an Android SDK with `platforms;android-37.1` and `build-tools;36.0.0`. Put the SDK's place in `local.properties` (`sdk.dir=...`) or in `ANDROID_HOME`.

    ./gradlew :core:test                 # rules, all shared fixtures, and real HTTP against ../core/dev-mac.mjs (needs node)
    ./gradlew :app:testDebugUnitTest     # storage and widgets, and a picture of every screen into shots/
    ./gradlew :app:assembleDebug         # app/build/outputs/apk/debug
    crosstest/run.sh <empty folder> [Grove.app]   # this app's sync against the real Mac app, on a Mac with Swift

`dist/Grove.apk` is signed with the debug key of the Mac that built it, which is fine for trying it out: allow "install unknown apps" for the app you open it with. An update only installs over a build with the same key.

### Before sharing it widely

Make your own release key once, keep it and its password safe and out of this folder, and sign every release with it. Whoever loses the key can never update the app again.

    keytool -genkeypair -v -keystore ~/grove-release.jks -alias grove -keyalg RSA -keysize 4096 -validity 10000
    ./gradlew :app:assembleRelease
    $ANDROID_HOME/build-tools/36.0.0/apksigner sign --ks ~/grove-release.jks --out Grove.apk app/build/outputs/apk/release/app-release-unsigned.apk

## When storage goes wrong

A row that cannot be read is skipped and left in the file. A damaged database is renamed to `grove.db-damaged-<time>` and Today says so; pairing again or importing an export brings the tasks back. A file from a newer version of Grove is not opened or changed.

A task takes about a kilobyte. The app keeps no pictures, recordings or logs.

## Permissions

| Permission | Why | When it is asked |
|---|---|---|
| `INTERNET` | The connection to your Mac. The app refuses every address outside the local network. | Not asked by Android |
| `ACCESS_NETWORK_STATE` | Notice that the phone joined a Wi-Fi | Not asked |
| `ACCESS_LOCAL_NETWORK` | Android 17 and later: reach another device on the Wi-Fi | When pairing |
| `CHANGE_WIFI_MULTICAST_STATE` | Hear the Mac's Bonjour announcement while the app is closed | Not asked |
| `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_CONNECTED_DEVICE` | "Instant updates" | Not asked; a switch in Sync |
| `POST_NOTIFICATIONS` | Reminders | With the first task that has a reminder, or when pairing |
| `SCHEDULE_EXACT_ALARM` | Reminders on the minute. Without it they can be a few minutes late. | A link in Settings, Reminders |
| `WAKE_LOCK` | Finish one exchange, 20 seconds at most, when the Mac appears while the phone sleeps | Not asked |
| `RECEIVE_BOOT_COMPLETED` | Set reminders and sync again after a restart | Not asked |
| `RECORD_AUDIO` | Speak tasks | On the first use |
| `CAMERA` | Scan the pairing code. Pasting it works too. | On the first use |

There are no Google Play services, analytics or crash reports, and nothing is included in cloud backups.

## When it syncs

At once: when you change something, open the app, or join a Wi-Fi, and when the Mac appears on it. A look every 15 minutes covers the rest. "Instant updates" (on by default, in Sync) keeps one call to the Mac open, so a change made there shows in the widget within a second or so. Android shows a small silent notification for it, and offers no other way to hear from a device on the local network while an app is closed.

**After Grove on the Mac was closed**, what was added on either side meets by itself within about 30 seconds of opening it again. While the Mac is missing on the current Wi-Fi, "Instant updates" listens for its announcement and asks at its last address every 15 seconds. A sleeping phone does not wake up to ask; the announcement wakes it. Listening costs some battery, so it ends a day after the two last met. After that the phone notices the Mac when it is next in use.

Limits worth knowing:

- **Samsung** puts apps to sleep that you have not opened for a few days, and then neither sync nor reminders run. Add Grove to Settings, Battery, Background usage limits, "Never sleeping apps". The Sync screen links there. Other brands have similar settings under other names.
- Some college, office and cafe networks do not let devices see each other. A phone hotspot that the Mac joins works.
- After a "Force stop" in Android's settings, nothing runs until you open Grove once.
- On a network you share with strangers, they can see that a Grove is there, but not read anything.

## Text on the glass

A widget cannot blur what is behind it on Android, so the surface is one even tint, just dense enough to keep every text at 4.5:1 on any wallpaper. Settings has a solid version.
