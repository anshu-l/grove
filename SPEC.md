# Grove: build spec

One personal task list on a Mac and an Android phone. Glance at the next deadlines, say several tasks at once, trust what either device shows. Free for anyone to install: nothing here may assume one particular person, phone or account.

This merges two sources: `../Grove-design-brief.pdf` (structure, voice, glass, data rules) and `../todo-prototype.html` (Next task, free-time gaps, overdue row, chips, undo). Where they differ, this file wins.

Spec version 3.

**`core/fixtures/README.md` wins over sections 4 to 6 where they differ.** Testing found gaps in this file; the main corrections: a stricter conflict rule (no false notes); copied steps of a repeating task keep their own step id; copies keep their source stamps; doubles of a repeat are hidden, never deleted; a start-only task from an earlier day shows as "planned for 25 Dec", not as overdue; `hello` is the phone's device id; never pair from an opened link without asking; send records only to an address that has already proved it is the Mac; erasing tasks on the Mac also makes a new secret; one full exchange a day.
The Bonjour service name is "Grove" plus random characters, never the computer's or owner's name. The id lets someone on the same public Wi-Fi recognise that the same Mac is there, but not read anything: accepted for v1, documented.

## 1. Decisions

| Question | Decision | Why |
|---|---|---|
| Mac | Native Swift: AppKit + SwiftUI. Menu bar app, panel, desktop widget. macOS 14+ | Real blur, small, fast. Builds with Command Line Tools, no Xcode |
| Mac desktop widget | Our own borderless window at desktop level, not WidgetKit | WidgetKit does not let an app choose its glass, and needs Xcode. Ours blurs the real wallpaper live and can tick, scroll and listen |
| Android | Native Kotlin, Compose, home-screen widgets, SQLite. minSdk 26 | Widget quality, alarms and offline work |
| Chrome side panel | Not in v1. Menu bar panel + global shortcut do the job in every app | Fewer surfaces. `core/` stays plain JS so a panel can be added |
| Sync | Direct between the devices on the same Wi-Fi, encrypted. Pair by QR code. No server, no account | Owner's choice. Nothing to host, no cost, tasks never leave the two devices |
| Not paired | App is fully usable on one device | Sync is never a gate |
| Fonts | System font on each platform | Looks native, scales with accessibility settings |

## 2. Look

Calm, precise, quiet. No streaks, no sparkles, no glow, no gradients behind text, no decorative motion.

Tokens (light / dark): background `F6F5F0`/`111714`, surface `FFFFFF`/`1C2521`, ink `17211C`/`EEF4F0`, muted `4F5E56`/`A6B5AC`, line `DDE3DE`/`2E3A34`, accent `1A6650`/`6FC3A0`, on-accent `FFFFFF`/`0E1A15`, accent-soft `DFF0E8`/`1F3B30`, attention `A03F0E`/`F2A67E`. Accent = the one main action. Attention = overdue, high priority, delete. Never colour alone: pair with a word or an icon.
Spacing 4 8 12 16 20 24 32. Corners: control 10, card 16, widget 22, sheet 24, always continuous. Text contrast at least 4.5:1. Targets 28 pt Mac, 48 dp Android.

**Glass** (Mac widget, Mac panel, Android widgets only; app pages are solid):
- The brief's mockups look cheap because of the diagonal streak, thick white bevel, milky wash and halo at the corners. Do none of these.
- Order: live blur of what is behind; one even tint (light: white about 55%, dark: `0F1714` about 50%), raised until text passes 4.5:1 on any wallpaper; one 0.5 pt inner hairline, slightly brighter along the top edge; one soft wide low-opacity shadow. Nothing else.
- Depth comes from restraint: ink text is solid, secondary text is muted, rows have no dividers in widgets.
- Reduce Transparency / Increase Contrast on: solid surface, visible border.
- Android launchers cannot blur behind a widget: use an even translucent surface (about 82%) with the same hairline, plus a Solid option. Do not fake blur with a picture.

## 3. Screens and behaviour

**Today** (the home of both apps): title, date, `...` (More); overdue row if any ("2 overdue", Move to today); the Next task slightly emphasised with Start; remaining rows with title, small detail, time at right; quiet "1 h free" label between timed tasks when the gap is 30 min or more; Any time; capture field with microphone pinned at the bottom. Today = tasks planned for or due today, plus overdue. A start-only task never gets an invented deadline.
**More**: Search, Upcoming, All tasks (filter by list, priority, when), Done, Reorder today, Lists, Settings, and a sync line.
**Details**: title, notes, When, Duration, Deadline, List; "More options": Priority, Reminder, Repeat; Steps; Delete. Edits save as you go; no Save button.
**Quick add**: one line, live chips for what was understood; tapping a chip changes or removes it, and removing puts the original words back in the title.
**Voice**: Listening (live words, clear recording state, Finish, Cancel, Type instead) then Review ("3 new tasks", edit title or time, remove one, Speak again, Add 3 tasks). All saved together; Cancel saves nothing. English, Hindi and mixed. On-device recognition when available; otherwise explain in one sentence that audio goes to Apple/Google and ask first. Never store audio.
**Start**: opens the task with its steps and a simple timer (pause, +10 min, Finish). Leaving keeps it running; Today shows "Now".
**Undo** for 6 s after complete, delete, move, add. Undo restores the same record.
**Empty states** differ: nothing planned / all done / still loading.
**Widget**: heading "Due today" or "Deadlines", microphone, rows sorted by deadline: overdue first with date, then nearest. Times shown are deadlines only. Compact 5 rows, large 7 with weekday for later days. Ellipsis on titles, never on times. Tick works on Mac and on the large Android widget; the compact Android widget opens the app. Heading opens the full list. Hide a list from widgets (list setting). Offline or stale: one small word, no dashboard.
**Reminders**: anchored to start or deadline, and the wording says which ("10 min before start"). Actions Done, Snooze 10 min. Completing or changing time cancels stale alerts. The phone alerts by default; Mac alerts are a setting (default on when not paired). Quiet hours setting, default off.
**Settings**: Sync (pair, status, unpair, erase), Reminders, Voice language, Widget, Appearance, Export / Import JSON.
Keyboard on Mac: global shortcut opens the panel with the capture field focused (default option+shift+space, changeable; macOS already uses ctrl+opt+space for typing languages), arrows, space = tick, return = open, cmd+Z, esc. VoiceOver and TalkBack labels everywhere.

First run on both: one screen, one sentence, straight into Today. No sample tasks added to the real list. Permissions are asked only when first needed.

## 4. Data

Record: `{ id, type: "task"|"step"|"list", f: { name: { v, t, b } } }`. `v` value, `t` the HLC of the write, `b` the HLC it replaced as last synced (`""` if none).
HLC string, compared as text: 13-digit ms, `-`, 4 hex counter, `-`, 8 hex device id.

- task: `title notes list prio(0|1) start duration(min) deadline repeat reminders[{a:"start"|"deadline",m}] rank done snooze series template created deleted`
- step: `task title done rank deleted`; list: `name rank hidden deleted`
- `start`, `deadline`: local calendar text, `YYYY-MM-DD` or `YYYY-MM-DDTHH:MM`; they follow the wall clock when you travel. `done`, `created`, `snooze`: UTC instants `YYYY-MM-DDTHH:MM:SSZ`. Missing or null = not set. `rank` is a number.
- Ids: random UUID, except the repeat occurrences below.

**Merge**: per field, larger `t` wins; keep that field's `b`. Commutative, idempotent. Delete is only the `deleted` field, so an old edit never revives a task and Undo does (`deleted:false`).
**Conflict**: for title, notes, start, deadline: if both sides differ in value and neither `b` equals the other's `t`, keep the losing value locally and show in Details "Also changed on your other device: 9 pm. Use this". Using it is a normal write.
**Several local edits before sync** keep the first `b`.

**Repeat**: `{every:"day"|"weekday"|"week"|"month", n, days?:[1..7 Mon=1], day?}`. `series` = id of the first task. Completing or skipping an occurrence creates the next: id `series + ":" + YYYY-MM-DD`, first rule date after this occurrence's date that is not before today, fields copied from `template` if set, else from the task, steps copied unticked with ids `taskId + "/" + n`. Same id on both devices, so no duplicates, and missed days do not pile up. Month: clamp to the last day but remember `day`. Undo of a completion deletes the created occurrence. An edit is saved as "Only this one" (originals go to `template`) and the undo message offers "Apply to future ones too", so an unanswered question can never lose it. Deleting asks "Only this one" (skip) or "This and future".

**Move to today** changes `start` only (keeps time of day if still ahead, else date only). A passed deadline stays shown as overdue until resolved.

## 5. Sync (changed: same Wi-Fi only, no server)

The owner chose direct sync between the two devices on the same network. There is no relay, cloud or account. **Changes made while apart are kept on each device; the moment both are on the same Wi-Fi they exchange them by themselves and both widgets redraw. Nobody presses a button.**

**Roles**: the Mac app listens; phones connect to it. Several phones may pair with one Mac.
**Secret**: 32 random bytes `S` made on the Mac, moved by QR code. HKDF-SHA256, empty salt: `grove/space` (16 bytes, hex: space id), `grove/enc` (32: AES-256-GCM key).
**Pair link**: `grove://pair?v=2&s=<base64url S>&h=<ip,ip>&p=<port>&n=<url-encoded Mac name>`. Base64url has no padding. `h`/`p` are hints only.
**Finding each other**: Bonjour/mDNS `_grove._tcp`, TXT `id` = first 16 hex of the space id, `v=2`. The Mac keeps one port if free, otherwise picks another; Bonjour carries the truth. If discovery finds nothing, the phone tries the last address that worked, then the hints, then the network gateway (Mac or phone sharing its hotspot). Another Grove on the same Wi-Fi has another id and is ignored.

**One call**: `POST /v2/{space id}`, body = base64url(nonce 12 + ciphertext + tag 16), AES-256-GCM, AAD `req`. Plaintext: `{rid, since, records:[...], wait, name, hello}`. `rid` random; `since` = the Mac cursor the phone has fully applied; `records` = the phone's dirty records (max 200 a call); `wait` = seconds to hold when there is nothing new (0 to 25).
Reply 200, sealed the same way with AAD `res:` + rid: `{records:[...], cursor, more, now}`. Unknown space or a body that does not decrypt: 404 with an empty body. Body limit 2 MB, a few connections, short timeouts.
- The Mac merges received records in one transaction, then answers with every record whose local `seq` > `since` (200 at a time, `more` when there are others). `seq` is a counter in the Mac store, raised on each stored change. A merge that changes nothing does not raise it, so there is no echo.
- The phone clears a dirty mark only if the record has not changed since it was sent, applies the reply and saves `cursor` in the same transaction.
- Merge is commutative and idempotent, so lost replies, repeats and replays are harmless. A restored or reset Mac store has a new `epoch` (sent in `cursor` as `epoch:seq`); on an unknown epoch both sides exchange everything.
- `now` far from the phone clock (over 5 min): HLC still orders correctly, show a hint once.

**When the phone syncs**: joining any Wi-Fi (`ConnectivityManager` with a `PendingIntent`, so it works when the app is not running, plus WorkManager with a network constraint as a second path); the Mac appearing on the network (Bonjour), for example when it wakes; every local change, in the app, widget or a notification; app open; every 15 min on Wi-Fi as a safety net. While the app is open it holds the call with `wait`.
**Instant updates** (setting, offered right after pairing, on by default, plainly explained): a foreground service of type connectedDevice with a silent, minimal notification that holds the call only while the paired Mac is reachable and idles otherwise. Without it Android gives no way to wake the phone for a change made on the Mac, so the widget may lag up to 15 min or more in Doze. Say so in the setting.
**When the Mac syncs**: always listening while paired; re-advertises on wake and on network change; answers waiting calls at once on a local change.
**Widgets redraw** on both sides right after a transaction that changed something they show, and not otherwise.

**Status, honest on both sides**: "Up to date, 2 min ago"; "3 changes waiting. They will sync when your phone is on this Wi-Fi" (the Mac knows this from the `since` each phone last sent); "This Wi-Fi blocks devices from seeing each other" when the phone is on Wi-Fi and the Mac was not found for a while, suggesting a hotspot (common on college, office and cafe networks). Never "Synced" just because a network exists.
**Unpair**: from the Mac, make a new secret, which cuts off all phones; from the phone, forget the secret. Either way tasks stay on the device, with a separate, clear erase option.
Secrets live in the Keychain / Android Keystore-wrapped storage; excluded from export and from cloud backup.

## 6. Understanding text

`parse(text, now, locale) -> {title, start?, deadline?, duration?, prio?, list?, repeat?, spans[]}` and `split(text) -> [text]` for voice. Deterministic, offline, same results in JS, Swift and Kotlin: `core/fixtures/*.json` is the judge.
- Dates: today, tonight, tomorrow/tmrw, day after, weekdays (next occurrence), "next monday", "in 3 days", 12 jan, 12/1 (day first), aaj, kal (always tomorrow for a to-do), parso, Hindi weekdays, and Devanagari forms.
- Times: 6pm, 6:30 pm, 18:00, "at six", "6 baje", "subah/dopahar/shaam/raat 8 baje", noon, midnight. No am/pm: pick the next sensible time from 07:00 to 21:59 and mark the span `guess:true`, so the interface shows it as a suggestion.
- A plain time is `start`. "by/due/before/deadline ..." and "... tak" give `deadline`.
- Duration: "for 30 min", "45m", "1h", "1.5 hours", "aadha ghanta". Priority: high, urgent, important, `!`, zaroori. List: `#name`. Repeat: every day/daily/roz, every monday, weekdays, weekly, monthly, every 2 weeks, "every month on 1".
- Priority words count only at the start or end, or next to other details, so "buy high chair" keeps its title.
- A time with no date that has passed today means tomorrow. Nothing understood: the whole text is the title.
- split: commas, "and", "then", "aur", "phir", full stops, but only where both sides look like tasks, so "buy milk and eggs" stays one. A date said once carries on to later tasks with a time and no date.

## 7. Rules for everyone working on this

- Own only your folder. Do not edit this file: report disagreements.
- Write nothing outside your folder and the scratchpad. Never redirect output to other paths such as `/tmp/x`. Delete only what you created. Stop only processes you started.
- No publishing, deploying, pushing, account creation, purchases, or accepting licences. No changes to system settings or privacy permissions.
- No names, emails or keys in code. 8 GB Mac: one heavy build at a time, limited workers.
- Test for real; report what was not tested. Keep code small and plain; few dependencies.

## 8. Widget-first update (version 4)

Asked for by the user from a hand sketch. It adds to the sections above; where they disagree, this wins. **Everything already there stays**, including the menu bar panel and its look.
Data rules: `core/fixtures/deadlines.json` and its README section (colour, order, filters, history, heatmap).

### Mac: the widget is the main way to use Grove
It must be possible to do everyday work without the menu bar panel. One window on the desktop with two sizes.

**Resting (compact), on the desktop behind other windows**
- Title "Deadlines"; filter chips with counts: All, Today, Tomorrow, Next week.
- Rows: colour bar (if coloured), tick, title, due at the right ("5 pm", "Tomorrow", "Wed", "12 Jan", overdue in the attention colour). **Every open task appears**, undated ones at the end, so anything added anywhere shows up here at once.
- Drag a row up or down to reorder, in place. The window itself moves by its header only, never by a row.
- Right-click a row (and a visible control in details): colour (four swatches + none), when, open, delete. Colour must also be reachable without right-click.
- "+" opens an add field inside the widget: typed text with the usual understanding, quick chips Today / Tomorrow / Next week / pick a date, colour swatches. Return adds. Mic beside it.
- "+N more" and the title open the expanded size. Ticking shows Undo in the widget.

**Expanded** (same window grows, stays inside the screen; a collapse button and Esc return)
- Bottom bar: **Tasks**, **Calendar**, **Mine**, and a "+" button.
- Tasks: chips All, Today, Tomorrow, Next week, and Completed (history by day, newest first, can be un-ticked). Rows as above, with drag.
- Calendar: month grid, Monday first, month arrows and "Today"; each day shows up to three dots in task colours (accent when uncoloured) or a count. Picking a day lists its tasks (open and done) and offers "Add on this day". Tasks land on their due day by themselves.
- Mine: two summary boxes (done this month; current streak, best streak), then the **yearly heatmap**: weekdays down, weeks across, month names along the bottom, year arrows, five levels of the accent colour. Picking a day lists what was completed that day, with its deadline and whether it was on time. Month totals below. A small gear gives settings, phone pairing and Quit, so the menu bar is never needed.
- Task details, voice review and settings open inside the expanded widget, reusing the existing pages.

**Option+G** (new default, replaces the old shortcut, changeable): raises the widget above other windows, expanded, with the add field focused. Option+G again, Esc, or clicking elsewhere sends it back to the desktop. If the widget is hidden, Option+G shows it. Saved settings that still hold the old default move to the new one.

**Also**
- Open at login: on by default for a new install, with the switch in settings (the widget should be there after a restart).
- Voice: when macOS Dictation is off, say so plainly with a button that opens Keyboard settings, and "Try again". Show the words as they arrive and the tasks found so far; finish by itself after about 3 s of silence once something was said.
- Storage: keep Grove's folder small: cap and checkpoint the SQLite WAL, compress backups, keep 7. Report the measured size. No images or logs stored.

### Phone
- The same colours (rows, details, capture, both home-screen widgets), a bottom bar **Tasks / Calendar / Mine**, filter chips All / Today / Tomorrow / Next week / Completed on Tasks (the current Today screen stays, as the default view of Tasks), drag in the filtered list, calendar and heatmap as on the Mac. Home-screen widgets order tasks as `list` does and cannot be dragged (Android does not allow it).

### Sync after the Mac was closed
With the phone app closed and both on the same Wi-Fi, opening Grove on the Mac must sync both ways within about 30 seconds, with nothing to tap on the phone (Instant updates on). The same after the phone rejoins the Wi-Fi. Test it: quit the Mac app, write on both sides, reopen, check both stores.
