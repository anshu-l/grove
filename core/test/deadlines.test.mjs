import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { nextOccurrence } from '../src/repeat.js'
import { bucket, completed, filter, heatmap, level, list, move } from '../src/deadlines.js'

const f = JSON.parse(readFileSync(new URL('../fixtures/deadlines.json', import.meta.url)))
const ids = rows => rows.map(t => t.id)

test('list, buckets and filters', () => {
  for (const c of f.lists) {
    const rows = list(c.tasks, f.now)
    assert.deepEqual(ids(rows), c.list, c.why)
    for (const t of rows) if (c.buckets) assert.equal(bucket(t, f.now), c.buckets[t.id], `${c.why}: ${t.id}`)
    for (const name of ['today', 'tomorrow', 'week']) if (c[name]) assert.deepEqual(ids(filter(rows, name, f.now)), c[name], name)
  }
})

test('dragging', () => {
  for (const c of f.moves) {
    const rows = list(c.tasks, f.now)
    const write = move(rows, c.visible, c.id, c.to)
    assert.deepEqual(write, c.write, c.why)
    assert.deepEqual(ids(list(c.tasks.map(t => (t.id in write ? { ...t, order: write[t.id] } : t)), f.now)), c.after, c.why)
  }
})

test('history and heatmap', () => {
  for (const c of f.history) {
    assert.deepEqual(completed(c.tasks, c.tz).map(x => [x.id, x.day, x.onTime]), c.completed, c.why)
    assert.deepEqual(heatmap(c.tasks, c.year, c.now, c.tz), c.expect, c.why)
  }
  for (const [n, l] of f.levels) assert.equal(level(n), l)
})

test('colour carries to the next occurrence', () => {
  const next = nextOccurrence(f.carry.task, f.carry.today)
  assert.equal(next.f.color?.v, f.carry.expectColor)
  assert.equal('order' in next.f, false)
})
