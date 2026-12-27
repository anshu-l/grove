// Real sockets on 127.0.0.1: the call itself, and people on the same Wi-Fi who mean harm.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { connect } from 'node:net'
import { after, test } from 'node:test'
import * as C from '../src/crypto.js'
import { val } from '../src/merge.js'
import { LIMITS, serveMac, syncPhone } from '../src/net.js'
import { Mac, Phone } from '../src/store.js'

const secret = Uint8Array.from({ length: 32 }, (_, i) => i), keys = await C.deriveKeys(secret), path = `/v2/${keys.space}`
const open = []
after(() => { for (const s of open) { s.close(); s.closeAllConnections() } })
async function mac(limits, options = {}) {
  const store = new Mac({ device: 'aaaaaaaa', epoch: 'e1', ...options }), server = await serveMac(store, secret, { limits })
  await new Promise(r => server.listen(0, '127.0.0.1', r)); open.push(server)
  return { store, server, at: `127.0.0.1:${server.address().port}` }
}
const phone = (device = 'bbbbbbbb') => new Phone({ device })
const post = (at, body, p = path) => fetch(`http://${at}${p}`, { method: 'POST', body })
const ask = (more = {}) => C.seal(keys, 'req', { rid: crypto.randomUUID(), since: '', records: [], wait: 0, name: 'P', hello: 'bbbbbbbb', ...more })
const task = (id, title, t = '1766800000000-0000-bbbbbbbb') => ({ id, type: 'task', f: { title: { v: title, t, b: '' } } })
const sleep = ms => new Promise(r => setTimeout(r, ms))
const roomy = { refusals: 1e9 }

test('raw calls from sync.json', async () => {
  for (const c of JSON.parse(readFileSync(new URL('../fixtures/sync.json', import.meta.url))).http) {
    const m = await mac(roomy)
    const res = await fetch(`http://${m.at}${c.path}`, { method: c.method, body: c.method === 'POST' ? c.body : undefined }), text = await res.text()
    assert.equal(res.status, c.status, c.why)
    if (c.reply) { const { now, ...r } = await C.open(keys, c.replyAad, text); assert.ok(now); assert.deepEqual(r, c.reply) } else assert.equal(text, '', c.why)
  }
})

test('two phones and a Mac over real calls, 450 tasks each way', async () => {
  const m = await mac(), a = phone(), b = phone('cccccccc')
  for (let i = 0; i < 450; i++) { m.store.write(`m${i}`, { title: `Mac ${i}` }); a.write(`a${i}`, { title: `Phone ${i}` }) }
  await syncPhone(a, secret, m.at); await syncPhone(b, secret, m.at)
  assert.equal(m.store.all().length, 900)
  for (const p of [a, b]) { assert.equal(p.all().length, 900); assert.equal(p.waiting().length, 0) }
})

test('a held call is answered at once when the Mac or another phone changes something', async () => {
  const m = await mac(), a = phone(), b = phone('cccccccc')
  await syncPhone(a, secret, m.at)
  for (const change of [() => { m.store.write('x', { title: 'From the Mac' }); m.server.changed() }, async () => { b.write('y', { title: 'From phone 2' }); await syncPhone(b, secret, m.at) }]) {
    const t = Date.now(), n = a.all().length, held = syncPhone(a, secret, m.at, { wait: 20 })
    await sleep(150); await change(); await held
    assert.ok(Date.now() - t < 2000); assert.equal(a.all().length, n + 1)
  }
})

test('a held call ends when its time is up, and a newer call from the same phone ends it', async () => {
  const m = await mac(), a = phone()
  await syncPhone(a, secret, m.at)
  let t = Date.now()
  await syncPhone(a, secret, m.at, { wait: 1 }); assert.ok(Date.now() - t >= 900)
  t = Date.now()
  const first = post(m.at, await ask({ since: a.cursor, wait: 20 })).then(r => r.status)
  await sleep(100)
  const second = post(m.at, await ask({ since: a.cursor, wait: 0 }))
  assert.equal(await first, 200); assert.equal((await second).status, 200); assert.ok(Date.now() - t < 2000)
})

test('strangers get 404 and nothing else, and change nothing', async () => {
  const m = await mac(roomy), other = await C.deriveKeys(secret.map(x => x ^ 7))
  m.store.write('x', { title: 'Private' })
  const before = m.store.save(), rec = [task('evil', 'evil')]
  const good = await ask({ records: rec })
  const bodies = [await C.seal(other, 'req', { rid: 'a', since: '', records: rec }), 'x', '', 'A'.repeat(40), good.slice(0, -4), good + 'AAAA', good + '\n', Buffer.from([0, 255, 254]), '{"rid":"a"}',
    await C.seal(keys, 'req', null), await C.seal(keys, 'req', 'text'), await C.seal(keys, 'req', { records: rec }), await C.seal(keys, 'req', { rid: '', records: rec }), await C.seal(keys, 'res:a', { rid: 'a', records: rec })]
  for (let i = 0; i < 40; i++) { const raw = C.unb64u(good); raw[(i * 7) % raw.length] ^= 1 << (i % 8); bodies.push(C.b64u(raw)) }
  for (const b of bodies) { const r = await post(m.at, b); assert.equal(r.status, 404); assert.equal(await r.text(), '') }
  for (const p of ['/', '/v2/', path + '/', path + '?x=1', path.toUpperCase(), '/v2/' + other.space]) assert.equal((await post(m.at, good, p)).status, 404, p)
  assert.equal(m.store.save(), before)
})

test('bodies over the limit and slow bodies are cut off', async () => {
  const m = await mac({ ...roomy, bodyMs: 300 })
  const big = await post(m.at, 'A'.repeat(LIMITS.body + 1)).then(r => r.status, () => 'closed')
  assert.ok(big === 404 || big === 'closed')
  const raw = head => new Promise(done => {
    const s = connect(+m.at.split(':')[1], '127.0.0.1', () => s.write(head)); let got = ''
    s.on('data', d => { got += d }).on('close', () => done(got)).on('error', () => {})
  })
  const t = Date.now()
  await raw(`POST ${path} HTTP/1.1\r\nhost: x\r\ncontent-length: 1000\r\n\r\nAAAA`)
  assert.ok(Date.now() - t < 3000, 'a slow body must not hold the connection')
  let sent = 0
  await new Promise(done => { // chunked, so there is no length to look at
    const s = connect(+m.at.split(':')[1], '127.0.0.1', async () => {
      s.write(`POST ${path} HTTP/1.1\r\nhost: x\r\ntransfer-encoding: chunked\r\n\r\n`)
      const part = 'A'.repeat(65536)
      while (!s.destroyed && sent < 50e6) { sent += part.length; if (!s.write(`10000\r\n${part}\r\n`)) await Promise.race([new Promise(r => s.once('drain', r)), new Promise(r => s.once('close', r))]) }
      s.destroy()
    }).on('close', done).on('error', () => {})
  })
  assert.ok(sent < 20e6, `stopped after ${sent} bytes`)
  await syncPhone(phone(), secret, m.at)
})

test('replayed requests change nothing, are not held and do not move the status', async () => {
  const m = await mac(), a = phone()
  a.write('x', { title: 'One' }); await syncPhone(a, secret, m.at)
  const old = await ask({ records: [a.get('x')], since: 'e1:0' })
  await post(m.at, old)
  a.write('x', { title: 'Two' }); a.write('x', { deleted: true }); await syncPhone(a, secret, m.at)
  const before = m.store.save(), status = JSON.stringify([...m.server.phones])
  for (let i = 0; i < 5; i++) assert.equal((await post(m.at, old)).status, 200)
  assert.equal(m.store.save(), before); assert.equal(val(m.store.get('x'), 'title'), 'Two'); assert.equal(JSON.stringify([...m.server.phones]), status)
  const hold = await ask({ since: a.cursor, wait: 20 })
  const real = post(m.at, hold); await sleep(100)
  const t = Date.now()
  await Promise.all(Array.from({ length: 5 }, () => post(m.at, hold).then(r => r.text())))
  assert.ok(Date.now() - t < 1000, 'a replay must not be held')
  m.server.changed(); assert.equal((await real).status, 200)
})

test('a false Mac: old replies, altered replies, echoes and redirects are not applied', async () => {
  const m = await mac(roomy), a = phone()
  m.store.write('x', { title: 'Real' })
  let kept
  await syncPhone(a, secret, m.at, { fetch: async (...q) => { const r = await fetch(...q); kept = await r.text(); return new Response(kept) } })
  a.write('mine', { title: 'Mine' })
  const before = JSON.stringify(a.all())
  const fakes = [() => new Response(kept), (u, o) => new Response(o.body), () => new Response('hi'), () => new Response(''), () => new Response('', { status: 404 }), () => new Response('A'.repeat(3_000_001)),
    async (...q) => { const s = await (await fetch(...q)).text(), raw = C.unb64u(s); raw[30] ^= 1; return new Response(C.b64u(raw)) }]
  for (const f of fakes) await assert.rejects(syncPhone(a, secret, m.at, { fetch: async (...q) => f(...q) }))
  assert.equal(JSON.stringify(a.all()), before); assert.deepEqual(a.waiting().map(r => r.rec.id), ['mine'])
  await syncPhone(a, secret, m.at); assert.equal(a.waiting().length, 0)
})

test('a new address gets no tasks before it has proved to be the Mac', async () => {
  const a = phone(), sizes = []
  a.write('x', { title: 'S'.repeat(5000) })
  await assert.rejects(syncPhone(a, secret, '127.0.0.1:1', { fetch: async (u, o) => { sizes.push(o.body.length); return new Response('router page') } }))
  assert.equal(sizes.length, 1); assert.ok(sizes[0] < 400)
})

test('repeated refusals slow an address down, too many connections do not stop the server', async () => {
  const m = await mac({ refusals: 5, refusalMs: 400 })
  for (let i = 0; i < 6; i++) await post(m.at, 'x')
  assert.equal((await post(m.at, await ask())).status, 404, 'even a good call waits now')
  await sleep(450); assert.equal((await post(m.at, await ask())).status, 200)
  const idle = Array.from({ length: 60 }, () => connect(+m.at.split(':')[1], '127.0.0.1').on('error', () => {}))
  await sleep(200); for (const s of idle) s.destroy()
  await sleep(100); await syncPhone(phone(), secret, m.at)
})

test('broken records from a paired phone are skipped, the good ones are kept', async () => {
  const m = await mac()
  const bad = [null, 7, [], {}, { id: 'a' }, { id: 'a', type: 'task', f: { title: 'x' } }, { id: 'a', type: 'task', f: { title: { v: 'x', t: 'later', b: '' } } }, { id: '__proto__', type: 'task', f: { constructor: { v: 1, t: 'x', b: '' } } }]
  assert.equal((await post(m.at, await ask({ records: [...bad, task('ok', 'Good')] }))).status, 200)
  assert.deepEqual(m.store.all().map(r => r.id), ['ok'])
  for (const more of [{ records: 'x' }, { since: 5 }, { since: 'e1:99999999999999999999' }, { wait: 'x' }, { wait: -1 }, { hello: {} }, { name: null }]) assert.equal((await post(m.at, await ask(more))).status, 200)
})
