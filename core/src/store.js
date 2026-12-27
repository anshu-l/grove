// The records of one device and both sides of the sync call, without any network.
// A row: { rec, seq, known, notes }
//   known: per field, the stamp the other side is known to have. Different from rec's stamp = dirty.
//   notes: per field, a losing value { v, t } to show in Details.
import { dateOf, instantText, toLocal } from './dates.js'
import { seen, tick } from './hlc.js'
import { edit, merge, same, val } from './merge.js'
import { createNext } from './repeat.js'

export const PAGE = 200, PAGE_BYTES = 1_000_000
const size = rec => new TextEncoder().encode(JSON.stringify(rec)).length
const stamps = rec => Object.fromEntries(Object.entries(rec.f).map(([n, x]) => [n, x.t]))
const newEpoch = () => globalThis.crypto.randomUUID().slice(0, 8)
const byId = (a, b) => (a.rec.id < b.rec.id ? -1 : 1)
const HLC = /^\d{13}-[0-9a-f]{4}-[0-9a-f]{8}$/
const isObject = x => !!x && typeof x === 'object' && !Array.isArray(x)

export const validRecord = r => isObject(r) && typeof r.id === 'string' && r.id.length > 0 && r.id.length <= 300 && typeof r.type === 'string' && isObject(r.f) &&
  Object.values(r.f).every(x => isObject(x) && HLC.test(x.t) && (x.b === '' || HLC.test(x.b)))

/** Rows that fit in one message: at most PAGE, and no more than PAGE_BYTES unless a single one is larger. */
function page(rows) {
  const out = []
  let bytes = 0
  for (const row of rows) {
    if (out.length === PAGE) break
    bytes += size(row.rec) + 1
    if (out.length && bytes > PAGE_BYTES) break
    out.push(row)
  }
  return out
}

class Store {
  constructor({ device, clock = Date.now, tz = 'UTC', state } = {}) {
    Object.assign(this, { device, clock, tz, last: null, rows: new Map() })
    if (state) {
      const s = JSON.parse(state)
      this.rows = new Map(s.rows)
      for (const k of ['device', 'last', 'seq', 'epoch', 'cursor']) if (k in s) this[k] = s[k]
    }
  }
  /** Everything that must be saved in one transaction. */
  save() {
    const { device, last, seq, epoch, cursor } = this
    return JSON.stringify({ device, last, seq, epoch, cursor, rows: [...this.rows] })
  }
  get(id) { return this.rows.get(id)?.rec }
  all() { return [...this.rows.values()].map(r => r.rec) }
  stamp() { return (this.last = tick(this.last, this.clock(), this.device)) }
  today() { return dateOf(toLocal(this.clock(), this.tz)) }
  dirty(row) { return Object.keys(row.rec.f).filter(n => row.known[n] !== row.rec.f[n].t) }
  touched() {} // the Mac raises seq here

  /** Local write. Clears the note of every field it writes. */
  write(id, changes, type = 'task', t = this.stamp()) {
    const row = this.rows.get(id) || { rec: { id, type, f: {} }, known: {}, notes: {} }
    row.rec = edit(row.rec, changes, t, this.dirty(row))
    for (const n of Object.keys(changes)) delete row.notes[n]
    this.last = seen(this.last, t)
    this.rows.set(id, row)
    this.touched(row)
    return row.rec
  }
  put(rec) { // a record made by createNext
    const row = this.rows.get(rec.id) || { known: {}, notes: {} }
    row.rec = rec
    this.rows.set(rec.id, row)
    this.touched(row)
  }
  steps(id) { return this.all().filter(r => r.type === 'step' && val(r, 'task') === id) }

  /** Completes a task; a repeating one gets its next occurrence. Returns what undo needs. */
  complete(id, how = { done: instantText(this.clock()) }) {
    const task = this.get(id), t = this.stamp(), day = this.today()
    const made = createNext(task, this.steps(id), day, t, x => this.get(x))
    this.write(id, how, 'task', t)
    made.forEach(r => this.put(r))
    return { id, next: made[0]?.id ?? null, how }
  }
  skip(id) { return this.complete(id, { deleted: true }) }
  undo({ id, next, how }) {
    const t = this.stamp()
    this.write(id, 'done' in how ? { done: null } : { deleted: false }, 'task', t)
    if (next) this.write(next, { deleted: true }, 'task', t)
  }
  /** "Only this one": the originals go to the template first. */
  editOne(id, changes) {
    const rec = this.get(id)
    if (val(rec, 'repeat') && !val(rec, 'template')) {
      const names = ['title', 'notes', 'list', 'prio', 'start', 'duration', 'deadline', 'repeat', 'reminders', 'rank']
      changes = { ...changes, template: Object.fromEntries(names.map(n => [n, val(rec, n)])) }
    }
    return this.write(id, changes)
  }

  /** Merge one record from the other side. True if anything stored changed. */
  take(remote, dirty) {
    const old = this.rows.get(remote.id)
    const row = old || { rec: null, known: {}, notes: {} }
    const { record, conflicts } = merge(old?.rec, remote, dirty ?? (old ? this.dirty(old) : []))
    const changed = !old || !same(old.rec, record)
    row.rec = record
    for (const [n, x] of Object.entries(remote.f)) { row.known[n] = x.t; this.last = seen(this.last, x.t) }
    for (const c of conflicts) row.notes[c.name] = { v: c.v, t: c.t }
    for (const n of Object.keys(row.notes)) if (same(row.notes[n].v, val(record, n))) delete row.notes[n]
    this.rows.set(record.id, row)
    if (changed) this.touched(row)
    return changed
  }
}

export class Mac extends Store {
  constructor(o = {}) {
    super(o)
    this.seq ??= 0
    this.epoch ??= o.epoch ?? newEpoch()
  }
  touched(row) { row.seq = ++this.seq }

  /** Where this phone is, or 0 when it must get everything. */
  position(since) {
    const m = /^([^:]*):(\d{1,15})$/.exec(since || '')
    if (!m || m[1] !== this.epoch) return 0
    if (+m[2] > this.seq) { this.epoch = this.nextEpoch ?? newEpoch(); return 0 } // our store went back in time
    return +m[2]
  }
  /** True when there is nothing to say, so the call may be held. */
  quiet(req) { return !req.records?.length && this.position(req.since) === this.seq && (req.since || '').startsWith(this.epoch + ':') }

  /** Merge, then answer. Both belong in one transaction. */
  answer(req) {
    const from = this.position(req.since) // before merging, which raises seq
    const got = new Map()
    for (const r of Array.isArray(req.records) ? req.records.slice(0, PAGE) : []) if (validRecord(r)) { this.take(r); got.set(r.id, r) }
    const waiting = [...this.rows.values()].filter(r => r.seq > from).sort((a, b) => a.seq - b.seq)
    const rows = page(waiting), more = rows.length < waiting.length
    const records = []
    for (const row of rows) {
      const theirs = got.get(row.rec.id)
      if (theirs && same(theirs, row.rec)) continue // no echo
      records.push(row.rec)
      row.known = stamps(row.rec)
    }
    return { records, cursor: `${this.epoch}:${more ? rows.at(-1).seq : this.seq}`, more }
  }
}

export class Phone extends Store {
  constructor(o = {}) { super(o); this.cursor ??= '' }

  waiting() { return [...this.rows.values()].filter(r => this.dirty(r).length).sort(byId) }

  /** The next request. Records go in id order. */
  request() { return { since: this.cursor, records: page(this.waiting()).map(r => r.rec) } }
  /** Apply the answer to `req`. One transaction, cursor included. Returns true when another call is needed. */
  apply(req, reply) {
    // Which fields are ours alone, decided before `known` changes. Otherwise a losing edit gets no note.
    const own = new Map(reply.records.map(r => [r?.id, this.rows.has(r?.id) ? this.dirty(this.rows.get(r.id)) : []]))
    const epoch = c => c.slice(0, c.lastIndexOf(':'))
    if (epoch(reply.cursor) !== epoch(req.since)) for (const row of this.rows.values()) row.known = {}
    for (const rec of req.records) {
      const row = this.rows.get(rec.id)
      for (const [n, x] of Object.entries(rec.f)) row.known[n] = x.t
    }
    for (const rec of reply.records) if (validRecord(rec)) this.take(rec, own.get(rec.id))
    this.cursor = reply.cursor
    return reply.more || this.waiting().length > 0
  }
}
