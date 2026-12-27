// The Deadlines list, its filters, hand-made order, history and yearly heatmap. Tasks are plain values, as in today.js.
import { addDays, dateOf, daysBetween, timeOf, toLocal } from './dates.js'
import { passed } from './today.js'

export const COLORS = ['red', 'orange', 'blue', 'green'] // red = urgent, orange = important. Anything else is "no colour".

export const dueOf = t => t.deadline || t.start || null

export function bucket(t, now) {
  const due = dueOf(t)
  if (!due) return 'none'
  if (passed(t.deadline, now)) return 'overdue'
  const d = daysBetween(dateOf(now), dateOf(due))
  return d < 0 ? 'earlier' : d === 0 ? 'today' : d === 1 ? 'tomorrow' : d <= 7 ? 'week' : 'later'
}

const FILTERS = { today: ['overdue', 'earlier', 'today'], tomorrow: ['tomorrow'], week: ['week'] }

const str = (a, b) => (a === b ? 0 : (a ?? '~') < (b ?? '~') ? -1 : 1)
const tie = (a, b) => (b.prio || 0) - (a.prio || 0) || str(a.created, b.created) || str(a.id, b.id)
// A date without a time is due at the end of that day; no date sorts last.
const when = t => { const d = dueOf(t); return !d ? '~' : timeOf(d) ? d : d + 'T24:00' }
const byDue = (a, b) => str(when(a), when(b)) || tie(a, b)
const placed = t => typeof t.order === 'number' && Number.isFinite(t.order)

/** Open tasks. Ones the user has dragged keep their order; the others slot in before the first later due date. */
export function list(tasks, now) {
  const open = tasks.filter(t => !t.deleted && !t.done)
  const out = open.filter(placed).sort((a, b) => a.order - b.order || tie(a, b))
  for (const t of open.filter(t => !placed(t)).sort(byDue)) {
    const i = out.findIndex(x => when(x) > when(t))
    out.splice(i < 0 ? out.length : i, 0, t)
  }
  return out
}

export const filter = (rows, name, now) => (FILTERS[name] ? rows.filter(t => FILTERS[name].includes(bucket(t, now))) : rows)

const STEP = 1024
/**
 * Drag `id` so that it ends up at position `to` of the rows on screen (`visible`, ids in order, a part of `rows`).
 * Returns the `order` values to write, as { id: number }. Usually only the dragged task changes.
 */
export function move(rows, visible, id, to) {
  const rest = visible.filter(x => x !== id)
  if (!rest.length || visible.indexOf(id) === to) return {}
  const all = rows.map(t => t.id).filter(x => x !== id)
  const at = to < rest.length ? all.indexOf(rest[Math.max(0, to)]) : all.indexOf(rest[rest.length - 1]) + 1
  all.splice(at, 0, id)
  const value = new Map(rows.map(t => [t.id, placed(t) ? t.order : null]))
  const others = all.filter(x => x !== id).map(x => value.get(x))
  if (others.every((v, i) => v !== null && (i === 0 || v > others[i - 1]))) {
    const before = value.get(all[at - 1]), after = value.get(all[at + 1])
    const mid = before == null ? after - STEP : after == null ? before + STEP : (before + after) / 2
    if ((before == null || mid > before) && (after == null || mid < after)) return { [id]: mid }
  }
  const out = {}
  all.forEach((x, i) => { if (value.get(x) !== (i + 1) * STEP) out[x] = (i + 1) * STEP })
  return out
}

/** Finished tasks, newest first, each with the local day it was finished on. */
export const completed = (tasks, tz = 'UTC') => tasks
  .filter(t => !t.deleted && t.done)
  .sort((a, b) => str(b.done, a.done) || str(a.id, b.id))
  .map(t => ({ id: t.id, day: dateOf(toLocal(t.done, tz)), onTime: t.deadline ? !passed(t.deadline, toLocal(t.done, tz)) : null }))

/** 0 none, 1 one, 2 two, 3 three or four, 4 five or more. */
export const level = n => (n >= 5 ? 4 : n >= 3 ? 3 : n)

export function heatmap(tasks, year, now, tz = 'UTC') {
  const all = completed(tasks, tz)
  const mine = all.filter(c => +c.day.slice(0, 4) === year)
  const days = {}, months = Array(12).fill(0)
  for (const c of mine) {
    days[c.day] = (days[c.day] || 0) + 1
    months[+c.day.slice(5, 7) - 1]++
  }
  const worked = [...new Set(all.map(c => c.day))].sort()
  let best = 0, run = 0
  worked.forEach((d, i) => { run = i && daysBetween(worked[i - 1], d) === 1 ? run + 1 : 1; best = Math.max(best, run) })
  const has = new Set(worked), today = dateOf(now)
  let streak = 0
  for (let d = has.has(today) ? today : addDays(today, -1); has.has(d); d = addDays(d, -1)) streak++
  return {
    days, months, total: mine.length,
    onTime: mine.filter(c => c.onTime === true).length, late: mine.filter(c => c.onTime === false).length,
    streak, best,
  }
}
