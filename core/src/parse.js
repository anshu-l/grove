// parse(text, instant, tz) -> { title, start?, deadline?, duration?, prio?, list?, repeat?, spans[] }
// The rules are written out in fixtures/README.md. Change both together.
import W from '../fixtures/words.json' with { type: 'json' }
import { addDays, clock as hhmm, dateOf, dayInMonth, daysBetween, lastDay, minutes, monthIndex, timeOf, toLocal, weekday, ymd } from './dates.js'

const has = (list, w) => list.includes(w)
const own = (map, w) => (w !== null && Object.hasOwn(map, w) ? map[w] : undefined)
const OPENERS = '("\'[{“‘', CLOSERS = '.,;:!?)"\'’”]}।…'

export function fold(s) {
  return s.toLowerCase()
    .replace(/[\u0966-\u096f]/g, c => String.fromCharCode(c.charCodeAt(0) - 0x0966 + 48))
    .replace(/[\u0958-\u095f]/g, c => 'कखगजडढफय'[c.charCodeAt(0) - 0x0958])
    .replace(/\u093c/g, '').replace(/\u0901/g, '\u0902').replace(/’/g, "'")
}

/** Whitespace chunks. a..b is the chunk, s..e the word without outer punctuation, w the folded word. */
export function tokenize(text) {
  return [...text.matchAll(/[^\s]+/g)].flatMap(m => {
    // "3-4pm" is three words: 3, -, 4pm
    const r = /^([("']*\d{1,2}(?:[:.]\d{2})?(?:am|pm)?)([-–])(\d{1,2}(?:[:.]\d{2})?(?:am|pm)?[.,;:!?)"']*)$/i.exec(m[0])
    if (!r) return [[m[0], m.index]]
    return [[r[1], m.index], [r[2], m.index + r[1].length], [r[3], m.index + r[1].length + 1]]
  }).map(([raw, a]) => {
    const b = a + raw.length
    if (/^!+$/.test(raw)) return { a, b, s: a, e: b, w: '!', tail: '' }
    let s = 0, e = raw.length
    while (s < e && OPENERS.includes(raw[s])) s++
    while (e > s && CLOSERS.includes(raw[e - 1])) e--
    return { a, b, s: a + s, e: a + e, w: fold(raw.slice(s, e)), tail: raw.slice(e) }
  })
}

/** Finds every detail in the tokens. Returns items { kind, i, j, ... } covering tokens i..j-1. */
export function recognise(tk, today) {
  const n = tk.length
  const w = i => (i >= 0 && i < n ? tk[i].w : null)
  const int = (i, words = true, hindi = false) => {
    if (w(i) === null) return undefined
    if (/^\d{1,2}$/.test(w(i))) return +w(i)
    return (words ? own(W.numbers, w(i)) : undefined) ?? (hindi ? own(W.hindiNumbers, w(i)) : undefined)
  }

  // --- lengths of time -------------------------------------------------------------------------
  function length(i) { // -> { j, min }
    let m = /^(\d{1,3}(?:\.\d{1,2})?)(m|min|mins|minute|minutes|h|hr|hrs|hour|hours)$/.exec(w(i) || '')
    let min, j, unit
    if (m) { unit = W.units[m[2]]; min = +m[1] * (unit === 'hour' ? 60 : 1); j = i + 1 }
    else if ((m = /^(\d{1,2})h(\d{1,2})m?$/.exec(w(i) || ''))) return done(i + 1, +m[1] * 60 + +m[2])
    else if (w(i) === 'half') {
      j = i + 1
      if (w(j) === 'an') j++
      return own(W.units, w(j)) === 'hour' ? done(j + 1, 30) : null
    } else {
      unit = own(W.units, w(i + 1))
      if (unit !== 'min' && unit !== 'hour') return null
      if (w(i + 1).length === 1 && !/^\d/.test(w(i))) return null
      let q
      if (/^\d{1,3}(\.\d{1,2})?$/.test(w(i) || '')) q = +w(i)
      else if (w(i) === 'a' || w(i) === 'an') q = 1
      else if (unit === 'hour' && has(W.half, w(i))) q = 0.5
      else if (unit === 'hour' && has(W.oneAndHalf, w(i))) q = 1.5
      else if (unit === 'hour' && has(W.twoAndHalf, w(i))) q = 2.5
      else q = int(i, true, true)
      if (q === undefined) return null
      min = q * (unit === 'hour' ? 60 : 1); j = i + 2
    }
    if (unit === 'hour' && Number.isInteger(min / 60)) { // "1 hour 30 min", "1h 30m"
      const a = /^(\d{1,2})(m|min|mins|minutes)$/.exec(w(j) || '')
      if (a && +a[1] < 60) return done(j + 1, min + +a[1])
      if (/^\d{1,2}$/.test(w(j) || '') && own(W.units, w(j + 1)) === 'min' && +w(j) < 60) return done(j + 2, min + +w(j))
    }
    return done(j, min)
  }
  function done(j, min) { min = Math.round(min); return min >= 1 && min <= 1440 ? { j, min } : null }

  // --- "in 3 days", "3 din baad", "in 2 hours" --------------------------------------------------
  function relative(i) {
    const lead = w(i) === 'in' || w(i) === 'after'
    const k = lead ? i + 1 : i
    const len = length(k)
    if (len) {
      if (lead) return { j: len.j, ahead: len.min }
      return has(W.later, w(len.j)) ? { j: len.j + 1, ahead: len.min } : null
    }
    const q = w(k) === 'a' || w(k) === 'an' ? 1 : int(k, true, true), unit = own(W.units, w(k + 1))
    if (!q || !unit) return null
    let j = k + 2
    if (!lead) { if (!has(W.later, w(j))) return null; j++ }
    if (unit === 'day') return { j, date: addDays(today, q) }
    if (unit === 'week') return { j, date: addDays(today, q * 7) }
    if (unit === 'month') return { j, date: dayInMonth(monthIndex(today) + q, +today.slice(8)) }
    return null
  }

  // --- dates ------------------------------------------------------------------------------------
  function real(y, m, d) { return m >= 1 && m <= 12 && d >= 1 && d <= lastDay(y, m) ? ymd(y, m, d) : null }
  function dayMonth(d, m, y) {
    if (y !== undefined) return real(y < 100 ? 2000 + y : y, m, d)
    for (let year = +today.slice(0, 4), k = 0; k < 9; k++) {
      const x = real(year + k, m, d)
      if (x && x >= today) return x
    }
    return null
  }
  function nextDayOfMonth(day) {
    if (day < 1 || day > 31) return null
    for (let k = monthIndex(today); ; k++) {
      const x = dayInMonth(k, day)
      if (+x.slice(8) === day && x >= today) return x
    }
  }
  const ordinal = i => { const m = /^(\d{1,2})(st|nd|rd|th)$/.exec(w(i) || ''); return m ? +m[1] : undefined }
  const plainDay = i => ordinal(i) ?? (/^\d{1,2}$/.test(w(i) || '') ? +w(i) : undefined)
  const year = i => (/^20\d\d$/.test(w(i) || '') ? +w(i) : undefined)
  const comingWeekday = d => addDays(today, (d - weekday(today) + 7) % 7 || 7)

  function date(i, lead, before) { // -> { j, date }
    const x = w(i)
    if (!x) return null
    let m
    if (x === 'day' && w(i + 1) === 'after') {
      if (w(i + 2) === 'tomorrow') return { j: i + 3, date: addDays(today, 2) }
      return i + 2 >= n || whenAhead(i + 2) ? { j: i + 2, date: addDays(today, 2) } : null
    }
    if (own(W.relativeDays, x) !== undefined) return { j: i + 1, date: addDays(today, W.relativeDays[x]) }
    if (has(W.nextWords, x) && own(W.weekdays, w(i + 1))) {
      return { j: i + 2, date: addDays(today, 7 - weekday(today) + W.weekdays[w(i + 1)]) }
    }
    if (has(W.thisWords, x) && own(W.weekdays, w(i + 1))) return { j: i + 2, date: comingWeekday(W.weekdays[w(i + 1)]) }
    if (own(W.weekdays, x) && !(has(W.riskyWeekdays, x) && !lead && !before && !whenAhead(i + 1))) {
      return { j: i + 1, date: comingWeekday(W.weekdays[x]) }
    }
    if ((m = /^(20\d\d)-(\d{2})-(\d{2})$/.exec(x))) { const d = real(+m[1], +m[2], +m[3]); return d && { j: i + 1, date: d } }
    if ((m = /^(\d{1,2})\/(\d{1,2})(?:\/(\d{2}|20\d\d))?$/.exec(x))) {
      if (!lead && ['1/2', '1/3', '2/3', '1/4', '3/4', '24/7'].includes(x)) return null
      const d = dayMonth(+m[1], +m[2], m[3] === undefined ? undefined : +m[3])
      return d && { j: i + 1, date: d }
    }
    if (plainDay(i) !== undefined) {
      const k = w(i + 1) === 'of' ? i + 2 : i + 1
      if (own(W.months, w(k))) {
        const d = dayMonth(plainDay(i), W.months[w(k)], year(k + 1))
        return d && { j: k + 1 + (year(k + 1) ? 1 : 0), date: d }
      }
      if (has(W.tarikh, w(i + 1))) { const d = nextDayOfMonth(plainDay(i)); return d && { j: i + 2, date: d } }
      if (lead && ordinal(i) !== undefined && !has(W.notHourNext, w(i + 1))) {
        const d = nextDayOfMonth(ordinal(i)); return d && { j: i + 1, date: d }
      }
      return null
    }
    if (own(W.months, x) && plainDay(i + 1) !== undefined) {
      const d = dayMonth(plainDay(i + 1), W.months[x], year(i + 2))
      return d && { j: i + 2 + (year(i + 2) ? 1 : 0), date: d }
    }
    return null
  }

  // --- clock times ------------------------------------------------------------------------------
  // -> { j, h, m, exact }. `lead`: 2 after at/by/@/due/deadline, 1 after other prefixes, 0 none.
  function clock(i, lead, before) {
    const x = w(i)
    if (!x) return null
    const mk = (j, h, m, exact) => {
      if (m > 59) return null
      const ap = own(W.ampm, w(j))
      if (!exact && ap && h >= 1 && h <= 12) return { j: j + 1, h: (h % 12) + (ap === 'pm' ? 12 : 0), m, exact: true }
      if (h > 23) return null
      return { j, h, m, exact: exact || h === 0 || h > 12 }
    }
    let m
    if ((m = /^(\d{1,2})(?:[:.](\d{2}))?(am|pm|a\.m|p\.m)$/.exec(x))) {
      const h = +m[1]
      return h >= 1 && h <= 12 ? mk(i + 1, (h % 12) + (m[3][0] === 'p' ? 12 : 0), +(m[2] || 0), true) : null
    }
    if (x === 'noon' || x === 'midnight') {
      if (!lead && !before && i + 1 < n && !date(i + 1, 0, false)) return null
      return x === 'noon' ? { j: i + 1, h: 12, m: 0, exact: true } : { j: i + 1, h: 23, m: 59, exact: true }
    }
    if ((x === 'half' || x === 'quarter') && (w(i + 1) === 'past' || (x === 'quarter' && w(i + 1) === 'to'))) {
      const h = int(i + 2)
      if (!h || h > 12) return null
      const back = w(i + 1) === 'to'
      return mk(i + 3, back ? h - 1 || 12 : h, x === 'half' ? 30 : back ? 45 : 15, false)
    }
    // Hindi: 6 baje, saade 6 baje, dedh baje
    const baje = k => has(W.baje, w(k))
    if (has(W.oneAndHalf, x) && baje(i + 1)) return mk(i + 2, 1, 30, false)
    if (has(W.twoAndHalf, x) && baje(i + 1)) return mk(i + 2, 2, 30, false)
    const plus = has(W.plusHalf, x) ? 30 : has(W.plusQuarter, x) ? 15 : has(W.minusQuarter, x) ? -15 : 0
    if (plus) {
      const h = int(i + 1, true, true)
      if (!h || h > 12 || !baje(i + 2)) return null
      return plus > 0 ? mk(i + 3, h, plus, false) : mk(i + 3, h - 1 || 12, 45, false)
    }
    if ((m = /^(\d{1,2})([:.])(\d{2})$/.exec(x))) {
      const tail = baje(i + 1) ? 2 : 1
      if (m[2] === '.' && tail === 1 && !lead && !own(W.ampm, w(i + 1))) return null
      return mk(i + tail, +m[1], +m[3], m[1].length === 2 && m[1][0] === '0')
    }
    const hi = int(i, true, true)
    if (hi !== undefined && (baje(i + 1) || w(i + 1) === "o'clock")) return mk(i + 2, hi, 0, false)
    const h = int(i)
    if (h === undefined) return null
    if (own(W.ampm, w(i + 1))) return h >= 1 && h <= 12 ? mk(i + 1, h, 0, false) : null
    const mw = own(W.minuteWords, w(i + 1))
    if (mw && (lead || own(W.ampm, w(i + 2)))) return mk(i + 2, h, mw, false)
    if (!lead || h < 1 || h > 23 || has(W.notHourNext, w(i + 1)) || own(W.units, w(i + 1))) return null
    if (lead === 1 && i + 1 < n && !tk[i].tail && !whenAhead(i + 1)) return null
    return mk(i + 1, h, 0, false)
  }
  /** "3 to 4 pm", "3-4pm", "5 se 6 baje": one of the two ends must be a clear time. */
  function range(i) {
    let a = clock(i, 0, false)
    const clear = !!a
    if (!a) { const h = int(i, true, true); if (!h || h > 12) return null; a = { j: i + 1, h, m: 0, exact: false } }
    if (!['to', '-', '–', ...W.se].includes(w(a.j))) return null
    let b = clock(a.j + 1, 0, false)
    if (!b && clear) { const h = int(a.j + 1); if (h >= 1 && h <= 12 && !own(W.units, w(a.j + 2)) && !has(W.notHourNext, w(a.j + 2))) b = { j: a.j + 2, h, m: 0, exact: false } }
    if (!b) return null
    return { j: b.j, h: a.h, m: a.m, exact: a.exact, to: { h: b.h, m: b.m, exact: b.exact } }
  }

  function whenAhead(i) {
    if (i >= n) return false
    const k = w(i) === 'at' || w(i) === '@' ? i + 1 : i
    if (k > i) return !!clock(k, 2, false)
    return !!own(W.dayparts, w(i)) || w(i) === 'tonight' || !!clock(i, 0, false) || has(W.deadlineSuffix, w(i)) ||
      (!has(W.riskyWeekdays, w(i)) && !!date(i, 0, false))
  }

  // --- one date, time or part of the day, with the words around it ------------------------------
  function when(i, prev) {
    const before = !!prev && prev.j === i
    let k = i, role = null, lead = 0, any = false
    if (has(W.deadlinePrefix, w(k)) || has(W.startPrefix, w(k))) {
      const word = w(k)
      role = has(W.deadlinePrefix, word) ? 'deadline' : word === 'from' || word === 'starting' ? 'start' : null
      lead = has(W.openHourPrefix, word) ? 2 : word === 'on' || word === 'for' ? 0 : 1
      any = true; k++
      while (has(W.afterPrefix, w(k))) { if (has(W.openHourPrefix, w(k))) lead = 2; k++ }
    } else if (w(k) === 'the' && w(k + 1) === 'day' && w(k + 2) === 'after') k++
    let hit = null
    const rel = relative(w(i) === 'after' ? i : k)
    if (rel) hit = rel.date ? { j: rel.j, date: rel.date } : { j: rel.j, ahead: rel.ahead }
    if (!hit) hit = range(k)
    if (!hit) hit = date(k, any, before && prev.clock)
    if (!hit) { const c = clock(k, lead, before); if (c) hit = { j: c.j, clock: c } }
    else if (hit.h !== undefined) hit = { j: hit.j, clock: hit }
    if (!hit && w(k) === 'tonight') hit = { j: k + 1, date: today, part: 'night' }
    if (!hit) hit = daypart(k, any, before)
    if (!hit) return null
    let j = hit.j
    const prefixed = role !== null, plain = role
    if (has(W.deadlineSuffix, w(j))) { role = 'deadline'; j++ }
    else if (has(W.se, w(j))) { j++; if (has(W.before, w(j))) { role = 'deadline'; j++ } }
    else if (has(W.ke, w(j)) && has(W.liye, w(j + 1))) j += 2
    else if (has(W.particles, w(j))) { j++; if (has(W.deadlineSuffix, w(j))) { role = 'deadline'; j++ } }
    if (hit.clock?.to) role = plain // "6 se 8 baje tak" is a range, not a deadline
    return { ...hit, kind: 'when', i, j, role, prefixed, suffixed: role !== plain }
  }
  function daypart(k, any, before) {
    if (w(k) === 'this' && own(W.dayparts, w(k + 1))) return { j: k + 2, date: today, part: W.dayparts[w(k + 1)] }
    if (w(k) === 'in' && w(k + 1) === 'the' && own(W.dayparts, w(k + 2))) return { j: k + 3, part: W.dayparts[w(k + 2)] }
    const part = own(W.dayparts, w(k))
    if (!part) return null
    let a = k + 1
    const particle = has(W.particles, w(a)) && !has(['ka', 'ke', 'ki', 'का', 'के', 'की'], w(a))
    if (particle) a++
    const follows = w(a) === 'at' || w(a) === '@' ? clock(a + 1, 2, true) : clock(a, 0, true)
    return any || before || particle || follows || has(W.deadlineSuffix, w(a)) ? { j: k + 1, part } : null
  }

  // --- repeats ----------------------------------------------------------------------------------
  function days(i) { // "mon, wed and fri"
    const list = []
    let j = i
    while (own(W.weekdays, w(j))) {
      list.push(W.weekdays[w(j++)])
      if (own(W.weekdays, w(j))) continue
      if (has(W.and, w(j)) && own(W.weekdays, w(j + 1))) j++
    }
    return list.length ? { j, days: [...new Set(list)].sort((a, b) => a - b) } : null
  }
  function onTail(hit) { // "every month on 1", "weekly on monday"
    let j = hit.j
    if (w(j) === 'on') { j++; if (w(j) === 'the') j++ }
    if (hit.rule.every === 'month') {
      const day = plainDay(j)
      if (day >= 1 && day <= 31 && (j > hit.j || has(W.tarikh, w(j + 1)))) {
        return { j: j + 1 + (has(W.tarikh, w(j + 1)) ? 1 : 0), rule: { ...hit.rule, day } }
      }
    }
    if (hit.rule.every === 'week' && j > hit.j) { const d = days(j); if (d) return { j: d.j, rule: { ...hit.rule, days: d.days } } }
    return hit
  }
  function repeat(i) { // -> { j, rule, part? }
    let hit = null
    if (has(W.dailyWords, w(i))) hit = { j: i + 1, rule: { every: 'day', n: 1 } }
    else if (w(i) === 'on' && w(i + 1) === 'weekdays') hit = { j: i + 2, rule: { every: 'weekday', n: 1 } }
    else if (has(W.every, w(i))) {
      let k = i + 1, q = 1
      if (w(k) === 'other') { q = 2; k++ }
      else if (int(k, true, true) && own(W.units, w(k + 1))) q = int(k++, true, true)
      const unit = own(W.units, w(k)), list = days(k)
      if (['day', 'week', 'month'].includes(unit)) hit = onTail({ j: k + 1, rule: { every: unit, n: q } })
      else if (has(W.dailyWords, w(k))) hit = { j: k + 1, rule: { every: 'day', n: 1 } }
      else if (w(k) === 'weekday' || w(k) === 'weekdays') hit = { j: k + 1, rule: { every: 'weekday', n: 1 } }
      else if (list) hit = { j: list.j, rule: { every: 'week', n: q, days: list.days } }
      else if (q === 1 && own(W.dayparts, w(k))) hit = { j: k + 1, rule: { every: 'day', n: 1 }, part: W.dayparts[w(k)] }
    }
    if (hit && has(W.particles, w(hit.j))) hit.j++
    return hit
  }

  // --- first pass, left to right ----------------------------------------------------------------
  const items = []
  const used = new Array(n).fill(false)
  const add = item => { items.push(item); for (let k = item.i; k < item.j; k++) used[k] = true }
  const once = kind => !items.some(x => x.kind === kind)
  let prev = null
  for (let i = 0; i < n;) {
    let item = null
    const x = w(i)
    if (x) {
      if (x === '!') item = { kind: 'prio', i, j: i + 1 }
      else if (x[0] === '#' && x.length > 1 && /[^\d]/.test(x.slice(1)) && once('list')) item = { kind: 'list', i, j: i + 1 }
      if (!item && once('repeat')) { const r = repeat(i); if (r) item = { ...r, kind: 'repeat', i } }
      if (!item) item = when(i, prev)
      if (!item && once('duration') && !has(W.every, w(i - 1))) {
        const f = x === 'for' ? 1 : 0, len = length(i + f)
        if (len && !['before', 'early', 'late', ...W.before].includes(w(len.j))) {
          let j = len.j
          if (has(W.ke, w(j)) && has(W.liye, w(j + 1))) j += 2
          else if (has(W.deadlineSuffix, w(j))) j++
          item = { kind: 'duration', i, j, min: len.min }
        }
      }
      if (!item && W.priorityPhrases.some(p => p[0] === x && p[1] === w(i + 1))) item = { kind: 'prio', i, j: i + 2 }
    }
    if (item) { add(item); i = item.j; prev = item.kind === 'when' || item.kind === 'repeat' ? item : null } else { i++; prev = null }
  }

  // --- second pass: words that only count in the right place ------------------------------------
  const free = (from, to) => { for (let k = from; k < to; k++) if (!used[k] && w(k) !== '') return false; return true }
  for (let again = true; again;) {
    again = false
    for (let i = 0; i < n; i++) {
      if (used[i] || !w(i)) continue
      let j = i + 1
      const touching = (i > 0 && used[i - 1]) || (j < n && used[j])
      if (own(W.quietRepeats, w(i)) && once('repeat')) {
        const [every, q] = W.quietRepeats[w(i)]
        const hit = onTail({ j, rule: { every, n: q } })
        if (free(hit.j, n) || touching || hit.j > j) { add({ kind: 'repeat', i, ...hit }); again = true }
      } else if (has(W.priority, w(i)) && !has(W.not, w(i - 1))) {
        if (has(W.hai, w(j)) && free(j + 1, n)) j++
        if (free(0, i) || free(j, n) || touching) { add({ kind: 'prio', i, j }); again = true }
      } else if (w(i) === 'high' && !has(W.not, w(i - 1))) {
        if (free(j, n) || used[j] || (tk[i].tail && free(0, i))) { add({ kind: 'prio', i, j }); again = true }
      }
    }
  }
  return items.sort((a, b) => a.i - b.i)
}

/** "compare today and tomorrow", "today or tomorrow": two dates joined by a word are not a plan. */
function plainDates(items, tk) {
  const drop = new Set()
  items.forEach((x, k) => {
    const y = items[k + 1]
    if (x.date && y?.date && x.j + 1 === y.i && W.joiners.includes(tk[x.j].w)) drop.add(x).add(y)
  })
  return items.filter(x => !drop.has(x))
}

/** Joins neighbouring dates and times, then picks the one start and the one deadline. */
function gather(items) {
  const groups = []
  let g = null
  for (const it of items) {
    if (it.kind !== 'when') { g = null; continue }
    const slots = ['date', 'clock', 'part', 'ahead'].filter(s => it[s] !== undefined)
    const joins = g && g.j === it.i && !g.closed && !(it.role && it.role !== g.role && it.prefixed) &&
      !slots.some(s => g[s] !== undefined) && g.ahead === undefined && it.ahead === undefined
    if (joins) { for (const s of slots) g[s] = it[s]; g.j = it.j; g.role = it.role || g.role }
    else { g = { i: it.i, j: it.j, role: it.role }; for (const s of slots) g[s] = it[s]; groups.push(g) }
    g.closed = it.suffixed
  }
  const pick = role => {
    const out = { parts: [] }
    for (const x of groups.filter(x => (x.role === 'deadline' ? 'deadline' : 'start') === role)) {
      const slots = ['date', 'clock', 'part', 'ahead'].filter(s => x[s] !== undefined)
      if (slots.some(s => out[s] !== undefined) || (out.parts.length && (out.ahead !== undefined || x.ahead !== undefined))) continue
      for (const s of slots) out[s] = x[s]
      out.parts.push(x)
    }
    return out.parts.length ? out : null
  }
  return { start: pick('start'), deadline: pick('deadline') }
}

/** Minutes of the day this clock may mean, in order. Over 1440 = after midnight of that night. */
function options(c, part) {
  if (c.exact) return { list: [c.h * 60 + c.m], guess: false }
  const h = c.h % 12
  if (part === 'morning') return { list: [h * 60 + c.m], guess: false }
  if (part === 'afternoon') return { list: [(h <= 7 ? h + 12 : h) * 60 + c.m], guess: false }
  if (part === 'evening') return { list: [(h + 12) * 60 + c.m], guess: false }
  if (part === 'night') {
    if (h === 0 && c.m === 0) return { list: [1439], guess: false }
    return { list: [(h < 6 ? h + 24 : h + 12) * 60 + c.m], guess: false }
  }
  return { list: [h, h + 12].map(x => x * 60 + c.m).filter(x => x >= 420 && x < 1320), guess: true }
}

export const parse = (text, instant, tz, options) => understand(text, instant, tz, options).task

/** Like parse, and says whether the text itself named a date (used to carry it to later tasks). */
export function understand(text, instant, tz, { ignore = [], carry = null } = {}) {
  const now = toLocal(instant, tz), today = dateOf(now), nowMin = minutes(timeOf(now))
  const tk = tokenize(text)
  for (const t of tk) if (ignore.some(([a, b]) => t.s < b && a < t.e)) t.w = null
  const items = plainDates(recognise(tk, today), tk)
  let { start: S, deadline: D } = gather(items)
  const rep = items.find(x => x.kind === 'repeat')
  if (rep?.part) { // "every morning"
    if (!S && !D) S = { parts: [] }
    if (S && !S.part) S.part = rep.part
  }
  const len = items.find(x => x.kind === 'duration')
  const out = {}
  let duration = len?.min

  const text2 = (date, min) => `${addDays(date, Math.floor(min / 1440))}T${hhmm(min % 1440)}`
  const at = instantMs => toLocal(instantMs, tz)
  const pickMin = (list, after) => list.find(x => x > after) ?? list.at(-1)

  // First date the repeat allows, from `from` on.
  const onRule = from => {
    if (!rep) return from
    const r = rep.rule
    for (let d = from; ; d = addDays(d, 1)) {
      if (r.every === 'weekday' && weekday(d) > 5) continue
      if (r.every === 'week' && r.days && !r.days.includes(weekday(d))) continue
      if (r.every === 'month' && r.day && dayInMonth(monthIndex(d), r.day) !== d) continue
      return d
    }
  }

  /** `base`: { date, after? } used when the group names no date of its own. */
  function settle(g, base, repeats) {
    if (g.ahead !== undefined) return { v: at(new Date(instant).getTime() + g.ahead * 60000), guess: false }
    let opt = null
    if (g.clock) {
      let c = g.clock
      if (c.to?.exact && !c.exact) { // "3 to 4 pm": the last such hour before the end
        const end = c.to.h * 60 + c.to.m, h = c.h % 12
        const m = [h + 12, h].map(x => x * 60 + c.m).find(x => x < end)
        c = m === undefined ? c : { ...c, h: Math.floor(m / 60), exact: true }
      }
      opt = options(c, g.part)
    } else if (g.part) opt = { list: [W.daypartDefaults[g.part]], guess: true, soft: true }
    const named = g.date ?? null
    if (repeats) {
      let d = onRule(named ?? today)
      if (!opt) return { v: d, guess: false }
      let min = d === today ? opt.list.find(x => x > nowMin) : opt.list[0]
      if (min === undefined && named) min = opt.list.at(-1)
      if (min === undefined) { d = onRule(addDays(today, 1)); min = opt.list[0] }
      return { v: text2(d, min), min, guess: opt.guess }
    }
    if (!opt) return { v: named, guess: false }
    const d = named ?? base?.date
    if (d) {
      const after = d === today ? Math.max(nowMin, base?.after ?? -1) : named ? -1 : base?.after ?? -1
      const min = pickMin(opt.list, after)
      if (opt.soft && d === today && min <= nowMin) return { v: d, guess: false }
      return { v: text2(d, min), min, guess: opt.guess }
    }
    const min = opt.list.find(x => x > nowMin)
    if (min !== undefined) return { v: text2(today, min), min, guess: opt.guess }
    if (opt.soft && (g.part === 'evening' || g.part === 'night')) return { v: today, guess: false }
    return { v: text2(addDays(today, 1), opt.list[0]), min: opt.list[0], guess: opt.guess }
  }

  let s = null, d = null
  if (S) s = settle(S, carry, !!rep)
  else if (rep && !D) s = { v: onRule(today), guess: false }
  if (D) {
    const bare = !D.date && D.ahead === undefined
    if (bare && s) d = settle(D, { date: dateOf(s.v), after: timeOf(s.v) ? minutes(timeOf(s.v)) : undefined }, false)
    else d = settle(D, carry, !!rep && !s)
    if (bare && s && !timeOf(s.v)) s = null // "tomorrow by 6pm" is one deadline
  }
  if (s && S?.clock?.to && timeOf(s.v)) {
    const from = minutes(timeOf(s.v)), t = S.clock.to
    const end = (t.exact ? [t.h] : [t.h % 12, (t.h % 12) + 12]).map(h => h * 60 + t.m).find(x => x > from)
    if (end !== undefined) duration ??= end - from
  }

  const spans = []
  const span = (kind, i, j, guess) => {
    const x = { kind, start: tk[i].s, end: tk[j - 1].e, text: text.slice(tk[i].s, tk[j - 1].e) }
    if (guess) x.guess = true
    spans.push(x)
  }
  const gone = new Set()
  const take = (kind, x, guess) => { span(kind, x.i, x.j, guess); for (let k = x.i; k < x.j; k++) gone.add(k) }
  const timed = (p, r) => !!r?.guess && (p.clock !== undefined || p.part !== undefined)
  for (const p of S?.parts || []) take(s ? 'start' : 'deadline', p, timed(p, s))
  for (const p of D?.parts || []) take('deadline', p, timed(p, d))
  for (const x of items) {
    if (x.kind === 'when') continue
    take(x.kind, x, x.kind === 'repeat' && x.part && !!(s || d)?.guess)
  }
  spans.sort((a, b) => a.start - b.start)

  const whole = text.trim().split(/\s+/).join(' ')
  const kept = tk.filter((_, k) => !gone.has(k))
  const rest = kept.map((t, k) => (k && kept[k - 1].b < t.a ? ' ' : '') + text.slice(t.a, t.b)).join('')
  const clean = rest.replace(/^[\s,;:\-–—]+/, '').replace(/[\s,;:\-–—]+$/, '').replace(/(^|[^.])[.।]$/, '$1').trim()
  out.title = spans.length && /[\p{L}\p{N}]/u.test(clean) ? clean : whole
  if (s) out.start = s.v
  if (d) out.deadline = d.v
  if (duration) out.duration = duration
  if (items.some(x => x.kind === 'prio')) out.prio = 1
  const list = items.find(x => x.kind === 'list')
  if (list) out.list = text.slice(tk[list.i].s + 1, tk[list.i].e)
  if (rep) {
    const anchor = dateOf((s || d).v), r = { ...rep.rule }
    if (r.every === 'week') r.days ??= [weekday(anchor)]
    if (r.every === 'month') r.day ??= +anchor.slice(8)
    out.repeat = r
  }
  out.spans = spans
  return { task: out, dated: !!(S?.date || D?.date) }
}
