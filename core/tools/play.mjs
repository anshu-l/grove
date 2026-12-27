// Plays one script of sync.json. With record=true it fills in what was sent and stored; `must` in a
// script holds the expectations written by hand, checked in both modes.
import assert from 'node:assert/strict'
import { Mac, Phone } from '../src/store.js'

const plain = x => JSON.parse(JSON.stringify(x))
const brief = list => (list.length > 20 ? { count: list.length, first: list[0].id, last: list.at(-1).id } : list)
export const generated = (i, t) => ({ id: `g-${String(i).padStart(4, '0')}`, changes: { title: `Task ${i}` }, t })

export function play(script, record = false) {
  const out = plain(script)
  let mac = new Mac({ device: 'aaaaaaaa', epoch: 'e1' }), saved = null
  const phones = {}
  const on = who => (who === 'mac' ? mac : (phones[who] ??= new Phone({ device: who === 'phone' ? 'bbbbbbbb' : 'cccccccc' })))
  const write = w => on(w.on).write(w.id, w.changes, w.type || 'task', w.t)
  const check = (at, key, got) => { if (record) at[key] = plain(got); else assert.deepEqual(plain(got), at[key], `${script.why}: ${key}`) }
  for (const s of out.steps) {
    if (s.do === 'write') write(s)
    else if (s.do === 'generate') for (let i = 1; i <= s.count; i++) { const g = generated(i, s.t); on(s.on).write(g.id, g.changes, 'task', g.t) }
    else if (s.do === 'macLosesStore') mac = new Mac({ device: 'aaaaaaaa', epoch: s.epoch })
    else if (s.do === 'macBackup') saved = mac.save()
    else if (s.do === 'macRestoresBackup') { mac = new Mac({ state: saved }); mac.nextEpoch = s.epoch }
    else if (s.do === 'call') {
      const phone = on(s.phone), req = phone.request()
      check(s, 'request', { since: req.since, records: brief(req.records) })
      if (s.lost === 'request') continue
      check(s, 'hold', mac.quiet(req))
      const reply = mac.answer(req)
      check(s, 'reply', { ...reply, records: brief(reply.records) })
      for (const w of s.meanwhile || []) write(w)
      if (s.lost !== 'reply') check(s, 'callAgain', phone.apply(req, reply))
    }
  }
  const notes = st => Object.fromEntries([...st.rows].filter(([, r]) => Object.keys(r.notes).length).map(([id, r]) => [id, r.notes]))
  const all = st => brief(st.all().sort((a, b) => (a.id < b.id ? -1 : 1)))
  const end = { mac: { records: all(mac), notes: notes(mac) } }
  for (const [name, p] of Object.entries(phones)) end[name] = { cursor: p.cursor, waiting: p.waiting().map(r => r.rec.id), records: all(p), notes: notes(p) }
  check(out, 'end', end)

  const m = script.must || {}
  if (m.same) for (const p of Object.values(phones)) assert.deepEqual(plain(all(p)), plain(all(mac)), script.why)
  if (m.waiting) assert.deepEqual(end.phone.waiting, m.waiting, script.why)
  if (m.notes) for (const [who, n] of Object.entries(m.notes)) assert.deepEqual(plain(end[who].notes), n, `${script.why}: notes on ${who}`)
  if (m.titles) for (const [who, t] of Object.entries(m.titles)) assert.deepEqual(Object.fromEntries(on(who).all().map(r => [r.id, r.f.title.v])), t, script.why)
  if (m.replies) assert.deepEqual(out.steps.filter(s => s.reply).map(s => s.reply.records.count ?? s.reply.records.length), m.replies, script.why)
  if (m.requests) assert.deepEqual(out.steps.filter(s => s.request).map(s => s.request.records.count ?? s.request.records.length), m.requests, script.why)
  return out
}
