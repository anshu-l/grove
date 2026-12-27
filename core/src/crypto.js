// WebCrypto only, so the same file runs in Node or a browser extension.
const te = new TextEncoder(), td = new TextDecoder('utf-8', { fatal: true })
const subtle = globalThis.crypto.subtle

export const hex = b => Array.from(b, x => x.toString(16).padStart(2, '0')).join('')
export const unhex = s => Uint8Array.from(s.match(/../g) || [], x => parseInt(x, 16))
export function b64u(bytes) {
  let s = ''
  for (let i = 0; i < bytes.length; i += 8192) s += String.fromCharCode(...bytes.subarray(i, i + 8192))
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}
export function unb64u(s) {
  if (!/^[A-Za-z0-9_-]*$/.test(s) || s.length % 4 === 1) throw new Error('bad base64url')
  return Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0))
}

export async function deriveKeys(secret) {
  const ikm = await subtle.importKey('raw', secret, 'HKDF', false, ['deriveBits'])
  const hkdf = async (info, n) => new Uint8Array(await subtle.deriveBits(
    { name: 'HKDF', hash: 'SHA-256', salt: new Uint8Array(0), info: te.encode(info) }, ikm, n * 8))
  const enc = await hkdf('grove/enc', 32)
  return {
    space: hex(await hkdf('grove/space', 16)), enc,
    key: await subtle.importKey('raw', enc, 'AES-GCM', false, ['encrypt', 'decrypt']),
  }
}

export const REQUEST = 'req'
export const replyTo = rid => 'res:' + rid

/** One message body: base64url(nonce + ciphertext + tag). `label` is the AAD: REQUEST or replyTo(rid). */
export async function sealText(keys, label, text, nonce = globalThis.crypto.getRandomValues(new Uint8Array(12))) {
  const body = await subtle.encrypt({ name: 'AES-GCM', iv: nonce, additionalData: te.encode(label) }, keys.key, te.encode(text))
  const out = new Uint8Array(12 + body.byteLength)
  out.set(nonce); out.set(new Uint8Array(body), 12)
  return b64u(out)
}
export async function openText(keys, label, body) {
  const raw = unb64u(body)
  if (raw.length < 28) throw new Error('too short')
  return td.decode(await subtle.decrypt({ name: 'AES-GCM', iv: raw.subarray(0, 12), additionalData: te.encode(label) }, keys.key, raw.subarray(12)))
}
export const seal = (keys, label, value) => sealText(keys, label, JSON.stringify(value))
export const open = async (keys, label, body) => JSON.parse(await openText(keys, label, body))

// --- pair link ------------------------------------------------------------------------------------
const PRIVATE = /^(127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.)/
const isHint = h => PRIVATE.test(h) && /^\d{1,3}(\.\d{1,3}){3}$/.test(h) && h.split('.').every(x => +x < 256 && String(+x) === x)
const encode = s => encodeURIComponent(s).replace(/[!'()*]/g, c => '%' + c.charCodeAt(0).toString(16).toUpperCase())
const cleanName = s => [...s.replace(/[\u0000-\u001f\u007f-\u009f\u200e\u200f\u202a-\u202e\u2066-\u2069]/g, '').trim()].slice(0, 64).join('').trim() || 'Mac'

export const pairLink = ({ secret, hosts, port, name }) =>
  `grove://pair?v=2&s=${b64u(secret)}&h=${hosts.join(',')}&p=${port}&n=${encode(name)}`

/** { secret, hosts, port, name } or null. Bad hints are dropped, because the network finds the Mac anyway. */
export function parsePairLink(link) {
  const m = /^grove:\/\/pair\/?\?(.*)$/i.exec(link.trim())
  if (!m) return null
  try {
    const q = {}
    for (const part of m[1].split('&')) {
      const i = part.indexOf('='), name = part.slice(0, i)
      if (i < 1) continue
      if (Object.hasOwn(q, name)) return null
      q[name] = decodeURIComponent(part.slice(i + 1))
    }
    const secret = unb64u(q.s || '')
    if (q.v !== '2' || secret.length !== 32) return null
    const port = /^\d{1,5}$/.test(q.p || '') && +q.p > 0 && +q.p < 65536 ? +q.p : null
    return { secret, hosts: (q.h || '').split(',').filter(isHint).slice(0, 8), port, name: cleanName(q.n || '') }
  } catch { return null }
}
