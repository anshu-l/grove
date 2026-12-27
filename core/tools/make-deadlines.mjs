// Writes fixtures/deadlines.json. The expectations are typed by hand; test/deadlines.test.mjs holds src/ to them.
import { writeFileSync } from 'node:fs'

const now = '2026-12-27T10:00' // a Sunday
const t = (id, o = {}) => ({ id, title: id, created: '2026-12-01T00:00:00Z', ...o })
const week = [
  t('late', { deadline: '2026-12-25' }),
  t('passed', { deadline: '2026-12-27T09:00' }),
  t('old', { start: '2026-12-26' }),
  t('five', { deadline: '2026-12-27T17:00' }),
  t('day', { start: '2026-12-27' }),
  t('tom', { deadline: '2026-12-28' }),
  t('wed', { deadline: '2026-12-30T09:00' }),
  t('seventh', { deadline: '2027-01-03' }),
  t('eighth', { deadline: '2027-01-04' }),
  t('someday'),
  t('done', { deadline: '2026-12-27', done: '2026-12-27T04:00:00Z' }),
  t('gone', { deadline: '2026-12-27', deleted: true }),
]

const lists = [
  { why: 'by due date: a date counts as the end of its day, no date last, done and deleted left out', tasks: week,
    list: ['late', 'old', 'passed', 'five', 'day', 'tom', 'wed', 'seventh', 'eighth', 'someday'],
    buckets: { late: 'overdue', passed: 'overdue', old: 'earlier', five: 'today', day: 'today', tom: 'tomorrow', wed: 'week', seventh: 'week', eighth: 'later', someday: 'none' },
    today: ['late', 'old', 'passed', 'five', 'day'], tomorrow: ['tom'], week: ['wed', 'seventh'] },
  { why: 'same due time: priority first, then created, then id',
    tasks: [t('b', { deadline: '2026-12-28' }), t('a', { deadline: '2026-12-28' }), t('p', { deadline: '2026-12-28', prio: 1 }), t('n', { deadline: '2026-12-28', created: '2026-11-01T00:00:00Z' })],
    list: ['p', 'n', 'a', 'b'] },
  { why: 'dragged tasks keep their order; a new one goes before the first later due date',
    tasks: [t('x', { deadline: '2027-01-04', order: 1024 }), t('y', { deadline: '2026-12-28', order: 2048 }), t('z', { order: 3072 }), t('new', { deadline: '2026-12-30' }), t('loose')],
    list: ['new', 'x', 'y', 'z', 'loose'] },
  { why: 'a date far off goes before an undated dragged task',
    tasks: [t('x', { deadline: '2026-12-28', order: 1024 }), t('z', { order: 2048 }), t('new', { deadline: '2027-03-01' })],
    list: ['x', 'new', 'z'] },
]

const five = ['a', 'b', 'c', 'd', 'e'].map((id, i) => t(id, { deadline: `2027-01-0${i + 1}` }))
const ordered = five.map((x, i) => ({ ...x, order: (i + 1) * 1024 }))
const moves = [
  { why: 'first drag numbers the whole list: the fifth goes to the top', tasks: five, visible: ['a', 'b', 'c', 'd', 'e'], id: 'e', to: 0,
    write: { e: 1024, a: 2048, b: 3072, c: 4096, d: 5120 }, after: ['e', 'a', 'b', 'c', 'd'] },
  { why: 'later drags write only the dragged task', tasks: ordered, visible: ['a', 'b', 'c', 'd', 'e'], id: 'e', to: 1,
    write: { e: 1536 }, after: ['a', 'e', 'b', 'c', 'd'] },
  { why: 'to the top', tasks: ordered, visible: ['a', 'b', 'c', 'd', 'e'], id: 'c', to: 0, write: { c: 0 }, after: ['c', 'a', 'b', 'd', 'e'] },
  { why: 'to the bottom', tasks: ordered, visible: ['a', 'b', 'c', 'd', 'e'], id: 'b', to: 4, write: { b: 6144 }, after: ['a', 'c', 'd', 'e', 'b'] },
  { why: 'inside a filtered view: lands just before the shown row, hidden rows stay put', tasks: ordered, visible: ['b', 'd', 'e'], id: 'e', to: 1,
    write: { e: 3584 }, after: ['a', 'b', 'c', 'e', 'd'] },
  { why: 'inside a filtered view, to its end', tasks: ordered, visible: ['a', 'b', 'd'], id: 'a', to: 2, write: { a: 4608 }, after: ['b', 'c', 'd', 'a', 'e'] },
  { why: 'dropped where it was', tasks: ordered, visible: ['a', 'b', 'c'], id: 'b', to: 1, write: {}, after: ['a', 'b', 'c', 'd', 'e'] },
  { why: 'no room left between two neighbours: renumber',
    tasks: [t('a', { order: 1 }), t('b', { order: 1 + Number.EPSILON }), t('c', { order: 5 })], visible: ['a', 'b', 'c'], id: 'c', to: 1,
    write: { a: 1024, c: 2048, b: 3072 }, after: ['a', 'c', 'b'] },
]

const fin = [
  t('a', { done: '2026-12-27T03:00:00Z', deadline: '2026-12-27' }),
  t('b', { done: '2026-12-26T19:00:00Z', deadline: '2026-12-26' }), // already the 27th in India: late
  t('c', { done: '2026-12-26T10:00:00Z' }),
  t('d', { done: '2026-12-25T10:00:00Z', deadline: '2026-12-25T18:00' }),
  t('e', { done: '2026-03-01T10:00:00Z' }),
  t('f', { done: '2026-03-02T10:00:00Z' }),
  t('g', { done: '2026-03-03T10:00:00Z' }),
  t('h', { done: '2026-03-04T10:00:00Z' }),
  t('old', { done: '2025-12-31T10:00:00Z' }),
  t('x', { done: '2026-12-27T03:00:00Z', deleted: true }),
  t('open'),
]
const history = [
  { why: 'a day is the local day; on time means no later than the deadline', tz: 'Asia/Kolkata', year: 2026, now, tasks: fin,
    completed: [['a', '2026-12-27', true], ['b', '2026-12-27', false], ['c', '2026-12-26', null], ['d', '2026-12-25', true],
      ['h', '2026-03-04', null], ['g', '2026-03-03', null], ['f', '2026-03-02', null], ['e', '2026-03-01', null], ['old', '2025-12-31', null]],
    expect: { days: { '2026-12-27': 2, '2026-12-26': 1, '2026-12-25': 1, '2026-03-04': 1, '2026-03-03': 1, '2026-03-02': 1, '2026-03-01': 1 },
      months: [0, 0, 4, 0, 0, 0, 0, 0, 0, 0, 0, 4], total: 8, onTime: 2, late: 1, streak: 3, best: 4 } },
  { why: 'nothing finished today yet: the streak still counts up to yesterday', tz: 'Asia/Kolkata', year: 2026, now: '2026-12-28T08:00', tasks: fin.slice(0, 4),
    completed: [['a', '2026-12-27', true], ['b', '2026-12-27', false], ['c', '2026-12-26', null], ['d', '2026-12-25', true]],
    expect: { days: { '2026-12-27': 2, '2026-12-26': 1, '2026-12-25': 1 }, months: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4], total: 4, onTime: 2, late: 1, streak: 3, best: 3 } },
]

writeFileSync(new URL('../fixtures/deadlines.json', import.meta.url), JSON.stringify({ now, lists, moves, history, carry: { why: 'colour carries to the next occurrence, a dragged order does not', today: '2026-12-27', task: { id: 'r', type: 'task', f: { title: { v: 'Gym', t: '001', b: '' }, deadline: { v: '2026-12-27', t: '001', b: '' }, repeat: { v: { every: 'day', n: 1 }, t: '001', b: '' }, color: { v: 'red', t: '002', b: '' }, order: { v: 1024, t: '003', b: '' } } }, expectColor: 'red' }, levels: [[0, 0], [1, 1], [2, 2], [3, 3], [4, 3], [5, 4], [40, 4]] }, null, 1) + '\n')
