// A stand-in for the Mac app: node dev-mac.mjs [--state file.json] [--secret base64url] [--seed]
//   PORT=47800 HOST=127.0.0.1 node dev-mac.mjs      HOST=0.0.0.0 lets a phone on the same Wi-Fi in
// Prints a pair link. Then type: list | add <text> | done <n> | del <n> | rename <n> <text> | phones | link | quit
// The Android emulator reaches this Mac as 10.0.2.2, so that hint is always in the link.
// There is no Bonjour here. To test finding the Mac, run in another window (press ctrl-C to stop):
//   dns-sd -R "Dev Mac" _grove._tcp . 47800 id=<bonjour id printed below> v=2
import { networkInterfaces } from 'node:os'
import { b64u, deriveKeys, pairLink, unb64u } from './src/crypto.js'
import { command, option, persist } from './src/dev.js'
import { serveMac } from './src/net.js'
import { Mac } from './src/store.js'

const { PORT = '47800', HOST = '127.0.0.1' } = process.env
const files = persist(option('state'))
const old = files.load()
const secret = unb64u(option('secret') || old?.secret || b64u(crypto.getRandomValues(new Uint8Array(32))))
if (secret.length !== 32) { console.error('The secret must be 32 bytes'); process.exit(1) }
const tz = Intl.DateTimeFormat().resolvedOptions().timeZone
const store = new Mac({ device: old ? undefined : crypto.randomUUID().slice(0, 8), tz, state: old?.store })
const save = () => files.save({ secret: b64u(secret), store: store.save() })

const server = await serveMac(store, secret, { onChange: () => { save(); console.log('changed by a phone') } })
if (process.argv.includes('--seed')) for (const text of ['Report by friday 6pm', 'Buy milk', 'Gym every day 7am']) command(store, 'add', text)
save()
server.on('error', e => { console.error('Could not start:', e.code); process.exit(1) })
server.listen(+PORT, HOST, async () => {
  const hosts = Object.values(networkInterfaces()).flat().filter(x => x.family === 'IPv4' && !x.internal).map(x => x.address)
  const show = () => console.log(pairLink({ secret, hosts: HOST === '127.0.0.1' ? ['10.0.2.2', '127.0.0.1'] : [...hosts, '10.0.2.2'], port: server.address().port, name: 'Dev Mac' }))
  console.log(`Listening on ${HOST}:${server.address().port}, bonjour id ${(await deriveKeys(secret)).space.slice(0, 16)}`)
  show()
  process.stdin.setEncoding('utf8').on('data', text => {
    for (const line of text.split('\n').filter(Boolean)) {
      const [verb, ...rest] = line.trim().split(' ')
      if (verb === 'quit') process.exit(0)
      else if (verb === 'link') show()
      else if (verb === 'phones') for (const [id, p] of server.phones) console.log(id, p.name, 'has', p.since || 'nothing', 'of', `${store.epoch}:${store.seq}`)
      else { command(store, verb, rest.join(' ')); save(); server.changed() }
    }
  })
})
