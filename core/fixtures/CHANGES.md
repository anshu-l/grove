# Changes after READY

## 2026-12-27: sync version 2 (same Wi-Fi, no server)
- `crypto.json` is new: no token, no record keys; request and reply bodies with AAD `req` and `res:<rid>`; pair link v2.
- `sync.json` is new.
- `merge.json`: four cases added, all older ones unchanged. The conflict rule is written out again in the README: it looks at the device in the stamp, at copied
  values, and at `winner.b != loser.t`. Which value wins has not changed, only when a note appears.
- `repeat.json`, `today.json`, `hlc.json`, `parse.json`, `split.json`, `words.json`: unchanged.
- README, **behaviour change**: hide the ids from `extraOccurrences`, never delete them. Random tests found a series that ended for good: one device deleted
  the double while another undid the completion. The cases in `repeat.json` are unchanged.
- README: on a reply, find the dirty fields before updating `known`. The other order lost the note about an edit that did not win.
