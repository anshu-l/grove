// A stand-in for the phone app:
//   node dev-phone.mjs "<pair link>" [--state phone.json] [--at 127.0.0.1:47800] <command>
// Commands: list | add <text> | done <n> | del <n> | rename <n> <text>   change this phone, then sync
//           sync                                                         one exchange
//           watch                                                        hold the call and show changes
//           fill <count>                                                 add many tasks, then sync
// Without --state the phone is a new, empty one every time.
import { parsePairLink } from './src/crypto.js'
import { command, option, persist } from './src/dev.js'
import { syncPhone } from './src/net.js'
import { Phone } from './src/store.js'

const files = persist(option('state')), at = option('at')
const [link, verb = 'sync', ...rest] = process.argv.slice(2).filter((x, i, all) => !x.startsWith('--') && !all[i - 1]?.startsWith('--'))
const pair = parsePairLink(link || '')
if (!pair) { console.error('Give the pair link first, in quotes'); process.exit(1) }
const old = files.load()
const tz = Intl.DateTimeFormat().resolvedOptions().timeZone
const store = new Phone({ device: old ? undefined : crypto.randomUUID().slice(0, 8), tz, state: old?.store })
const save = () => files.save({ store: store.save() })

if (verb === 'fill') for (let i = 1; i <= +rest[0]; i++) store.write(crypto.randomUUID(), { title: `Task ${i}` })
else if (!['sync', 'watch', 'list'].includes(verb)) command(store, verb, rest.join(' '))
save()

let good = at || null
async function sync(wait) {
  let last
  for (const address of [good, ...pair.hosts.map(h => `${h}:${pair.port}`)].filter(Boolean)) {
    try { const n = await syncPhone(store, pair.secret, address, { wait, save, name: 'Dev phone' }); good = address; return n } catch (e) { last = e }
  }
  throw last || new Error('no address to try')
}
try {
  const n = await sync(0)
  console.log(`Up to date after ${n} call(s) with ${good}`)
} catch (e) {
  console.log(`Not synced: ${e.cause?.code || e.message}. ${store.waiting().length} change(s) waiting`)
  if (verb !== 'watch') process.exitCode = 2
}
command(store, 'list', '')
if (verb === 'watch') {
  for (let shown = store.save(), pause = 1000; ;) {
    try { await sync(25); pause = 1000 } catch { await new Promise(r => setTimeout(r, pause)); pause = Math.min(pause * 2, 30_000) }
    const now = JSON.stringify([...store.rows].map(([id, r]) => [id, r.rec]))
    if (now !== shown) { shown = now; console.log('---'); command(store, 'list', '') }
  }
}
process.exit() // an abandoned call to a dead address would keep Node alive for 10 s
