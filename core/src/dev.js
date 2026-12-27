// Shared by the two stand-ins.
import { readFileSync, renameSync, writeFileSync } from 'node:fs'
import { val } from './merge.js'
import { parse } from './parse.js'
import { extraOccurrences } from './repeat.js'

export function option(name) {
  const i = process.argv.indexOf('--' + name)
  return i > 0 ? process.argv[i + 1] : undefined
}
/** A JSON file written in one step, or nothing without a name. Test data only: the secret is in plain text. */
export const persist = file => ({
  load() { try { return file ? JSON.parse(readFileSync(file, 'utf8')) : null } catch (e) { if (e.code === 'ENOENT') return null; throw e } },
  save(x) { if (!file) return; writeFileSync(file + '.new', JSON.stringify(x), { mode: 0o600 }); renameSync(file + '.new', file) },
})

const open = store => store.all().filter((r, _, all) => !extraOccurrences(all).includes(r.id) && r.type === 'task' && val(r, 'deleted') !== true && !val(r, 'done')).sort((a, b) => (a.f.created?.v + a.id < b.f.created?.v + b.id ? -1 : 1))

export function command(store, verb, text) {
  const [n, ...rest] = text.split(' '), task = open(store)[+n - 1]
  if (verb === 'add') {
    const { spans, list, ...t } = parse(text, new Date(store.clock()).toISOString(), store.tz) // lists are left out here
    store.write(crypto.randomUUID(), { ...t, created: new Date(store.clock()).toISOString().slice(0, 19) + 'Z' })
  } else if (verb === 'list') {
    open(store).forEach((r, i) => console.log(`${i + 1}. ${val(r, 'title')}  ${[val(r, 'start'), val(r, 'deadline') && 'due ' + val(r, 'deadline'), val(r, 'repeat') && 'repeats'].filter(Boolean).join(', ')}`))
    for (const [, row] of store.rows) for (const [name, x] of Object.entries(row.notes)) console.log(`   "${val(row.rec, 'title')}": ${name} also changed on the other device: ${x.v}`)
  } else if (!task && ['done', 'del', 'rename'].includes(verb)) console.log('No such task')
  else if (verb === 'done') store.complete(task.id)
  else if (verb === 'del') store.write(task.id, { deleted: true })
  else if (verb === 'rename') store.write(task.id, { title: rest.join(' ') })
  else console.log('Unknown command')
}
