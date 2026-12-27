// Calendar text helpers. Dates are "YYYY-MM-DD", local times "YYYY-MM-DDTHH:MM".
// Everything here works on the calendar only, so daylight saving never matters.
const DAY = 86400000
const utc = d => Date.UTC(+d.slice(0, 4), +d.slice(5, 7) - 1, +d.slice(8, 10))
export const pad = (n, w = 2) => String(n).padStart(w, '0')
export const ymd = (y, m, d) => `${pad(y, 4)}-${pad(m)}-${pad(d)}`
export const dateOf = s => s.slice(0, 10)
export const timeOf = s => (s && s.length > 10 ? s.slice(11, 16) : null)
export const addDays = (d, n) => new Date(utc(d) + n * DAY).toISOString().slice(0, 10)
export const daysBetween = (a, b) => Math.round((utc(b) - utc(a)) / DAY)
export const weekday = d => ((new Date(utc(d)).getUTCDay() + 6) % 7) + 1 // Monday = 1
export const lastDay = (y, m) => new Date(Date.UTC(y, m, 0)).getUTCDate()
export const minutes = t => +t.slice(0, 2) * 60 + +t.slice(3, 5)
export const clock = m => `${pad(Math.floor(m / 60))}:${pad(m % 60)}`

// Months counted from year 0, so adding months is plain addition.
export const monthIndex = d => +d.slice(0, 4) * 12 + +d.slice(5, 7) - 1
export function dayInMonth(index, day) {
  const y = Math.floor(index / 12), m = (index % 12) + 1
  return ymd(y, m, Math.min(day, lastDay(y, m)))
}

const formats = new Map()
/** UTC instant (ms or ISO text) to local wall-clock text in a named zone. */
export function toLocal(instant, tz) {
  let f = formats.get(tz)
  if (!f) {
    f = new Intl.DateTimeFormat('en-GB', { timeZone: tz, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' })
    formats.set(tz, f)
  }
  const p = Object.fromEntries(f.formatToParts(new Date(instant)).map(x => [x.type, x.value]))
  return `${p.year}-${p.month}-${p.day}T${p.hour}:${p.minute}`
}
export const instantText = ms => new Date(Math.floor(ms / 1000) * 1000).toISOString().replace('.000Z', 'Z')
