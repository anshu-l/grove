// Records: { id, type, f: { name: { v, t, b } } }. Larger t wins, per field.
import { tick } from './hlc.js'

const WATCHED = new Set(['title', 'notes', 'start', 'deadline'])
export const val = (r, name) => r?.f[name]?.v ?? null

export function same(a, b) {
  a ??= null; b ??= null
  if (a === b) return true
  if (!a || !b || typeof a !== 'object' || typeof b !== 'object') return false
  const ka = Object.keys(a), kb = Object.keys(b)
  return ka.length === kb.length && ka.every(k => same(a[k], b[k]))
}

// Equal t normally means the same write. If the values still differ, every device must pick the
// same one: null < anything, then compare as text by code point. Same value: larger b.
const text = v => (v === null || v === undefined ? '' : typeof v === 'string' ? v : JSON.stringify(v))
function cmpText(a, b) {
  const x = [...a], y = [...b]
  for (let i = 0; i < Math.min(x.length, y.length); i++) {
    if (x[i] !== y[i]) return x[i].codePointAt(0) - y[i].codePointAt(0)
  }
  return x.length - y.length
}
export function newer(a, b) {
  if (a.t !== b.t) return a.t > b.t ? a : b
  if (!same(a.v, b.v)) return cmpText(text(a.v), text(b.v)) >= 0 ? a : b
  return a.b >= b.b ? a : b
}

/**
 * Merge a remote record into the local one. `dirty` = names of local fields the other
 * side is not known to have. A losing value is reported when its author's edit was never seen by the winner.
 */
export function merge(local, remote, dirty = []) {
  if (!local) return { record: remote, conflicts: [] }
  const f = {}, conflicts = []
  for (const name of new Set([...Object.keys(local.f), ...Object.keys(remote.f)])) {
    const a = local.f[name], b = remote.f[name]
    if (!a || !b) { f[name] = a || b; continue }
    const win = newer(a, b), lose = win === a ? b : a
    f[name] = win
    if (!WATCHED.has(name) || a.t === b.t || same(a.v, b.v)) continue
    if (a.t.slice(19) === b.t.slice(19)) continue // one author: it knew its own earlier edit
    const copied = win.b === win.t // made by createNext, not typed: it says nothing about edits it replaces
    const unseen = (copied ? lose.b !== lose.t : win.b < lose.t) || (lose === a && dirty.includes(name) && a.b !== b.t && b.b !== a.t)
    if (unseen) conflicts.push({ name, v: lose.v ?? null, t: lose.t })
  }
  conflicts.sort((x, y) => (x.name < y.name ? -1 : 1))
  return { record: { id: local.id, type: local.type, f }, conflicts }
}

/** Write fields locally. Several edits before a sync keep the first b. */
export function edit(record, changes, t, dirty = []) {
  const f = { ...record.f }
  for (const [name, v] of Object.entries(changes)) {
    const old = f[name]
    f[name] = { v, t, b: !old ? '' : dirty.includes(name) ? old.b : old.t }
  }
  return { ...record, f }
}

export { tick }
