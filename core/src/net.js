// The one HTTP call, both ends, for tests and stand-ins.
import { createServer } from 'node:http'
import { deriveKeys, open, replyTo, REQUEST, seal } from './crypto.js'

export const LIMITS = { body: 2_000_000, wait: 25, connections: 32, perAddress: 8, bodyMs: 10_000, refusals: 30, refusalMs: 60_000 }

/** Answers calls for a Mac store. Call `changed()` after every local write on that store. */
export async function serveMac(store, secret, { limits, onChange = () => {} } = {}) {
  const L = { ...LIMITS, ...limits }, keys = await deriveKeys(secret), path = `/v2/${keys.space}`
  const held = new Map(), rids = new Set(), refusals = new Map(), sockets = new Map(), phones = new Map()
  const wakeAll = () => { for (const wake of [...held.values()]) wake() }

  async function read(req) {
    if (+(req.headers['content-length'] || 0) > L.body) return null
    const chunks = []
    let size = 0
    const timer = setTimeout(() => req.destroy(), L.bodyMs)
    try {
      for await (const c of req) { size += c.length; if (size > L.body) return null; chunks.push(c) }
    } finally { clearTimeout(timer) }
    return Buffer.concat(chunks).toString('latin1')
  }

  const refuse = (res, address) => {
    const r = refusals.get(address), now = Date.now()
    if (address) {
      if (refusals.size > 1000) refusals.clear()
      refusals.set(address, r && now - r.since < L.refusalMs ? { ...r, n: r.n + 1 } : { since: now, n: 1 })
    }
    res.writeHead(404, { 'content-length': 0, connection: 'close' }).end()
  }

  async function handle(req, res) {
    const address = req.socket.remoteAddress, r = refusals.get(address)
    if (r && r.n >= L.refusals && Date.now() - r.since < L.refusalMs) return refuse(res)
    if (req.method !== 'POST' || req.url !== path) return refuse(res, address)
    const body = await read(req)
    let ask = null
    try { ask = body && await open(keys, REQUEST, body) } catch { /* refused below */ }
    if (!ask || Array.isArray(ask) || typeof ask !== 'object' || typeof ask.rid !== 'string' || !ask.rid || ask.rid.length > 100) return refuse(res, address)
    const since = typeof ask.since === 'string' ? ask.since : '', call = { since, records: ask.records }
    const again = rids.has(ask.rid)
    rids.add(ask.rid)
    if (rids.size > 2000) rids.delete(rids.values().next().value)
    const phone = String(ask.hello ?? ask.name ?? '').slice(0, 64)

    const wait = Math.min(Math.max(Number(ask.wait) || 0, 0), L.wait) * 1000
    if (!again) {
      held.get(phone)?.() // one held call per phone: the new one ends the older
      if (wait && store.quiet(call)) {
        await new Promise(done => {
          const wake = () => { clearTimeout(timer); res.off('close', wake); if (held.get(phone) === wake) held.delete(phone); done() }
          const timer = setTimeout(wake, wait)
          held.set(phone, wake); res.on('close', wake)
        })
      }
    }
    if (res.destroyed) return
    const before = store.seq, reply = store.answer(call)
    if (!again) phones.set(phone, { name: String(ask.name ?? '').slice(0, 64), since, cursor: reply.cursor, at: Date.now() })
    const out = await seal(keys, replyTo(ask.rid), { ...reply, now: new Date().toISOString() })
    if (store.seq !== before) { wakeAll(); onChange() }
    res.writeHead(200, { 'content-type': 'text/plain', 'cache-control': 'no-store' }).end(out)
  }

  const server = createServer((req, res) => handle(req, res).catch(() => { if (!res.headersSent) refuse(res); else res.destroy() }))
  server.maxConnections = L.connections
  server.headersTimeout = 5000; server.requestTimeout = 20_000; server.connectionsCheckingInterval = 1000
  server.on('connection', s => { // one address cannot use up all connections
    const a = s.remoteAddress, n = (sockets.get(a) || 0) + 1
    sockets.set(a, n)
    s.on('close', () => { const k = sockets.get(a) - 1; if (k) sockets.set(a, k); else sockets.delete(a) })
    if (n > L.perAddress) s.destroy()
  })
  server.changed = wakeAll
  server.phones = phones
  return server
}

/** One finished exchange for a phone store. Throws when the Mac cannot be reached or does not know us. */
export async function syncPhone(store, secret, address, { wait = 0, name = 'Phone', save = () => {}, signal, fetch: go = fetch } = {}) {
  const keys = await deriveKeys(secret)
  const call = async (req, hold) => {
    const rid = globalThis.crypto.randomUUID()
    const body = await seal(keys, REQUEST, { rid, ...req, wait: hold, name, hello: store.device })
    const limit = AbortSignal.timeout(store.met === address ? (hold + 15) * 1000 : 3000) // a dead hint must not hold up the next one
    const res = await go(`http://${address}/v2/${keys.space}`, { method: 'POST', body, redirect: 'error', signal: signal ? AbortSignal.any([signal, limit]) : limit })
    if (res.status !== 200) throw new Error(res.status === 404 ? 'not paired with this Mac' : `answer ${res.status}`)
    const text = await res.text()
    if (text.length > 3_000_000) throw new Error('answer too large')
    return open(keys, replyTo(rid), text)
  }
  let calls = 0
  for (let again = true; again;) {
    // The first call to an address carries no tasks. Only our Mac can answer it.
    const req = store.met === address ? store.request() : { since: store.cursor, records: [] }
    const reply = await call(req, calls || req.records.length || store.met !== address ? 0 : wait)
    store.met = address
    again = store.apply(req, reply)
    save()
    if (++calls > 1000) throw new Error('the exchange does not end')
  }
  return calls
}
