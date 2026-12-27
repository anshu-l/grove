// What the Today screen and the widget show. Tasks are plain values: { id, title, start, ... }.
import { dateOf, daysBetween, minutes, timeOf, toLocal, weekday } from './dates.js'

const DAYS = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']

export function timeLabel(hhmm, h24 = false) {
  if (h24) return hhmm
  const m = minutes(hhmm), h = Math.floor(m / 60)
  return `${h % 12 || 12}${m % 60 ? ':' + hhmm.slice(3) : ''} ${h < 12 ? 'am' : 'pm'}`
}

/** A deadline with a time passes after that minute; a date passes when the day is over. */
export const passed = (deadline, now) => !!deadline && (timeOf(deadline) ? deadline < now : deadline < dateOf(now))

export function durationLabel(min) {
  const h = Math.floor(min / 60), m = min % 60
  return [h && `${h} h`, m && `${m} min`].filter(Boolean).join(' ')
}

const num = (a, b) => (a ?? Infinity) === (b ?? Infinity) ? 0 : (a ?? Infinity) - (b ?? Infinity)
const str = (a, b) => (a === b ? 0 : (a ?? '~') < (b ?? '~') ? -1 : 1)
const first = (...c) => c.find(x => x) || 0
const tie = (a, b) => first((b.prio || 0) - (a.prio || 0), str(a.created, b.created), str(a.id, b.id))

export function today(tasks, now, tz = 'UTC') {
  const day = dateOf(now), at = minutes(timeOf(now))
  const live = tasks.filter(t => !t.deleted && !t.done)
  const on = s => !!s && dateOf(s) === day
  const overdue = [], rows = []
  for (const t of live) {
    const late = passed(t.deadline, now)
    if (on(t.start) || on(t.deadline)) {
      const useStart = on(t.start) && timeOf(t.start)
      const time = useStart ? timeOf(t.start) : on(t.deadline) ? timeOf(t.deadline) : null
      rows.push({ t, time, kind: time ? (useStart ? 'start' : 'deadline') : null, overdue: late })
    } else if (late) overdue.push({ t, reason: 'deadline', key: t.deadline })
    else if (t.start && dateOf(t.start) < day) overdue.push({ t, reason: 'start', key: t.start })
  }
  const end = s => (timeOf(s) ? s : s + 'T24:00')
  overdue.sort((a, b) => first(str(end(a.key), end(b.key)), tie(a.t, b.t)))
  const timed = rows.filter(r => r.time).sort((a, b) => first(str(a.time, b.time), num(a.t.rank, b.t.rank), tie(a.t, b.t)))
  const any = rows.filter(r => !r.time).sort((a, b) => first(num(a.t.rank, b.t.rank), tie(a.t, b.t)))

  // Busy until: a start blocks its duration (30 min if not given); a deadline blocks nothing.
  const ends = r => minutes(r.time) + (r.kind === 'start' ? r.t.duration || 30 : 0)
  const next = timed.find(r => (r.kind === 'start' ? ends(r) > at : minutes(r.time) >= at)) || any[0] || timed.at(-1)
  const gaps = []
  let busy = 0
  timed.forEach((r, i) => {
    if (i) {
      const free = Math.floor((minutes(r.time) - Math.max(busy, at)) / 5) * 5
      if (free >= 30) gaps.push({ before: r.t.id, minutes: free, label: `${durationLabel(free)} free` })
    }
    busy = Math.max(busy, ends(r))
  })
  const doneToday = tasks.some(t => !t.deleted && t.done && dateOf(toLocal(t.done, tz)) === day)
  const row = r => ({ id: r.t.id, time: r.time, kind: r.kind, overdue: r.overdue })
  return {
    overdue: overdue.map(o => ({ id: o.t.id, reason: o.reason })),
    timed: timed.map(row),
    anyTime: any.map(row),
    next: next ? next.t.id : null,
    gaps,
    empty: overdue.length || rows.length ? null : doneToday ? 'allDone' : 'nothing',
  }
}

export function deadlineLabel(deadline, now, h24 = false) {
  const day = dateOf(now), d = dateOf(deadline), ahead = daysBetween(day, d), t = timeOf(deadline)
  const date = `${+d.slice(8)} ${MONTHS[+d.slice(5, 7) - 1]}`
  if (ahead < 0) return date
  const time = t && timeLabel(t, h24)
  if (ahead === 0) return time || 'Today'
  if (ahead < 7) return DAYS[weekday(d) - 1] + (time ? ' ' + time : '')
  return date
}

/** Widget rows: open tasks with a deadline, earliest first. `lists` = [{ id, hidden, deleted }]. */
export function widget(tasks, lists, now, limit = 5, h24 = false) {
  const hidden = new Set(lists.filter(l => l.hidden && !l.deleted).map(l => l.id))
  const due = tasks.filter(t => !t.deleted && !t.done && t.deadline && !hidden.has(t.list))
  const key = t => t.deadline.length > 10 ? t.deadline : t.deadline + 'T24:00'
  due.sort((a, b) => first(str(key(a), key(b)), tie(a, b)))
  const rows = due.slice(0, limit)
  return {
    heading: rows.length && rows.every(t => dateOf(t.deadline) === dateOf(now)) ? 'Due today' : 'Deadlines',
    rows: rows.map(t => ({ id: t.id, label: deadlineLabel(t.deadline, now, h24), overdue: passed(t.deadline, now) })),
    more: due.length - rows.length,
  }
}

/** New `start` for "Move to today". The deadline is never touched. */
export function moveToToday(start, now) {
  const day = dateOf(now), t = start && timeOf(start)
  if (start && dateOf(start) === day) return start
  return t && t > timeOf(now) ? `${day}T${t}` : day
}

