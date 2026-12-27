// Hybrid logical clock. "1766800000000-0000-a1b2c3d4": ms, counter (hex), device. Compared as text.
export const ZERO = '0000000000000-0000-00000000'

/** Next stamp for a local write. `last` is the largest stamp this device has written or received. */
export function tick(last, nowMs, device) {
  let ms = last ? +last.slice(0, 13) : 0
  let c = last ? parseInt(last.slice(14, 18), 16) + 1 : 0
  if (nowMs > ms) { ms = nowMs; c = 0 }
  if (c > 0xffff) { ms += 1; c = 0 }
  return `${String(ms).padStart(13, '0')}-${c.toString(16).padStart(4, '0')}-${device}`
}

/** Remember a stamp that arrived from elsewhere. */
export const seen = (last, t) => (t > (last || '') ? t : last)
