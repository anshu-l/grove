// Writes ../fixtures/*.json. Everything except parse and split carries its expected value here, by
// hand, and this script stops if the code disagrees. parse and split outputs come from the code and
// must be read as a diff before they are accepted.
import assert from 'node:assert/strict'
import { writeFileSync } from 'node:fs'
import * as C from '../src/crypto.js'
import { tick } from '../src/hlc.js'
import { edit, merge } from '../src/merge.js'
import { parse } from '../src/parse.js'
import { createNext, extraOccurrences, nextDate } from '../src/repeat.js'
import { parseAll, split } from '../src/split.js'
import { deadlineLabel, moveToToday, today, widget } from '../src/today.js'

const dir = new URL('../fixtures/', import.meta.url)
const save = (name, data) => writeFileSync(new URL(name + '.json', dir), JSON.stringify(data, null, 1).replace(/\n\s+(?=[\d-]+,?\n)/g, ' ') + '\n')
const same = (a, b, what) => assert.deepEqual(JSON.parse(JSON.stringify(a)), b, what)

// --- crypto ---------------------------------------------------------------------------------------
const secret = Uint8Array.from({ length: 32 }, (_, i) => i)
const keys = await C.deriveKeys(secret), otherKeys = await C.deriveKeys(secret.map(x => x ^ 1))
const nonce = a => Uint8Array.from({ length: 12 }, (_, i) => a + i)
{
  const rid = 'r-5b7d4e8fa1b2'
  const rec = { id: '3f2a9c1e-5b7d-4e8f-a1b2-c3d4e5f60718', type: 'task', f: { title: { v: 'माँ को call karna ☎️', t: '1766800000000-0000-a1b2c3d4', b: '' } } }
  const request = JSON.stringify({ rid, since: '', records: [rec], wait: 0, name: 'Pixel', hello: 'a1b2c3d4' })
  const reply = JSON.stringify({ records: [], cursor: 'e1:1', more: false, now: '2026-12-27T04:30:00Z' })
  const reqBody = await C.sealText(keys, C.REQUEST, request, nonce(0xa0)), resBody = await C.sealText(keys, C.replyTo(rid), reply, nonce(0xc0))
  const flip = body => { const raw = C.unb64u(body); raw[20] ^= 1; return C.b64u(raw) }
  const s = C.b64u(secret), mac = { hosts: ['192.168.1.20', '10.0.0.5'], port: 47800, name: 'Study Mac (2)' }
  const link = C.pairLink({ secret, ...mac })
  const good = [
    ['as built', link, mac],
    ['any order, unknown parts ignored', `grove://pair?n=Mac&x=1&p=8787&h=10.0.2.2&s=${s}&v=2`, { hosts: ['10.0.2.2'], port: 8787, name: 'Mac' }],
    ['no hints: the network finds the Mac', `grove://pair?v=2&s=${s}`, { hosts: [], port: null, name: 'Mac' }],
    ['hints that are not on a local network are dropped', `grove://pair?v=2&s=${s}&h=8.8.8.8,evil.example,192.168.1.300,172.32.0.1,172.20.10.1&p=99999&n=%20`, { hosts: ['172.20.10.1'], port: null, name: 'Mac' }],
    ['control and direction characters leave the name', `grove://pair?v=2&s=${s}&n=A%E2%80%AEB%0AC`, { hosts: [], port: null, name: 'ABC' }],
  ]
  const bad = [
    ['old version', link.replace('v=2', 'v=1')], ['no version', link.replace('v=2&', '')], ['short secret', link.replace(/s=[^&]*/, 's=AAEC')], ['no secret', 'grove://pair?v=2&h=10.0.0.5&p=1'],
    ['padded secret', link.replace(s, s + '=')], ['name given twice', link + `&s=${s}`], ['other action', link.replace('//pair', '//open')], ['not a link', 'hello'],
  ]
  for (const [why, l, want] of good) { const p = C.parsePairLink(l); same({ hosts: p.hosts, port: p.port, name: p.name }, want, why); same([...p.secret], [...secret]) }
  for (const [why, l] of bad) assert.equal(C.parsePairLink(l), null, why)
  save('crypto', {
    version: 2, secretHex: C.hex(secret), secret: s, space: keys.space, bonjourId: keys.space.slice(0, 16), encKeyHex: C.hex(keys.enc),
    sealed: [
      { why: 'request', aad: 'req', nonceHex: C.hex(nonce(0xa0)), plaintext: request, body: reqBody },
      { why: 'reply to that request', aad: 'res:' + rid, nonceHex: C.hex(nonce(0xc0)), plaintext: reply, body: resBody },
    ],
    mustFail: [
      { why: 'one bit changed', aad: 'req', body: flip(reqBody) },
      { why: 'a request sent back as the reply', aad: 'res:' + rid, body: reqBody },
      { why: 'a reply used as a request', aad: 'req', body: resBody },
      { why: 'an old reply given to a newer request', aad: 'res:r-000000000000', body: resBody },
      { why: 'another secret', aad: 'req', body: await C.sealText(otherKeys, 'req', request, nonce(0xa0)) },
      { why: 'cut short', aad: 'req', body: reqBody.slice(0, 36) }, { why: 'empty', aad: 'req', body: '' }, { why: 'not base64url', aad: 'req', body: 'hello world!' },
    ],
    pair: {
      build: { secretHex: C.hex(secret), ...mac, link },
      parse: good.map(([why, link, want]) => ({ why, link, ...want })), reject: bad.map(([why, link]) => ({ why, link })),
    },
  })
}

// --- hlc ------------------------------------------------------------------------------------------
{
  const A = 'a1b2c3d4'
  const cases = [
    ['first write', null, 1766800000000, '1766800000000-0000-a1b2c3d4'],
    ['clock moved on', '1766800000000-0007-a1b2c3d4', 1766800000001, '1766800000001-0000-a1b2c3d4'],
    ['same millisecond', '1766800000000-0009-a1b2c3d4', 1766800000000, '1766800000000-000a-a1b2c3d4'],
    ['our clock is behind a stamp from the other device', '1766800500000-0002-ffffffff', 1766800000000, '1766800500000-0003-a1b2c3d4'],
    ['counter full', '1766800000000-ffff-a1b2c3d4', 1766800000000, '1766800000001-0000-a1b2c3d4'],
    ['copied field stamp', '0000000000000-0000-00000000', 5, '0000000000005-0000-a1b2c3d4'],
  ].map(([why, last, now, expect]) => { assert.equal(tick(last, now, A), expect, why); return { why, last, now, device: A, expect } })
  const order = ['', '0000000000000-0000-00000000', '1766800000000-0000-a1b2c3d4', '1766800000000-0000-b1b2c3d4', '1766800000000-0001-00000000', '1766800000000-000a-00000000', '1766800000001-0000-00000000']
  same([...order].sort(), order)
  save('hlc', { tick: cases, ascending: order })
}

// --- merge ----------------------------------------------------------------------------------------
{
  const T = (n, d = 'aaaaaaaa') => `17668000000${String(n).padStart(2, '0')}-0000-${d}`
  const B = 'bbbbbbbb'
  const x = (v, t, b = '') => ({ v, t, b })
  const task = f => ({ id: 't1', type: 'task', f })
  const base = { title: x('Report', T(1)), deadline: x('2026-12-28T18:00', T(1)) }
  const cases = []
  const add = (why, local, remote, dirty, record, conflicts = []) => {
    const got = merge(local && task(local), task(remote), dirty)
    same(got, { record: task(record), conflicts }, why)
    if (local) same(merge(task(remote), task(local)).record, task(record), why + ' (other order)')
    same(merge(got.record, task(remote)).record, task(record), why + ' (again)')
    cases.push({ why, local: local && task(local), remote: task(remote), dirty, expect: { record: task(record), conflicts } })
  }
  add('new on this device', null, base, [], base)
  add('rename here and new deadline there both stay', { ...base, title: x('DL report', T(5), T(1)) }, { ...base, deadline: x('2026-12-29', T(6, B), T(1)) }, ['title'],
    { title: x('DL report', T(5), T(1)), deadline: x('2026-12-29', T(6, B), T(1)) })
  add('same field, ours is older and not sent yet: conflict, theirs shown', { ...base, title: x('Ours', T(5), T(1)) }, { ...base, title: x('Theirs', T(6, B), T(1)) }, ['title'],
    { ...base, title: x('Theirs', T(6, B), T(1)) }, [{ name: 'title', v: 'Ours', t: T(5) }])
  add('same field, ours is newer: conflict, ours shown', { ...base, title: x('Ours', T(7), T(1)) }, { ...base, title: x('Theirs', T(6, B), T(1)) }, ['title'],
    { ...base, title: x('Ours', T(7), T(1)) }, [{ name: 'title', v: 'Theirs', t: T(6, B) }])
  add('ours was already sent, they wrote without seeing it: conflict here too', { ...base, title: x('Ours', T(5), T(1)) }, { ...base, title: x('Theirs', T(6, B), T(1)) }, [],
    { ...base, title: x('Theirs', T(6, B), T(1)) }, [{ name: 'title', v: 'Ours', t: T(5) }])
  add('they saw ours, then changed it: no conflict', { ...base, title: x('Ours', T(5), T(1)) }, { ...base, title: x('Theirs', T(6, B), T(5)) }, [],
    { ...base, title: x('Theirs', T(6, B), T(5)) })
  add('two later edits arrive at once, we changed nothing: no conflict', base, { ...base, title: x('Third', T(8, B), T(6, B)) }, [],
    { ...base, title: x('Third', T(8, B), T(6, B)) })
  add('two later edits arrive at once, ours was never sent: conflict', { ...base, title: x('Ours', T(5), T(1)) }, { ...base, title: x('Third', T(8, B), T(6, B)) }, ['title'],
    { ...base, title: x('Third', T(8, B), T(6, B)) }, [{ name: 'title', v: 'Ours', t: T(5) }])
  add('ours reached them but the reply was lost, then they changed it knowingly: no conflict', { ...base, title: x('Ours', T(5), T(1)) }, { ...base, title: x('Theirs', T(8, B), T(5)) }, ['title'],
    { ...base, title: x('Theirs', T(8, B), T(5)) })
  add('an edit of the next occurrence loses to a later copy from the task before it: note', { title: x('Edited', T(5), T(1)) }, { title: x('Copied', T(6, B), T(6, B)) }, [],
    { title: x('Copied', T(6, B), T(6, B)) }, [{ name: 'title', v: 'Edited', t: T(5) }])
  add('two copies, nothing typed: no conflict', { title: x('Older', T(5), T(5)) }, { title: x('Newer', T(6, B), T(6, B)) }, [], { title: x('Newer', T(6, B), T(6, B)) })
  add('two edits by one device, the first arrived but its reply was lost: no conflict', { ...base, title: x('One', T(5, B), T(1)) }, { ...base, title: x('Two', T(6, B), T(1)) }, [],
    { ...base, title: x('Two', T(6, B), T(1)) })
  add('same new value on both sides: no conflict', { ...base, title: x('Same', T(5), T(1)) }, { ...base, title: x('Same', T(6, B), T(1)) }, ['title'],
    { ...base, title: x('Same', T(6, B), T(1)) })
  add('priority is not worth a conflict note', { prio: x(1, T(5), T(1)) }, { prio: x(0, T(6, B), T(1)) }, ['prio'], { prio: x(0, T(6, B), T(1)) })
  add('clearing a deadline against a new one: conflict with null', { ...base, deadline: x(null, T(5), T(1)) }, { ...base, deadline: x('2026-12-30', T(6, B), T(1)) }, ['deadline'],
    { ...base, deadline: x('2026-12-30', T(6, B), T(1)) }, [{ name: 'deadline', v: null, t: T(5) }])
  add('an old edit does not revive a deleted task', { ...base, deleted: x(true, T(9), '') }, { ...base, title: x('Old edit', T(4, B), T(1)) }, [],
    { ...base, title: x('Old edit', T(4, B), T(1)), deleted: x(true, T(9), '') })
  add('a newer edit does not revive it either', { ...base, deleted: x(true, T(3), '') }, { ...base, title: x('New edit', T(9, B), T(1)) }, [],
    { ...base, title: x('New edit', T(9, B), T(1)), deleted: x(true, T(3), '') })
  add('undo brings the same task back', { ...base, deleted: x(true, T(3), '') }, { ...base, deleted: x(false, T(4, B), T(3)) }, [], { ...base, deleted: x(false, T(4, B), T(3)) })
  add('unknown fields from a newer app survive', base, { ...base, colour: x('green', T(2, B)) }, [], { ...base, colour: x('green', T(2, B)) })
  add('equal stamps, different values: larger text wins on both sides', { title: x('Apple', T(1)) }, { title: x('Banana', T(1)) }, [], { title: x('Banana', T(1)) })

  const edits = []
  const ed = (why, f, changes, t, dirty, expect) => { same(edit(task(f), changes, t, dirty), task(expect), why); edits.push({ why, record: task(f), changes, t, dirty, expect: task(expect) }) }
  ed('first edit after a sync: b is the stamp it replaces', base, { title: 'One' }, T(5), [], { ...base, title: x('One', T(5), T(1)) })
  ed('second edit before the sync: b stays', { ...base, title: x('One', T(5), T(1)) }, { title: 'Two' }, T(6), ['title'], { ...base, title: x('Two', T(6), T(1)) })
  ed('new field: b is empty', base, { notes: 'x' }, T(5), [], { ...base, notes: x('x', T(5), '') })
  save('merge', { merge: cases, edit: edits })
}

// --- repeat ---------------------------------------------------------------------------------------
{
  const dates = [
    ['daily', { every: 'day', n: 1 }, '2026-12-27', '2026-12-27', '2026-12-28'],
    ['daily, three days missed: only today', { every: 'day', n: 1 }, '2026-12-24', '2026-12-27', '2026-12-27'],
    ['done a day early', { every: 'day', n: 1 }, '2026-12-28', '2026-12-27', '2026-12-29'],
    ['every 3 days keeps its rhythm', { every: 'day', n: 3 }, '2026-12-20', '2026-12-27', '2026-12-29'],
    ['every 3 days, today is one of them', { every: 'day', n: 3 }, '2026-12-21', '2026-12-27', '2026-12-27'],
    ['weekday, friday to monday', { every: 'weekday', n: 1 }, '2027-01-01', '2027-01-01', '2027-01-04'],
    ['weekday, today is sunday', { every: 'weekday', n: 1 }, '2026-12-22', '2026-12-27', '2026-12-28'],
    ['weekly, no days given', { every: 'week', n: 1 }, '2026-12-27', '2026-12-27', '2027-01-03'],
    ['mon wed fri', { every: 'week', n: 1, days: [1, 3, 5] }, '2026-12-28', '2026-12-28', '2026-12-30'],
    ['mon wed fri, over the weekend', { every: 'week', n: 1, days: [1, 3, 5] }, '2027-01-01', '2027-01-01', '2027-01-04'],
    ['every 2 weeks on mon and thu: second day of the same week', { every: 'week', n: 2, days: [1, 4] }, '2026-12-28', '2026-12-28', '2026-12-31'],
    ['every 2 weeks on mon and thu: skips a week', { every: 'week', n: 2, days: [1, 4] }, '2026-12-31', '2026-12-31', '2027-01-11'],
    ['every 2 weeks, long missed', { every: 'week', n: 2, days: [1] }, '2026-11-02', '2026-12-27', '2026-12-28'],
    ['monthly', { every: 'month', n: 1, day: 5 }, '2026-12-05', '2026-12-06', '2027-01-05'],
    ['31st in february', { every: 'month', n: 1, day: 31 }, '2027-01-31', '2027-01-31', '2027-02-28'],
    ['back to the 31st in march', { every: 'month', n: 1, day: 31 }, '2027-02-28', '2027-02-28', '2027-03-31'],
    ['30th in a leap february', { every: 'month', n: 1, day: 30 }, '2028-01-30', '2028-01-30', '2028-02-29'],
    ['every 3 months, missed', { every: 'month', n: 3, day: 15 }, '2026-01-15', '2026-12-27', '2027-01-15'],
    ['monthly, missed, still ahead this month', { every: 'month', n: 1, day: 30 }, '2026-10-30', '2026-12-27', '2026-12-30'],
  ].map(([why, rule, anchor, day, expect]) => { assert.equal(nextDate(rule, anchor, day), expect, why); return { why, rule, anchor, today: day, expect } })

  const T = n => `17668000000${String(n).padStart(2, '0')}-0000-aaaaaaaa`, Z = '0000000000000-0000-00000000'
  const x = (v, t, b = '') => ({ v, t, b }), copy = (v, t) => ({ v, t, b: t })
  const rule = { every: 'week', n: 1, days: [1] }
  const S = '3f2a9c1e-5b7d-4e8f-a1b2-c3d4e5f60718'
  const plain = { id: S, type: 'task', f: { title: x('Team sync', T(1)), start: x('2026-12-28T10:00', T(2)), deadline: x('2026-12-29', T(3)), repeat: x(rule, T(1)), prio: x(1, T(1)) } }
  const step = { id: 'step-a', type: 'step', f: { task: x(S, T(1)), title: x('Agenda', T(4)), done: x('2026-12-28T04:00:00Z', T(5)), rank: x(1, T(1)) } }
  const gone = { id: 'step-b', type: 'step', f: { task: x(S, T(1)), title: x('Old', T(1)), deleted: x(true, T(5)) } }
  const N = `${S}:2027-01-04`
  const next = t => ({ id: N, type: 'task', f: { title: copy('Team sync', T(1)), prio: copy(1, T(1)), repeat: copy(rule, T(1)), start: copy('2027-01-04T10:00', T(3)), deadline: copy('2027-01-05', T(3)), series: copy(S, Z), created: copy('2027-01-04T00:00:00Z', Z), deleted: x(false, t, '') } })
  const nextStep = t => ({ id: `${N}/step-a`, type: 'step', f: { task: copy(N, Z), title: copy('Agenda', T(4)), rank: copy(1, T(1)), deleted: x(false, t, '') } })
  const creates = []
  const cr = (why, task, steps, day, t, stored, expect) => {
    same(createNext(task, steps, day, t, id => stored.find(r => r.id === id)), expect, why)
    creates.push({ why, task, steps, today: day, t, stored, expect })
  }
  cr('next week, start and deadline move together, steps unticked, deleted steps left out', plain, [step, gone], '2026-12-28', T(6), [], [next(T(6)), nextStep(T(6))])
  const tpl = { title: 'Team sync', notes: null, list: null, prio: 0, start: '2026-12-28T10:00', duration: 30, deadline: null, repeat: rule, reminders: null, rank: null }
  const only = { id: N, type: 'task', f: { title: x('Team sync, online', T(9), T(1)), start: x('2027-01-06T15:00', T(9), T(3)), duration: x(30, T(1)), repeat: x(rule, T(1)), series: copy(S, Z), template: x({ ...tpl, start: '2027-01-04T10:00' }, T(9)) } }
  const M = `${S}:2027-01-11`
  cr('"only this one" was moved to Wednesday: the next one follows the template', only, [], '2027-01-06', T(10), [],
    [{ id: M, type: 'task', f: { title: copy('Team sync', T(9)), prio: copy(0, T(9)), duration: copy(30, T(9)), repeat: copy(rule, T(9)), start: copy('2027-01-11T10:00', T(9)), series: copy(S, Z), created: copy('2027-01-11T00:00:00Z', Z), deleted: x(false, T(10), '') } }])
  const done28 = { ...next(T(6)), f: { ...next(T(6)).f, done: x('2027-01-04T05:00:00Z', T(8)), title: x('Edited', T(8), T(1)) } }
  cr('the other device already finished and edited the next one: a late completion keeps that', plain, [], '2026-12-28', T(9), [done28],
    [{ ...done28, f: { ...done28.f, deleted: x(false, T(9), T(6)) } }])
  cr('complete, undo, complete again: the same record comes back', plain, [], '2026-12-28', T(8), [{ ...next(T(6)), f: { ...next(T(6)).f, deleted: x(true, T(7), T(6)) } }],
    [{ ...next(T(6)), f: { ...next(T(6)).f, deleted: x(false, T(8), T(7)) } }])
  cr('no date, no repeat', { id: 'a', type: 'task', f: { title: x('x', T(1)), repeat: x(rule, T(1)) } }, [], '2026-12-28', T(2), [], [])

  // Both devices complete it at different moments. Same id; merging gives one task either way round.
  const a = createNext(plain, [step], '2026-12-28', T(6))[0], b = createNext(plain, [step], '2026-12-28', T(7))[0]
  same(merge(a, b), { record: next(T(7)), conflicts: [] }); same(merge(b, a), { record: next(T(7)), conflicts: [] })
  const both = { why: 'both devices complete the same occurrence', a, b, expect: next(T(7)) }

  const occ = (d, extra = {}) => ({ id: `${S}:${d}`, type: 'task', f: { title: copy('Gym', T(1)), start: copy(d, T(1)), series: copy(S, Z), deleted: x(false, T(2)), ...extra } })
  const extras = []
  const ex = (why, tasks, expect) => { same(extraOccurrences(tasks), expect, why); extras.push({ why, tasks, expect }) }
  ex('completed on different days: the earlier untouched one goes', [occ('2026-12-28'), occ('2026-12-30')], [`${S}:2026-12-28`])
  ex('the earlier one was edited: keep both', [occ('2026-12-28', { title: x('Gym with Raj', T(5), T(1)) }), occ('2026-12-30')], [])
  ex('one open, one done', [occ('2026-12-28', { done: x('2026-12-28T04:00:00Z', T(5)) }), occ('2026-12-30')], [])
  ex('the later one is deleted', [occ('2026-12-28'), occ('2026-12-30', { deleted: x(true, T(6), T(2)) })], [])
  save('repeat', { nextDate: dates, createNext: creates, bothComplete: both, extraOccurrences: extras })
}

// --- today ----------------------------------------------------------------------------------------
{
  const now = '2026-12-27T10:00'
  const L = [{ id: 'home' }, { id: 'secret', hidden: true }]
  const cases = []
  const add = (why, tasks, expect, at = now) => {
    const e = { overdue: [], timed: [], anyTime: [], next: null, gaps: [], empty: null, ...expect }
    same(today(tasks, at, 'Asia/Kolkata'), e, why); cases.push({ why, now: at, tz: 'Asia/Kolkata', tasks, expect: e })
  }
  const row = (id, time = null, kind = null, overdue = false) => ({ id, time, kind, overdue })
  add('nothing planned', [{ id: 'a', title: 'Later', start: '2026-12-28' }, { id: 'b', title: 'Someday' }], { empty: 'nothing' })
  add('all done (done is UTC: 19:00Z on the 26th is today in India)', [{ id: 'a', title: 'x', start: '2026-12-27', done: '2026-12-26T19:00:00Z' }], { empty: 'allDone' })
  add('finished yesterday is not "all done"', [{ id: 'a', title: 'x', done: '2026-12-26T18:00:00Z' }], { empty: 'nothing' })
  add('deleted and done tasks never show', [{ id: 'a', title: 'x', start: '2026-12-27', deleted: true }, { id: 'b', title: 'y', start: '2026-12-27' }], { anyTime: [row('b')], next: 'b' })
  add('what belongs in Today', [
    { id: 'start', title: 's', start: '2026-12-27T15:00' }, { id: 'due', title: 'd', deadline: '2026-12-27T18:00' }, { id: 'day', title: 'any', deadline: '2026-12-27' },
    { id: 'late', title: 'l', deadline: '2026-12-26' }, { id: 'planned', title: 'p', start: '2026-12-25T09:00' }, { id: 'future', title: 'f', deadline: '2026-12-28T01:00' },
    { id: 'began', title: 'planned earlier, due later', start: '2026-12-26', deadline: '2026-12-30' },
  ], {
    overdue: [{ id: 'planned', reason: 'start' }, { id: 'began', reason: 'start' }, { id: 'late', reason: 'deadline' }],
    timed: [row('start', '15:00', 'start'), row('due', '18:00', 'deadline')], anyTime: [row('day')], next: 'start', gaps: [{ before: 'due', minutes: 150, label: '2 h 30 min free' }],
  })
  add('a passed deadline today stays in its row and is marked; moved to today it stays overdue', [
    { id: 'a', title: 'a', deadline: '2026-12-27T09:59' }, { id: 'b', title: 'b', start: '2026-12-27', deadline: '2026-12-20' }, { id: 'c', title: 'c', deadline: '2026-12-27T10:00' },
  ], { timed: [row('a', '09:59', 'deadline', true), row('c', '10:00', 'deadline')], anyTime: [row('b', null, null, true)], next: 'c' })
  add('start today and deadline today: the start is the time shown; start without a time shows the deadline', [
    { id: 'a', title: 'a', start: '2026-12-27T14:00', deadline: '2026-12-27T18:00' }, { id: 'b', title: 'b', start: '2026-12-27', deadline: '2026-12-27T12:00' }, { id: 'c', title: 'c', start: '2026-12-26T08:00', deadline: '2026-12-27T20:00' },
  ], { timed: [row('b', '12:00', 'deadline'), row('a', '14:00', 'start'), row('c', '20:00', 'deadline')], next: 'b',
    gaps: [{ before: 'a', minutes: 120, label: '2 h free' }, { before: 'c', minutes: 330, label: '5 h 30 min free' }] })
  add('order: time, rank, priority, created, id; any time: rank first, unranked last', [
    { id: 'e', title: '', start: '2026-12-27' }, { id: 'd', title: '', start: '2026-12-27', prio: 1 }, { id: 'c', title: '', start: '2026-12-27', rank: 2 }, { id: 'b', title: '', start: '2026-12-27', rank: 1.5 },
    { id: 'z', title: '', start: '2026-12-27T11:00', prio: 1 }, { id: 'y', title: '', start: '2026-12-27T11:00' }, { id: 'x', title: '', start: '2026-12-27T11:00', rank: 1 },
  ], { timed: [row('x', '11:00', 'start'), row('z', '11:00', 'start'), row('y', '11:00', 'start')], anyTime: ['b', 'c', 'd', 'e'].map(i => row(i)), next: 'x' })
  add('next: a start is still next until its duration is over (30 min if none)', [{ id: 'a', title: '', start: '2026-12-27T09:40' }, { id: 'b', title: '', start: '2026-12-27T12:00' }],
    { timed: [row('a', '09:40', 'start'), row('b', '12:00', 'start')], next: 'a', gaps: [{ before: 'b', minutes: 110, label: '1 h 50 min free' }] })
  add('next: all times passed, then any time', [{ id: 'a', title: '', start: '2026-12-27T08:00' }, { id: 'b', title: '', start: '2026-12-27' }],
    { timed: [row('a', '08:00', 'start')], anyTime: [row('b')], next: 'b' })
  add('next: only a passed one left', [{ id: 'a', title: '', start: '2026-12-27T08:00' }], { timed: [row('a', '08:00', 'start')], next: 'a' })
  add('gaps: under 30 min hidden, long tasks overlap the next ones, counted from now', [
    { id: 'a', title: '', start: '2026-12-27T09:00', duration: 30 }, { id: 'b', title: '', start: '2026-12-27T10:47', duration: 180 }, { id: 'c', title: '', start: '2026-12-27T11:00', duration: 15 },
    { id: 'd', title: '', start: '2026-12-27T14:16', duration: 60 }, { id: 'e', title: '', start: '2026-12-27T16:16' },
  ], { timed: [row('a', '09:00', 'start'), row('b', '10:47', 'start'), row('c', '11:00', 'start'), row('d', '14:16', 'start'), row('e', '16:16', 'start')], next: 'b',
    gaps: [{ before: 'b', minutes: 45, label: '45 min free' }, { before: 'e', minutes: 60, label: '1 h free' }] })

  const labels = [
    ['2026-12-25', '25 Dec', '25 Dec'], ['2026-12-26T18:00', '26 Dec', '26 Dec'], ['2026-12-27T09:00', '9 am', '09:00'], ['2026-12-27T18:30', '6:30 pm', '18:30'], ['2026-12-27T00:05', '12:05 am', '00:05'], ['2026-12-27T12:00', '12 pm', '12:00'],
    ['2026-12-27', 'Today', 'Today'], ['2026-12-28', 'Mon', 'Mon'], ['2026-12-28T23:59', 'Mon 11:59 pm', 'Mon 23:59'], ['2027-01-02T09:00', 'Sat 9 am', 'Sat 09:00'], ['2027-01-03', '3 Jan', '3 Jan'], ['2027-01-12T09:00', '12 Jan', '12 Jan'],
  ].map(([deadline, h12, h24]) => { same([deadlineLabel(deadline, now), deadlineLabel(deadline, now, true)], [h12, h24], deadline); return { now, deadline, h12, h24 } })

  const wid = []
  const w = (why, tasks, limit, expect) => { same(widget(tasks, L, now, limit), expect, why); wid.push({ why, now, lists: L, limit, tasks, expect }) }
  const wr = (id, label, overdue = false) => ({ id, label, overdue })
  w('only deadlines, overdue first, a date counts as the end of its day, hidden lists left out', [
    { id: 'day', title: '', deadline: '2026-12-27' }, { id: 'six', title: '', deadline: '2026-12-27T18:00' }, { id: 'mon', title: '', deadline: '2026-12-28T09:00' }, { id: 'late', title: '', deadline: '2026-12-20', list: 'home' },
    { id: 'nine', title: '', deadline: '2026-12-27T09:00' }, { id: 'start', title: '', start: '2026-12-27T11:00' }, { id: 'hid', title: '', deadline: '2026-12-27', list: 'secret' }, { id: 'done', title: '', deadline: '2026-12-27', done: '2026-12-27T01:00:00Z' }, { id: 'jan', title: '', deadline: '2027-01-12' },
  ], 5, { heading: 'Deadlines', rows: [wr('late', '20 Dec', true), wr('nine', '9 am', true), wr('six', '6 pm'), wr('day', 'Today'), wr('mon', 'Mon 9 am')], more: 1 })
  w('all rows are due today', [{ id: 'a', title: '', deadline: '2026-12-27T18:00' }], 5, { heading: 'Due today', rows: [wr('a', '6 pm')], more: 0 })
  w('nothing due', [{ id: 'a', title: '', start: '2026-12-27' }], 7, { heading: 'Deadlines', rows: [], more: 0 })

  const moves = [
    ['time still ahead', '2026-12-25T18:00', '2026-12-27T18:00'], ['time passed', '2026-12-25T09:00', '2026-12-27'], ['this very minute', '2026-12-25T10:00', '2026-12-27'], ['date only', '2026-12-25', '2026-12-27'], ['no start (only a deadline passed)', null, '2026-12-27'],
    ['from tomorrow', '2026-12-28T18:00', '2026-12-27T18:00'], ['already today', '2026-12-27T08:00', '2026-12-27T08:00'],
  ].map(([why, start, expect]) => { same(moveToToday(start, now), expect, why); return { why, now, start, expect } })
  save('today', { today: cases, deadlineLabel: labels, widget: wid, moveToToday: moves })
}

// --- parse and split: read the diff ---------------------------------------------------------------
const contexts = {
  ist: { now: '2026-12-27T10:00', at: '2026-12-27T04:30:00Z', tz: 'Asia/Kolkata', note: 'Sunday morning' },
  istNight: { now: '2026-12-27T21:30', at: '2026-12-27T16:00:00Z', tz: 'Asia/Kolkata', note: 'Sunday night' },
  istLate: { now: '2027-01-01T00:20', at: '2026-12-31T18:50:00Z', tz: 'Asia/Kolkata', note: 'just after midnight; still last year in UTC' },
  nySpring: { now: '2026-03-08T01:30', at: '2026-03-08T06:30:00Z', tz: 'America/New_York', note: 'half an hour before the clock jumps 02:00 to 03:00' },
  nyAutumn: { now: '2026-11-01T01:30', at: '2026-11-01T05:30:00Z', tz: 'America/New_York', note: 'first 01:30; the hour repeats at 02:00' },
}
const { phrases, ignoring, voice } = await import('./phrases.mjs')
save('parse', {
  contexts,
  cases: Object.entries(phrases).flatMap(([ctx, list]) => list.map(text => ({ ctx, text, expect: parse(text, contexts[ctx].at, contexts[ctx].tz) }))),
  ignore: ignoring.map(([text, words]) => {
    const ignore = words.map(x => [text.indexOf(x), text.indexOf(x) + x.length])
    return { ctx: 'ist', text, ignore, expect: parse(text, contexts.ist.at, contexts.ist.tz, { ignore }) }
  }),
})
save('split', {
  contexts,
  cases: Object.entries(voice).flatMap(([ctx, list]) => list.map(text => ({ ctx, text, parts: split(text), tasks: parseAll(text, contexts[ctx].at, contexts[ctx].tz) }))),
})

// --- sync: scripted exchanges -----------------------------------------------------------------------
{
  const { scripts, http } = await import('./sync-scripts.mjs')
  const { play } = await import('./play.mjs')
  save('sync', { scripts: scripts.map(s => play(s, true)), http: await http(C, keys, otherKeys) })
}
console.log('fixtures written')
