// The JS reference against the shared fixtures. Swift and Kotlin run the same files.
import assert from 'node:assert/strict'
import nodeCrypto from 'node:crypto'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import * as C from '../src/crypto.js'
import { tick } from '../src/hlc.js'
import { edit, merge } from '../src/merge.js'
import { parse, tokenize } from '../src/parse.js'
import { createNext, extraOccurrences, nextDate } from '../src/repeat.js'
import { parseAll, split } from '../src/split.js'
import { play } from '../tools/play.mjs'
import { deadlineLabel, moveToToday, today, widget } from '../src/today.js'

const load = n => JSON.parse(readFileSync(new URL(`../fixtures/${n}.json`, import.meta.url)))
const eq = (a, b, m) => assert.deepEqual(JSON.parse(JSON.stringify(a)), b, m)

test('crypto', async () => {
  const x = load('crypto'), secret = C.unhex(x.secretHex), keys = await C.deriveKeys(secret)
  eq([C.b64u(secret), keys.space, keys.space.slice(0, 16), C.hex(keys.enc)], [x.secret, x.space, x.bonjourId, x.encKeyHex])
  for (const m of x.sealed) {
    assert.equal(await C.sealText(keys, m.aad, m.plaintext, C.unhex(m.nonceHex)), m.body)
    assert.equal(await C.openText(keys, m.aad, m.body), m.plaintext)
  }
  for (const m of x.mustFail) await assert.rejects(C.openText(keys, m.aad, m.body), undefined, m.why)
  const { build, parse, reject } = x.pair
  assert.equal(C.pairLink({ secret, ...build }), build.link)
  for (const p of parse) { const r = C.parsePairLink(p.link); eq([r.hosts, r.port, r.name, C.hex(r.secret)], [p.hosts, p.port, p.name, x.secretHex], p.why) }
  for (const p of reject) assert.equal(C.parsePairLink(p.link), null, p.why)
})

test('crypto fixtures agree with node:crypto, a second implementation', () => {
  const x = load('crypto'), S = Buffer.from(x.secretHex, 'hex')
  const hkdf = (info, n) => Buffer.from(nodeCrypto.hkdfSync('sha256', S, '', info, n))
  assert.equal(hkdf('grove/space', 16).toString('hex'), x.space)
  const enc = hkdf('grove/enc', 32)
  assert.equal(enc.toString('hex'), x.encKeyHex)
  for (const m of x.sealed) {
    const nonce = Buffer.from(m.nonceHex, 'hex'), c = nodeCrypto.createCipheriv('aes-256-gcm', enc, nonce).setAAD(Buffer.from(m.aad))
    assert.equal(Buffer.concat([nonce, c.update(m.plaintext, 'utf8'), c.final(), c.getAuthTag()]).toString('base64url'), m.body)
  }
})

test('sync scripts', () => { for (const s of load('sync').scripts) play(s) })

test('hlc', () => {
  const x = load('hlc')
  for (const c of x.tick) assert.equal(tick(c.last, c.now, c.device), c.expect, c.why)
  eq([...x.ascending].sort(), x.ascending)
})

test('merge', () => {
  const x = load('merge')
  for (const c of x.merge) {
    const got = merge(c.local, c.remote, c.dirty)
    eq(got, c.expect, c.why)
    if (c.local) eq(merge(c.remote, c.local).record, c.expect.record, c.why + ', other order')
    eq(merge(got.record, c.remote).record, c.expect.record, c.why + ', again')
  }
  for (const c of x.edit) eq(edit(c.record, c.changes, c.t, c.dirty), c.expect, c.why)
})

test('repeat', () => {
  const x = load('repeat')
  for (const c of x.nextDate) assert.equal(nextDate(c.rule, c.anchor, c.today), c.expect, c.why)
  for (const c of x.createNext) eq(createNext(c.task, c.steps, c.today, c.t, id => c.stored.find(r => r.id === id)), c.expect, c.why)
  eq(merge(x.bothComplete.a, x.bothComplete.b).record, x.bothComplete.expect)
  eq(merge(x.bothComplete.b, x.bothComplete.a).record, x.bothComplete.expect)
  for (const c of x.extraOccurrences) eq(extraOccurrences(c.tasks), c.expect, c.why)
})

test('today', () => {
  const x = load('today')
  for (const c of x.today) eq(today(c.tasks, c.now, c.tz), c.expect, c.why)
  for (const c of x.deadlineLabel) eq([deadlineLabel(c.deadline, c.now), deadlineLabel(c.deadline, c.now, true)], [c.h12, c.h24])
  for (const c of x.widget) eq(widget(c.tasks, c.lists, c.now, c.limit), c.expect, c.why)
  for (const c of x.moveToToday) assert.equal(moveToToday(c.start, c.now), c.expect, c.why)
})

test('parse', () => {
  const x = load('parse')
  assert.ok(x.cases.length >= 80)
  for (const c of [...x.cases, ...x.ignore]) {
    const ctx = x.contexts[c.ctx], r = parse(c.text, ctx.at, ctx.tz, { ignore: c.ignore })
    eq(r, c.expect, c.text)
    for (const s of r.spans) assert.equal(c.text.slice(s.start, s.end), s.text)
  }
})

test('split', () => {
  const x = load('split')
  for (const c of x.cases) {
    const ctx = x.contexts[c.ctx]
    eq(split(c.text), c.parts, c.text)
    eq(parseAll(c.text, ctx.at, ctx.tz), c.tasks, c.text)
  }
})

test('the sentences from the brief, checked by hand and not from the files', () => {
  const at = '2026-12-27T04:30:00Z', tz = 'Asia/Kolkata' // Sunday 10:00
  const short = list => list.map(({ spans, ...t }) => t)
  eq(short([parse('submit DL assignment tomorrow 6pm high #college', at, tz)]), [{ title: 'submit DL assignment', start: '2026-12-28T18:00', prio: 1, list: 'college' }])
  eq(short(parseAll('Submit the DL assignment at six, call Mum at eight tonight, and book a badminton court.', at, tz)), [
    { title: 'Submit the DL assignment', start: '2026-12-27T18:00' }, { title: 'call Mum', start: '2026-12-27T20:00' }, { title: 'book a badminton court' }])
  eq(short(parseAll('Kal 6 baje slides bhejna aur Mum ko call karna.', at, tz)), [{ title: 'slides bhejna', start: '2026-12-28T18:00' }, { title: 'Mum ko call karna' }])
  eq(short(parseAll('buy milk and eggs', at, tz)), [{ title: 'buy milk and eggs' }])
  eq(short([parse('buy high chair', at, tz)]), [{ title: 'buy high chair' }])
})

test('no text loses words: whatever is not in a chip stays in the title', () => {
  const vocab = 'buy call kal at 6 6pm by friday and aur tomorrow high 5 jan every monday for 30 min in 3 days #x ! baje tak subah ko on the next se to - noon half past 12/1 tonight due weekly do कल बजे 🎂 "milk", then. (a)'.split(' ')
  let seed = 7
  const rnd = n => (seed = (seed * 1103515245 + 12345) % 2147483648) % n
  const squash = s => s.replace(/[\s,;:.\-–—।]/g, '')
  for (let k = 0; k < 20000; k++) {
    const text = Array.from({ length: 1 + rnd(9) }, () => vocab[rnd(vocab.length)]).join(' ')
    const r = parse(text, '2026-12-27T04:30:00Z', 'Asia/Kolkata')
    assert.ok(r.title, text)
    let left = text
    for (const s of [...r.spans].reverse()) left = left.slice(0, s.start) + left.slice(s.end)
    if (/[\p{L}\p{N}]/u.test(left)) assert.equal(squash(r.title).replace(/["()]/g, ''), squash(left).replace(/["()]/g, ''), text)
    for (const p of parseAll(text, '2026-12-27T04:30:00Z', 'Asia/Kolkata')) assert.ok(p.title, text)
    for (const t of tokenize(text)) assert.ok(t.a <= t.s && t.s <= t.e && t.e <= t.b)
  }
})
