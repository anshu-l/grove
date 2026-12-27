// The exchanges in sync.json, with what must be true at the end written by hand.
const T = (n, d = 'aaaaaaaa') => `17668000${String(n).padStart(5, '0')}-0000-${d}`
const B = 'bbbbbbbb', C = 'cccccccc'
const w = (on, id, title, t, more = {}) => ({ do: 'write', on, id, changes: { title, ...more }, t })
const call = (more = {}) => ({ do: 'call', phone: 'phone', ...more })
const call2 = (more = {}) => ({ do: 'call', phone: 'phone2', ...more })
const paired = [w('mac', 'a', 'Report', T(1), { deadline: '2026-12-28T18:00' }), call()]

export const scripts = [
  { why: 'first pairing with tasks on both sides', steps: [w('mac', 'a', 'From the Mac', T(1)), w('phone', 'b', 'From the phone', T(2, B)), call(), call()],
    must: { same: true, waiting: [], notes: { mac: {}, phone: {} }, titles: { mac: { a: 'From the Mac', b: 'From the phone' } }, replies: [1, 0], requests: [1, 0] } },
  { why: 'both change things while apart, then meet: different fields both stay', steps: [...paired, w('mac', 'a', 'DL report', T(5)), { do: 'write', on: 'phone', id: 'a', changes: { deadline: '2026-12-29' }, t: T(6, B) }, w('phone', 'c', 'New', T(7, B)), call()],
    must: { same: true, waiting: [], notes: { mac: {}, phone: {} }, titles: { phone: { a: 'DL report', c: 'New' } } } },
  { why: 'both rename while apart, the phone was later: the Mac keeps a note of its own title', steps: [...paired, w('mac', 'a', 'Mac title', T(5)), w('phone', 'a', 'Phone title', T(6, B)), call()],
    must: { same: true, notes: { mac: { a: { title: { v: 'Mac title', t: T(5) } } }, phone: {} }, titles: { phone: { a: 'Phone title' } } } },
  { why: 'both rename while apart, the Mac was later: both see the phone\'s title in the note', steps: [...paired, w('phone', 'a', 'Phone title', T(5, B)), w('mac', 'a', 'Mac title', T(6)), call()],
    must: { same: true, notes: { mac: { a: { title: { v: 'Phone title', t: T(5, B) } } }, phone: { a: { title: { v: 'Phone title', t: T(5, B) } } } }, titles: { phone: { a: 'Mac title' } } } },
  { why: 'several renames on one side only: no note', steps: [...paired, w('mac', 'a', 'Two', T(5)), w('mac', 'a', 'Three', T(6)), call(), w('mac', 'a', 'Four', T(7)), call({ lost: 'reply' }), w('mac', 'a', 'Five', T(8)), call()],
    must: { same: true, notes: { mac: {}, phone: {} }, titles: { phone: { a: 'Five' } } } },
  { why: 'no echo: what the phone sent does not come back, now or on the next call', steps: [...paired, w('phone', 'b', 'Mine', T(5, B)), call(), call()],
    must: { same: true, replies: [1, 0, 0], requests: [0, 1, 0] } },
  { why: 'request lost: sent again', steps: [...paired, w('phone', 'b', 'Mine', T(5, B)), call({ lost: 'request' }), call()], must: { same: true, waiting: [] } },
  { why: 'reply lost: sent again, stored once', steps: [...paired, w('mac', 'c', 'Theirs', T(4)), w('phone', 'b', 'Mine', T(5, B)), call({ lost: 'reply' }), call()], must: { same: true, waiting: [], notes: { mac: {}, phone: {} }, replies: [1, 1, 1] } },
  { why: 'reply lost, then the phone edits again: no note anywhere', steps: [...paired, w('phone', 'a', 'One', T(5, B)), call({ lost: 'reply' }), w('phone', 'a', 'Two', T(6, B)), call()],
    must: { same: true, waiting: [], notes: { mac: {}, phone: {} }, titles: { mac: { a: 'Two' } } } },
  { why: 'edited while the call was under way: still waiting, sent next time', steps: [...paired, w('phone', 'a', 'One', T(5, B)), call({ meanwhile: [w('phone', 'a', 'Two', T(6, B))] })],
    must: { waiting: ['a'], notes: { mac: {}, phone: {} }, titles: { mac: { a: 'One' }, phone: { a: 'Two' } } } },
  { why: 'the same, one call later', steps: [...paired, w('phone', 'a', 'One', T(5, B)), call({ meanwhile: [w('phone', 'a', 'Two', T(6, B))] }), call()],
    must: { same: true, waiting: [], notes: { mac: {}, phone: {} }, titles: { mac: { a: 'Two' } } } },
  { why: 'deleted on the Mac, edited later on the phone: stays deleted', steps: [...paired, { do: 'write', on: 'mac', id: 'a', changes: { deleted: true }, t: T(5) }, w('phone', 'a', 'Edited', T(6, B)), call()], must: { same: true } },
  { why: '450 tasks from the Mac', steps: [{ do: 'generate', on: 'mac', count: 450, t: T(1) }, call(), call(), call(), call()], must: { same: true, replies: [200, 200, 50, 0] } },
  { why: '450 tasks from the phone', steps: [{ do: 'generate', on: 'phone', count: 450, t: T(1, B) }, call(), call(), call(), call()], must: { same: true, requests: [200, 200, 50, 0], replies: [0, 0, 0, 0] } },
  { why: 'the Mac lost its store (new epoch): the phone gives everything back', steps: [...paired, w('phone', 'b', 'Mine', T(5, B)), call(), { do: 'macLosesStore', epoch: 'e2' }, w('mac', 'n', 'New on the Mac', T(8)), call(), call()],
    must: { same: true, waiting: [], notes: { mac: {}, phone: {} }, titles: { mac: { a: 'Report', b: 'Mine', n: 'New on the Mac' } } } },
  { why: 'the Mac was restored from a backup and its counter is behind the phone: it takes a new epoch', steps: [...paired, { do: 'macBackup' }, w('mac', 'c', 'After the backup', T(5)), w('mac', 'd', 'Also after', T(6)), call(), { do: 'macRestoresBackup', epoch: 'e2' }, w('mac', 'e', 'After the restore', T(9)), call(), call()],
    must: { same: true, waiting: [], titles: { mac: { a: 'Report', c: 'After the backup', d: 'Also after', e: 'After the restore' } } } },
  { why: 'two phones on one Mac', steps: [...paired, call2(), w('phone', 'a', 'By phone 1', T(5, B)), w('phone2', 'a', 'By phone 2', T(6, C)), call(), call2(), call()],
    must: { same: true, notes: { mac: { a: { title: { v: 'By phone 1', t: T(5, B) } } }, phone: { a: { title: { v: 'By phone 1', t: T(5, B) } } }, phone2: {} } } },
]

/** Raw HTTP: what a Mac with an empty store and epoch e1 answers, using the secret of crypto.json. */
export async function http(X, keys, otherKeys) {
  const ask = JSON.stringify({ rid: 'r1', since: '', records: [], wait: 0, name: 'Pixel', hello: 'bbbbbbbb' })
  const good = await X.sealText(keys, 'req', ask, Uint8Array.from({ length: 12 }, (_, i) => i))
  const path = `/v2/${keys.space}`
  const refuse = (why, method, p, body) => ({ why, method, path: p, body, status: 404, replyBody: '' })
  return [
    { why: 'first call', method: 'POST', path, body: good, status: 200, replyAad: 'res:r1', reply: { records: [], cursor: 'e1:0', more: false } },
    refuse('unknown space', 'POST', '/v2/00000000000000000000000000000000', good),
    refuse('right space, wrong key', 'POST', path, await X.sealText(otherKeys, 'req', ask, new Uint8Array(12))),
    refuse('garbage', 'POST', path, 'not a message'), refuse('empty', 'POST', path, ''),
    refuse('opens, but is not a request', 'POST', path, await X.sealText(keys, 'req', '[]', new Uint8Array(12))),
    refuse('a reply sent as a request', 'POST', path, await X.sealText(keys, 'res:r1', ask, new Uint8Array(12))),
    refuse('GET', 'GET', path, ''), refuse('another path', 'GET', '/', ''),
  ]
}
