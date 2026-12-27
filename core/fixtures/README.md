# Fixtures

These files decide what Grove does. JS, Swift and Kotlin must all give the same answers. The reference code is
`../src/*.js`, small and without dependencies. Port it function by function where a rule below leaves a doubt.
`words.json` holds every word list: ship a copy of it in your app and do not retype it.

Compare results as JSON values: key order does not matter, a missing key and `null` are different only where a file shows them so.

**Notation.** Dates `YYYY-MM-DD`, local times `YYYY-MM-DDTHH:MM`, instants `...Z`. `now` is local wall-clock text. All date
arithmetic is on the calendar (never add 86,400 seconds to an instant). Monday = 1. Any local time that a clock change
skips is kept as written; when setting an alarm use the first valid moment after it.

## crypto.json (version 2)
`secretHex` gives `space` (path of the call), `bonjourId` (TXT `id`) and `encKeyHex`. `sealed`: encrypt `plaintext` with `nonceHex` and `aad`, get exactly
`body`. Use a fresh random nonce for every message. Your JSON may order keys differently. Every `mustFail` must be refused.
`pair.build` gives `link`; percent-encode the name except `A-Z a-z 0-9 - . _ ~`. `pair.parse`: hints that are not private IPv4 addresses
(127, 10, 172.16-31, 192.168, 169.254) or not a port are dropped, the link stays good. Name: no control or direction characters, at most 64 characters, `Mac` if
empty. Every `pair.reject` link gives nothing. A name given twice is refused; unknown names are ignored.

## hlc.json
`tick(last, now, device)`: `last` is the largest stamp this device has written **or received**. If `now` > last ms use `now-0000`,
else last ms with counter + 1 (after `ffff`: ms + 1, counter 0). Never correct a stamp that lies in the future. `ascending` must sort as plain ASCII text.

## merge.json
`merge(local, remote, dirty) -> { record, conflicts }`. `dirty` = names of local fields the other side is not known to have (see sync.json).
- Per field, larger `t` wins and brings its own `b`. Equal `t`: larger value as text by code point (null lowest), then larger `b`.
  Keep fields and types you do not know. The record part gives the same result in either order and when repeated.
- Conflict (a note with the losing value), only for title, notes, start, deadline. All of these must hold:
  1. values differ, stamps differ, and the stamps come from different devices (last 8 characters);
  2. either the winner did not know the loser: `winner.b < loser.t`; for a copied winner (`b == t`, see repeat.json) instead: the loser was typed, `loser.b != loser.t`;
     or the loser is local and dirty, `loser.b != winner.t` and `winner.b != loser.t`.
  SPEC's shorter rule reports a false conflict whenever two later edits arrive in one sync. Keep the losing value locally; drop the note when the user writes that
  field or the value becomes the same. With one phone the author of a losing edit always gets the note. With several phones it may appear only on another device.
- `edit`: new `t`; `b` = the replaced field's `t`, or its `b` if that field is dirty, or `""` if there was none.

## repeat.json
- `nextDate(rule, anchor, today)`: first rule date > anchor and >= today. Weeks start on Monday and count from the anchor's week;
  months count from the anchor's month and clamp `day` to the last day.
- `createNext(task, steps, today, t, stored)`: records to write when an occurrence is completed or skipped, `t` = the stamp of
  that same action (use one stamp for `done` and everything here).
  - Source = `template` if set, else the task. `template` holds **all** of title notes list prio start duration deadline
    repeat reminders rank, with null where the original had none. Every "only this one" change, and **Move to today** or a
    snooze to another day on a repeating task, must first set `template` if it is not set.
  - Anchor = date of the source's start, else deadline. Start and deadline move by the same number of days.
  - Copied fields keep the stamp they were copied from (`template`'s stamp when from there; the larger of the two for start and
    deadline), and `b` = that same stamp. So a late copy can never overwrite a newer edit. Null values are not written.
  - `series` and `created` (`<date>T00:00:00Z`) use the zero stamp. `deleted:false` uses `t`. `done` is not written.
  - If the record is already stored, merge the copies into it (larger `t` wins) and write only `deleted:false`.
  - Step id = new task id + `/` + the part of the old step id after its last `/`. (Not a running number: two devices with
    different steps would overwrite each other.) Deleted steps are left out, `done` is not copied.
- Deleting "this and future" deletes every open occurrence of the series, hidden ones too.
- Undo of a completion: `done:null` on the task and `deleted:true` on the created task, one stamp.
- `bothComplete`: merging a and b in either order gives `expect`, without a conflict.
- `extraOccurrences(tasks)`: ids to **leave out of every list, widget and alert. Do not delete them** (that can end the series when another device undoes a completion at the same time). Two devices may complete one occurrence on different days and create
  two dates. Per series, of the open occurrences (id has `:`) keep the latest; list the earlier ones whose fields other than `deleted` all have `b == t`.

## today.json
Tasks are plain values. `today`:
- Rows: start or deadline is today. Time shown: the start's time if start is today with a time, else the deadline's if today with a
  time, else the task goes to `anyTime`. `overdue` on a row: its deadline has passed (a date passes at the end of the day, a time after its minute).
- `overdue` group: not in the rows, and deadline passed (`reason: deadline`) or start before today (`reason: start`, say "planned for 25 Dec",
  not "overdue"). A start-only task from yesterday would otherwise disappear. Order: that date (a date without time last on its day), then tie.
- Tie: priority first, then created, then id (missing last). Timed rows: time, rank, tie. Any time: rank (missing last), tie.
- `next`: first timed row that is not over (start + duration, 30 min if none, > now; a deadline >= now); else first any time; else the last timed row.
- `gaps`: between timed rows, from the latest end so far (deadlines take no time) or now if later, rounded down to 5 min, shown `before` that id from 30 min up.
- `empty`: null, `allDone` (something was finished today in `tz`) or `nothing`.

`deadlineLabel`: past day `25 Dec`; today the time or `Today`; next 6 days `Mon` or `Mon 9 am`; later `12 Jan`. `widget`: open tasks with a deadline, not in a
hidden list, by deadline (a date counts as the end of its day), then tie. `more` = how many did not fit. `moveToToday(start, now)` gives the new start.

## parse.json
`parse(text, at, tz, { ignore }) `. `contexts` give the instant, zone and local time. `spans[].start/end` are UTF-16 offsets (Kotlin/JS native, Swift `utf16`).
`guess:true` = the time was not said clearly; show it as a suggestion. `ignore` = ranges whose words are never recognised: when the user removes a
chip, parse again with that range added and the words are back in the title.

**Words.** Split on whitespace; `3-4pm` becomes `3`, `-`, `4pm`. A chunk of only `!` is the word `!`. Strip `("'[{` and curly openers in front and
`.,;:!?)"'’”]}।…` behind. Fold for matching: lower case, Devanagari digits to 0-9, drop nukta (U+093C, U+0958-095F to the base letter), U+0901 to U+0902, `’` to `'`.

**First pass**, left to right, first match wins, consumed words are skipped: `!` / `#list` (not only digits, first one only) / repeat / when / duration / "high priority".
- *Repeat*: `every|har` + [other = 2 | number] + day, week, month, weekday(s), weekday names joined by "and"/comma, or a part of the day; `roz`, `everyday`, `on weekdays`. Tail: `on [the] 1` for months, `5 tarikh`, `on monday` for weeks.
- *When*: optional prefix (`deadlinePrefix` = deadline; `startPrefix`), then the first that fits:
  1. `in|after` N min/hours/days/weeks/months, or N ... `baad`. Minutes and hours are added to the instant, days and more to the calendar.
  2. range `3 to 4 pm`, `5 se 6 baje`: one side must be a clear time. Gives start and duration.
  3. date: `day after [tomorrow]`; relativeDays; `next X` = X in the next Monday-to-Sunday week; weekday = the next one after today, never today; ISO; `12/1[/27]` day first (1/2, 1/3, 2/3, 1/4, 3/4, 24/7 only after a prefix); `12 jan`, `12th of jan 2027`, `jan 12`; `5 tarikh`; `the 5th` only after a prefix. No year: next such date, today included. Impossible dates are not dates. `sat` and `sun` need a prefix, or a time next to them.
  4. clock: `6pm`, `6:30 pm`, `18:00`, `half past six`, `6 baje`, `saade 6`, `6 o'clock`. A bare hour only after at/by/@/due/deadline and not before a word in `notHourNext`; after other prefixes only if a comma, the end or another time word follows. `6.30` needs a prefix, am/pm or baje. `noon` = 12:00 and `midnight` = 23:59 of that day, only after a prefix, next to a date, or last.
  5. `tonight` = today + night. Part of the day: after `in the`, `this`, any prefix, next to a date, before a time, or followed by `ko`.
  Then a suffix: `tak`, `se pehle` = deadline; `ko ka ke ki mein se`, `ke liye` are swallowed.
- *Duration*: `[for] 30 min`, `45m`, `1h30m`, `1 hour 30 min`, `half an hour`, `aadha|dedh|dhai ghanta`; 1 to 1440 min; not after `every`, not before `before|early|late|pehle`.
- Two dates joined by a word in `joiners` ("today and tomorrow") are both left alone.

**Second pass** (repeat until nothing changes), words that count only in the right place: `daily weekly fortnightly monthly weekdays` at the end or touching a detail; `priority` words at the start, the end or touching a detail, never after `not`; `high` only if the end, a detail or (at the start) punctuation follows it.

**Joining.** Neighbouring when-items form one group while each brings a new part (date, clock, part of day). A deadline suffix closes the group; a prefix with another role starts a new one. Per role, later groups fill only empty parts; a group that would repeat a part stays in the title.

**Time.** am/pm, 24-hour and `0X:00` are exact. Morning: as am. Afternoon: 12 and 1-7 pm. Evening: pm. Night: 6-11 pm, 12 = 23:59, 1-5 = after midnight, the next date. Otherwise a guess: of h and h+12, those within 07:00-21:59.
- No date: the first one after now today, else the first one tomorrow. Date is today: the first after now, else the last. Other date: the first.
- Part of the day alone is a guess: 09:00, 14:00, 18:00, 20:00. If that has passed today and today or evening/night was meant: the date only.
- Deadline time without a date uses the start's date, after the start's time; if that start had no time it is dropped ("tomorrow by 6pm" is one deadline).
- Repeat without a date: the first allowed date from today on whose time has not passed. Weekly fills `days`, monthly fills `day`, from the resulting date.

**Title.** The words not consumed, single spaces, without `, ; : -` and one full stop at the ends. No letter or digit left, or nothing understood: the whole trimmed text.

## split.json
`parts` = `split(text)`; `tasks` = each part parsed. The last date named is carried to later parts that have a time and no date; there the guess is the first time after the previous task's time.
- Cut points: new line always. `. ; ? । !` always, except after a word in `abbreviations` or a single letter, or when one side has only details ("High priority."). Comma and `splitWords` (`phir se` is not one) only when both sides look like tasks. Never inside one detail. Neighbouring cut words count once. The right side reaches to the next cut point, the left side back to the last real cut.
- Looks: take out the details, leading `fillers` and a trailing `hai`. *verb* = at least 2 words left and the first is in `verbs` or the last in `hindiVerbs`. *timed* = at least 1 word and a when-item.
- Both look like tasks: left verb and (right verb, or both timed); or left timed and (right starts with an English verb or is timed). Not when the right is verb + pronoun ("send it"), nor when the left starts with a `shoppingVerbs` word and the right with a `nounVerbs` word not followed by a `determiners` word ("buy milk and water bottles").

## sync.json (version 2)
`scripts`: play `steps` against a Mac store (device `aaaaaaaa`, epoch `e1`, empty) and phone stores (`phone` = `bbbbbbbb`, `phone2` = `cccccccc`, empty); a Mac app uses
the phone's side as given and the other way round. Lists of more than 20 records are shown as `{count, first, last}` (ids). `must` is a readable summary of `end`.
Steps: `write` (with its stamp `t`); `generate` = records `g-0001`... with title `Task 1`...; `macLosesStore` = empty store, epoch given; `macBackup`, `macRestoresBackup`
(`epoch` = the one to take when the Mac notices); `call` = one call of that phone: `request` as built, `hold` = the Mac may hold it when `wait` > 0,
`reply`, `lost` = request or reply never arrives, `meanwhile` = writes on the phone before the reply arrives, `callAgain` = the phone must call again at once.
`end.waiting` = phone records still dirty, `notes` = losing values to show in Details. Order of records in `end`: by id.
`http`: raw calls to a fresh Mac. Everything refused is 404 with an empty body, whatever the reason.

Rules the scripts pin down (SPEC section 5 leaves them open):
- **Per record, per field, keep `known`**: the stamp the other side is known to have. Dirty = own stamp differs from it.
- The Mac counts a record as known as soon as it puts it into a reply. Received fields are known at once, on both sides.
- Phone, on a reply, in one transaction: first note which fields are dirty now, for `merge`'s `dirty` (otherwise a losing edit gets no note); then if the epoch differs from the one it sent, forget every `known`; then set `known` to the stamps it **sent** (not the
  current ones); merge the records; save `cursor`. Then call again if `more` or anything is dirty.
- Phone sends its dirty records in id order. Mac raises `seq` once per record changed, in the order received, and answers in `seq` order, without the records that are
  equal to what this very request brought. `cursor` = last seq looked at if `more`, else the current seq.
- `since` = `""` at first. Another epoch: from 0. Same epoch but seq larger than the Mac's: the Mac's store went back in time, so it takes a new random epoch, from 0. Decide this before merging.
- Hold only if the request brought nothing and the phone is up to date. Never hold a request whose `rid` was seen before. One held call per phone: a new one ends the older.
- `hello` = the phone's 8-character device id (the last part of its stamps). `name` can be the same on two phones. A missing or odd `hello` is not an error.
- Messages: at most 200 records and about 1,000,000 bytes of JSON; with one large record, that one alone. Limit notes to 100,000 characters in the interface.
- Skip a record that is not well formed, keep the rest. Keep unknown fields and types.

Safety:
- Never pair straight from a link another app or a web page opened: show the Mac's name and ask, "Combine the tasks on this phone with Study Mac?".
- When trying hints, the last address or the gateway, call first with no records and `wait` 0, and give up after 3 s so that a dead hint does not hold up the next one. Send records only to an address that has answered with a reply you can open.
- A replayed request must not change "last seen" or the waiting count: skip status updates for a known `rid`, and never move a phone's position back within an epoch.
- "Erase tasks" on the Mac must make a new secret too. Otherwise a paired phone, or a replayed old message, brings the tasks back.
- Check method and path before reading a body, stop reading at 2 MB, close slow senders, and slow down an address after repeated refused calls.
- Once a day let the phone send `since: ""`. It costs little and repairs anything a restored backup made the two miss.

Stand-ins for testing: `node dev-mac.mjs` prints a pair link; `node dev-phone.mjs "<link>" list|add|done|sync|watch`. See the top of each file.

## deadlines.json
The Deadlines list, its filters, dragging, history and heatmap. Reference code: `../src/deadlines.js`.
- Two task fields. `color`: `red` (urgent), `orange` (important), `blue`, `green`, or null. `order`: a number, set only by dragging in the Deadlines list. `color` is copied to the next
  occurrence of a repeating task, from the task itself and never from `template`; `order` is not copied. Neither is part of "only this one".
- Due = deadline, else start. A date without a time counts as the end of its day. Filters are exclusive: Today (overdue, earlier, today), Tomorrow, Next week (2 to 7 days ahead).
- `move` gives the `order` values to write after a drag. `rows` is the whole list, `visible` the ids on screen.
- Heatmap days are local days. Leave out `extraOccurrences` before all of this.
