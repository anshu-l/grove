import { addDays, dateOf, dayInMonth, daysBetween, monthIndex, timeOf, weekday } from './dates.js'
import { ZERO } from './hlc.js'
import { edit, newer, val } from './merge.js'

/** First date the rule gives after `anchor` that is not before `today`. */
export function nextDate(rule, anchor, today) {
  const ok = d => d > anchor && d >= today
  const n = Math.max(1, rule.n || 1)
  if (rule.every === 'day') {
    const behind = Math.max(0, daysBetween(anchor, today))
    return addDays(anchor, Math.max(1, Math.ceil(behind / n)) * n)
  }
  if (rule.every === 'weekday') {
    let d = addDays(anchor, 1)
    if (d < today) d = today
    while (weekday(d) > 5) d = addDays(d, 1)
    return d
  }
  if (rule.every === 'week') {
    const days = rule.days?.length ? [...rule.days].sort((a, b) => a - b) : [weekday(anchor)]
    const monday = addDays(anchor, 1 - weekday(anchor))
    const skip = Math.max(0, Math.floor(daysBetween(monday, today) / (7 * n)))
    for (let w = skip; ; w++) {
      for (const day of days) {
        const d = addDays(monday, w * 7 * n + day - 1)
        if (ok(d)) return d
      }
    }
  }
  if (rule.every === 'month') {
    const day = rule.day || +anchor.slice(8, 10), from = monthIndex(anchor)
    const skip = Math.max(0, Math.floor((monthIndex(today) - from) / n))
    for (let k = skip; ; k++) {
      const d = dayInMonth(from + k * n, day)
      if (ok(d)) return d
    }
  }
  throw new Error('unknown repeat rule')
}

const COPIED = ['title', 'notes', 'list', 'prio', 'duration', 'repeat', 'reminders', 'rank']

/**
 * The occurrence after `task`, as { id, date, f } with plain values, plus the stamp each value was
 * copied from. Same id, same values and same stamps on every device that computes it.
 */
export function nextOccurrence(task, today) {
  const tpl = val(task, 'template')
  const from = name => (tpl && name in tpl ? { v: tpl[name], t: task.f.template.t } : task.f[name])
  const v = name => from(name)?.v ?? null
  const rule = v('repeat')
  const start = v('start'), deadline = v('deadline')
  const anchorText = start || deadline
  if (!rule || !anchorText) return null
  const anchor = dateOf(anchorText)
  const date = nextDate(rule, anchor, today)
  const move = s => {
    const d = addDays(dateOf(s), daysBetween(anchor, date))
    return timeOf(s) ? `${d}T${timeOf(s)}` : d
  }
  const series = val(task, 'series') || task.id
  const id = `${series}:${date}`
  const f = {}
  const put = (name, value, t) => { if (value !== null) f[name] = { v: value, t, b: t } }
  for (const name of COPIED) put(name, v(name), from(name)?.t)
  // Colour carries on but is never part of "only this one": it is always taken from the task itself. `order` does not carry.
  put('color', val(task, 'color') ?? null, task.f.color?.t)
  const moved = [from('start')?.t, from('deadline')?.t].filter(Boolean).sort().pop()
  if (start) put('start', move(start), moved)
  if (deadline) put('deadline', move(deadline), moved)
  put('series', series, ZERO)
  put('created', `${date}T00:00:00Z`, ZERO)
  return { id, type: 'task', date, f }
}

export const stepKey = id => id.slice(id.lastIndexOf('/') + 1)

/**
 * Records to write when an occurrence is completed or skipped: the next task and its unticked steps.
 * `get(id)` returns a stored record or undefined. `t` is the stamp of the completion itself.
 * Copied fields keep the stamp they came from, so a late copy never overwrites a newer edit.
 * `deleted:false` carries the completion's stamp, so undo and completion settle both tasks alike.
 */
export function createNext(task, steps, today, t, get = () => undefined) {
  const next = nextOccurrence(task, today)
  if (!next) return []
  const out = []
  const add = rec => {
    const old = get(rec.id)
    const f = { ...old?.f }
    for (const [name, x] of Object.entries(rec.f)) f[name] = f[name] ? newer(f[name], x) : x
    out.push(edit({ id: rec.id, type: rec.type, f }, { deleted: false }, t))
  }
  add({ id: next.id, type: 'task', f: next.f })
  for (const s of steps.filter(s => val(s, 'deleted') !== true)) {
    const f = { task: { v: next.id, t: ZERO, b: ZERO } }
    for (const name of ['title', 'rank']) if (s.f[name]) f[name] = { v: s.f[name].v, t: s.f[name].t, b: s.f[name].t }
    add({ id: `${next.id}/${stepKey(s.id)}`, type: 'step', f })
  }
  return out
}

/**
 * Two devices that complete the same occurrence on different days create different next dates.
 * Returns ids of the earlier open occurrences nobody has edited. Leave these out of every view and
 * alert, but never delete them: another device may be completing or undoing one right now.
 */
export function extraOccurrences(tasks) {
  const open = new Map()
  for (const r of tasks) {
    if (r.type !== 'task' || !r.id.includes(':') || val(r, 'deleted') === true || val(r, 'done')) continue
    const s = val(r, 'series')
    if (s) open.set(s, [...(open.get(s) || []), r])
  }
  const out = []
  for (const list of open.values()) {
    list.sort((a, b) => (a.id < b.id ? -1 : 1))
    for (const r of list.slice(0, -1)) {
      const untouched = Object.entries(r.f).every(([name, x]) => name === 'deleted' || x.b === x.t)
      if (untouched) out.push(r.id)
    }
  }
  return out.sort()
}
