// Random days with one Mac and three phones: lost calls, repeats, restarts, wrong clocks.
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { val } from '../src/merge.js'
import { extraOccurrences } from '../src/repeat.js'
import { Mac, Phone } from '../src/store.js'
import { moveToToday } from '../src/today.js'
import { toLocal } from '../src/dates.js'

const WATCHED = ['title', 'notes', 'start', 'deadline']
const plain = x => JSON.parse(JSON.stringify(x))

function world(seed, { deletes = true, backups = false, phones: many = 3 } = {}) {
  let s = seed
  const rnd = n => { s = (s + 0x6d2b79f5) | 0; let t = Math.imul(s ^ (s >>> 15), 1 | s); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) % n }
  const pick = list => list[rnd(list.length)]
  let now = Date.parse('2026-12-27T04:30:00Z'), count = 0
  const log = new Map() // `${id} ${field}` -> Map(t -> { v, saw, by })
  const shown = new Set() // notes that were on screen when the user wrote that field again
  const skew = [0, 0, -7 * 60e3, 26 * 3600e3]
  const nodes = [Mac, Phone, Phone, Phone].slice(0, many + 1).map((K, i) => {
    const options = { device: String(i + 1).repeat(8), clock: () => now + skew[i], tz: 'Asia/Kolkata', epoch: 'e0' }
    return { i, K, options, store: watch(new K(options), i), undo: [], saved: null }
  })
  // The oracle: every stamp ever written, and which stamp its author was looking at.
  function watch(store, i) {
    const note = (id, before, after, copied) => {
      for (const [n, x] of Object.entries(after.f)) {
        if (before?.f[n]?.t === x.t) continue
        const key = `${id} ${n}`
        if (!log.has(key)) log.set(key, new Map())
        if (!log.get(key).has(x.t)) log.get(key).set(x.t, { v: x.v, saw: before?.f[n]?.t, by: i, copied })
      }
    }
    for (const name of ['write', 'put']) {
      const real = store[name].bind(store)
      store[name] = (a, ...rest) => { const id = a.id ?? a, before = store.get(id); for (const [n, x] of Object.entries(store.rows.get(id)?.notes ?? {})) shown.add(`${id} ${n} ${x.t}`); const r = real(a, ...rest); note(id, before, store.get(id), name === 'put'); return r }
    }
    return store
  }
  const restart = (n, state = n.store.save()) => { n.store = watch(new n.K({ ...n.options, state }), n.i); n.undo = [] }

  function act(n) {
    const st = n.store, tasks = st.all().filter(r => r.type === 'task' && val(r, 'deleted') !== true), id = tasks.length && pick(tasks).id
    const day = d => toLocal(n.options.clock() + d * 864e5, 'Asia/Kolkata')
    const kind = rnd(12)
    if (kind < 2 || !id) {
      const rule = pick([null, null, { every: 'day', n: 1 }, { every: 'day', n: 3 }, { every: 'week', n: 1, days: [1, 4] }, { every: 'month', n: 1, day: 31 }])
      const nid = `task-${++count}`
      st.write(nid, { title: `T${count}`, start: day(rnd(3) - 1).slice(0, rnd(2) ? 10 : 16), ...(rule && { repeat: rule }) })
      if (rnd(3) === 0) st.write(`step-${count}`, { task: nid, title: 'step', rank: 1 }, 'step')
    } else if (kind < 5) st.write(id, pick([{ title: `v${++count}` }, { notes: `v${count}` }, { deadline: day(rnd(9)).slice(0, 10) }]))
    else if (kind === 5) st.write(id, { prio: rnd(2), rank: rnd(9) })
    else if (kind < 8) { if (!val(st.get(id), 'done')) n.undo.push(st.complete(id)) }
    else if (kind === 8) { if (n.undo.length) st.undo(n.undo.pop()) }
    else if (kind === 9) st.editOne(id, { start: moveToToday(val(st.get(id), 'start'), day(0)) })
    else if (kind === 10) { if (deletes) { if (rnd(2)) st.write(id, { deleted: true }); else if (val(st.get(id), 'repeat')) st.skip(id) } }
    else { const step = st.all().find(r => r.type === 'step'); if (step) st.write(step.id, { done: '2026-12-27T05:00:00Z' }, 'step') }
  }
  const mac = nodes[0], old = []
  function call(n, faults) {
    const req = plain(n.store.request())
    n.saved = n.store.save()
    if (faults && rnd(6) === 0) return false // request lost
    if (faults) old.push(req)
    const reply = plain(mac.store.answer(req))
    if (faults && rnd(8) === 0) mac.store.answer(plain(pick(old))) // someone replays an old request
    if (faults && rnd(6) === 0) return false // reply lost
    if (faults && rnd(10) === 0) { restart(n, n.saved); return false } // the app was killed before saving
    if (faults && rnd(4) === 0) act(n) // the user did something meanwhile
    const again = n.store.apply(req, reply)
    return again
  }
  let backup = null
  for (let k = 0; k < 160; k++) {
    now += rnd(5) === 0 ? rnd(30) * 3600e3 : rnd(600e3)
    const n = pick(nodes)
    if (rnd(5) < 3) act(n)
    else if (n !== mac) call(n, true)
    if (rnd(25) === 0) restart(pick(nodes))
    if (backups && k === 60) backup = mac.store.save()
    if (backups && k === 90) { restart(mac, backup) }
  }
  now += 3600e3
  let rounds = 0
  const phones = nodes.slice(1)
  if (backups) for (const p of phones) p.store.cursor = '' // the daily full exchange
  for (let busy = true; busy;) {
    busy = false
    for (const p of phones) {
      const before = p.store.save()
      while (call(p, false)) assert.ok(++rounds < 500, 'the exchange must end')
      if (p.store.save() !== before) busy = true
    }
    assert.ok(++rounds < 500, 'the exchange must end')
  }
  return { nodes, log, seed, shown }
}

const table = st => Object.fromEntries(st.all().sort((a, b) => (a.id < b.id ? -1 : 1)).map(r => [r.id, Object.fromEntries(Object.keys(r.f).sort().map(n => [n, r.f[n]]))]))

function check({ nodes, log, seed }, { lost = false } = {}) {
  const [mac, ...phones] = nodes, want = table(mac.store), tag = `seed ${seed}`
  for (const p of phones) { assert.deepEqual(table(p.store), want, tag); assert.equal(p.store.waiting().length, 0, tag) }
  for (const [key, writes] of log) {
    const [id, field] = [key.slice(0, key.lastIndexOf(' ')), key.slice(key.lastIndexOf(' ') + 1)]
    const top = [...writes.keys()].sort().at(-1), final = want[id]?.[field]
    if (lost) { // a Mac write that no phone had seen is gone with the old Mac; what a phone wrote is not
      const ours = [...writes].filter(([, w]) => w.by > 0).map(([t]) => t).sort().at(-1)
      if (ours) assert.ok(final && final.t >= ours, `${tag}: ${key} from a phone is gone`)
      continue
    }
    assert.ok(final, `${tag}: ${key} is gone`)
    assert.equal(final.t, top, `${tag}: ${key} is not the latest write`)
  }
}

/** Notes: with one phone the author of a losing edit is told; with more, somebody is. Counts notes with and without a real clash. */
function checkNotes({ nodes, log, seed, shown }) {
  let clashes = 0, needless = 0
  for (const n of nodes) for (const [id, row] of n.store.rows) for (const field of WATCHED) {
    const writes = log.get(`${id} ${field}`)
    if (!writes) continue
    const seenBy = t => { const out = new Set(); while (t && !out.has(t)) { out.add(t); t = writes.get(t)?.saw } return out }
    const final = row.rec.f[field], before = seenBy(final.t)
    const unseen = [...writes].filter(([t]) => !before.has(t))
    const mine = [...writes].filter(([, w]) => w.by === n.i && !w.copied).sort().at(-1)
    if (row.notes[field]) { if (unseen.length) clashes++; else needless++ }
    if (mine && !before.has(mine[0]) && mine[1].v !== final.v && ![...before].some(t => writes.get(t)?.v === mine[1].v)) {
      const told = nodes.length === 2 ? row.notes[field] : shown.has(`${id} ${field} ${mine[0]}`) || nodes.some(x => x.store.rows.get(id).notes[field])
      assert.ok(told, `seed ${seed}: ${n.i} is not told that its ${field} of ${id} lost`)
    }
  }
  return { clashes, needless }
}

test('random days end with the same tasks everywhere and the latest write of every field', t => {
  let clashes = 0, needless = 0
  for (let seed = 1; seed <= 400; seed++) { const w = world(seed); check(w); const n = checkNotes(w); clashes += n.clashes; needless += n.needless }
  t.diagnostic(`${clashes} notes about real clashes, ${needless} needless`)
  assert.ok(clashes > 50, 'the runs must contain real clashes')
  // A lost reply followed by two edits elsewhere cannot be told from a clash; then a note is the safe side.
  assert.ok(needless * 50 < clashes, 'needless notes must stay rare')
})

test('one Mac and one phone: the same, and whoever loses an edit is told', () => {
  let clashes = 0
  for (let seed = 5001; seed <= 5600; seed++) { const w = world(seed, { phones: 1 }); check(w); clashes += checkNotes(w).clashes }
  assert.ok(clashes > 50)
})

test('without deletes every repeating series keeps an open occurrence', () => {
  for (let seed = 1001; seed <= 1200; seed++) {
    const w = world(seed, { deletes: false })
    check(w)
    const all = w.nodes[0].store.all(), hidden = extraOccurrences(all), series = new Map()
    for (const r of all) if (r.type === 'task' && val(r, 'repeat')) {
      const s = val(r, 'series') || r.id
      series.set(s, (series.get(s) || 0) + (val(r, 'deleted') !== true && !val(r, 'done') && !hidden.includes(r.id) ? 1 : 0))
    }
    for (const [s, open] of series) assert.ok(open >= 1, `seed ${seed}: series ${s} stopped`)
  }
})

test('the Mac comes back from an old backup: after a full exchange all agree again', () => {
  for (let seed = 2001; seed <= 2100; seed++) check(world(seed, { backups: true }), { lost: true })
})
