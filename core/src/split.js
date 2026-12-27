// split(text) -> [text]; parseAll(text, instant, tz) -> tasks, carrying a date to later tasks.
import W from '../fixtures/words.json' with { type: 'json' }
import { dateOf, minutes, timeOf } from './dates.js'
import { recognise, tokenize, understand } from './parse.js'

const TODAY = '2026-01-01' // splitting only asks whether a detail is there, never which date

function look(tk) {
  const items = recognise(tk, TODAY)
  const used = new Set(items.flatMap(x => Array.from({ length: x.j - x.i }, (_, k) => x.i + k)))
  const words = tk.filter((t, k) => !used.has(k) && t.w).map(t => t.w)
  while (words.length && W.fillers.includes(words[0])) words.shift()
  while (words.length && W.hai.includes(words.at(-1))) words.pop()
  const enough = words.length >= 2
  return {
    words,
    timed: words.length > 0 && items.some(x => x.kind === 'when'),
    english: enough && W.verbs.includes(words[0]),
    hindi: enough && W.hindiVerbs.includes(words.at(-1)),
  }
}

function twoTasks(left, right) {
  const l = look(left), r = look(right)
  if (r.words.length === 2 && r.english && W.pronouns.includes(r.words[1])) return false // "send it"
  if (r.english && W.nounVerbs.includes(r.words[0]) && l.english && W.shoppingVerbs.includes(l.words[0]) &&
    !W.determiners.includes(r.words[1])) return false // "buy milk and water bottles"
  if (l.english || l.hindi) return r.english || r.hindi || (l.timed && r.timed)
  return l.timed && (r.english || r.timed)
}

export function split(text) {
  const out = []
  for (const line of text.split(/\n+/)) {
    const all = tokenize(line)
    let from = 0
    const pieces = [] // token ranges between separators, with the kind of separator in front
    const items = recognise(all, TODAY)
    const inside = i => items.some(x => x.i < i && i < x.j) // never cut "every mon, wed and fri"
    let kind = 'start'
    const close = (to, next, nextKind) => {
      if (to > from) { pieces.push({ tk: all.slice(from, to), kind }); kind = nextKind } else if (nextKind === 'stop') kind = 'stop'
      from = next
    }
    for (let i = 0; i < all.length; i++) {
      const t = all[i]
      const word = W.splitWords.includes(t.w) && !(t.w === 'phir' && all[i + 1]?.w === 'se') && !(t.w === 'फिर' && all[i + 1]?.w === 'से')
      if (word && !inside(i) && i > 0 && i < all.length - 1) { close(i, i + 1, 'soft'); continue }
      if (inside(i + 1) || i === all.length - 1) continue
      const stop = /[.।;?!]/.test(t.tail) && !(t.tail === '.' && (W.abbreviations.includes(t.w) || /^\p{L}$/u.test(t.w)))
      if (stop) close(i + 1, i + 1, 'stop')
      else if (t.tail.includes(',')) close(i + 1, i + 1, 'soft')
    }
    close(all.length, all.length, 'end')

    const parts = []
    for (const p of pieces) {
      const last = parts.at(-1)
      const cut = last && (p.kind === 'stop' ? look(p.tk).words.length > 0 && look(last).words.length > 0 : twoTasks(last, p.tk))
      if (!last || cut) parts.push(p.tk)
      else parts[parts.length - 1] = all.slice(all.indexOf(last[0]), all.indexOf(p.tk.at(-1)) + 1)
    }
    for (const p of parts) out.push(line.slice(p[0].a, p.at(-1).b).replace(/^[\s,;]+/, '').replace(/[\s,;.।]+$/, ''))
  }
  return out.filter(x => /[\p{L}\p{N}]/u.test(x))
}

export function parseAll(text, instant, tz) {
  let carry = null
  return split(text).map(part => {
    const { task, dated } = understand(part, instant, tz, { carry })
    const v = task.start || task.deadline
    if (v && (dated || dateOf(v) === carry?.date)) {
      carry = { date: dateOf(v), after: timeOf(v) ? minutes(timeOf(v)) : dated ? undefined : carry.after }
    }
    return task
  })
}
