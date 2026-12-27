package app.grove.core

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Test

private const val T0 = "1766800000000-0000-aaaaaaaa"

class FixtureTest {
    private val report = Report()

    @Test
    fun hlc() {
        val f = fixture("hlc")
        for (c in f["tick"].items) {
            val clock = Hlc(c["device"].text!!, c["last"].text) { c["now"].text!!.toLong() }
            report.check(c["why"], c["expect"].text, clock.next())
        }
        val up = f["ascending"].items.map { it.text!! }
        report.check("ascending", up, up.sorted())
        report.done(7)
    }

    @Test
    fun merge() {
        val f = fixture("merge")
        fun fields(e: JsonElement?) = e.items.map { it.text!! }.toSet()
        for (c in f["merge"].items) {
            val local = c["local"]?.record
            val remote = c["remote"].record
            val waiting = fields(c["dirty"])
            val m = if (local == null) Merged(remote, emptyList()) else merge(local, remote, waiting)
            report.check(c["why"], c["expect"]["record"], m.record.toJson())
            val expected = c["expect"]["conflicts"].items.map { it["name"].text to it["v"].orNull() }
            report.check(c["why"], expected, m.conflicts.map { it.name to it.lost.v })
            if (local != null) {
                report.check("other order: ${c["why"]}", m.record.toJson(), merge(remote, local).record.toJson())
                report.check("twice: ${c["why"]}", m.record.toJson(), merge(m.record, remote).record.toJson())
            }
        }
        for (c in f["edit"].items) {
            val r = c["record"].record
            val never = fields(c["dirty"])
            val entry = Entry(r, r.times().filterKeys { it !in never })
            val set = (c["changes"] as JsonObject).toMap()
            report.check(c["why"], c["expect"], entry.write(Edit(r.id, r.type, set), c["t"].text!!).record.toJson())
        }
        report.done(30)
    }

    @Test
    fun repeat() {
        val f = fixture("repeat")
        for (c in f["nextDate"].items) {
            val next = Repeat.fromJson(c["rule"]!!)!!.next(LocalDate.parse(c["anchor"].text), LocalDate.parse(c["today"].text))
            report.check(c["why"], c["expect"].text, next.toString())
        }
        for (c in f["createNext"].items) {
            val task = c["task"].record
            val stored = c["stored"].items.map { it.record }
            val all = (stored + task + c["steps"].items.map { it.record }).associateBy { it.id }
            val today = LocalDate.parse(c["today"].text)
            // "Delete only this one" is the action that creates the next occurrence and nothing else.
            val made = Snapshot(all).delete(task.id, today).drop(1).map { e ->
                all[e.id]?.let { Entry(it, it.times()) }.write(e, c["t"].text!!).record
            }
            val expect = c["expect"].items.map { it.record }
            report.check(c["why"], expect.map { it.id }.toSet(), made.map { it.id }.toSet())
            for (e in expect) report.check(c["why"], e.toJson(), made.firstOrNull { it.id == e.id }?.toJson())
        }
        val both = f["bothComplete"]
        val a = both["a"].record
        val b = both["b"].record
        report.check("both complete", both["expect"].let { it["record"] ?: it }, merge(a, b, b.f.keys).record.toJson())
        report.check("both complete, no conflict", emptyList<Conflict>(), merge(a, b, a.f.keys).conflicts)
        for (c in f["extraOccurrences"].items) {
            val snap = Snapshot(c["tasks"].items.map { it.record }.associateBy { it.id })
            report.check(c["why"], c["expect"].items.map { it.text }.toSet(), snap.records.keys - snap.open.map { it.id }.toSet() - snap.records.values.filter { it.deleted || it.done != null }.map { it.id }.toSet())
        }
        report.done(30)
    }

    /** today.json writes tasks as plain values. */
    private fun snapshot(tasks: JsonElement?, lists: JsonElement? = null): Snapshot {
        fun records(e: JsonElement?, type: String) = e.items.map { t ->
            Record(t["id"].text!!, type, (t as JsonObject).filterKeys { it != "id" }.mapValues { Field(it.value, T0) })
        }
        return Snapshot((records(tasks, TASK) + records(lists, LIST)).associateBy { it.id })
    }

    @Test
    fun today() {
        val f = fixture("today")
        for (c in f["today"].items) {
            val v = snapshot(c["tasks"]).today(c["now"].at(), c["tz"].zone())
            val e = c["expect"]
            fun row(r: TodayRow) = JsonObject(
                mapOf(
                    "id" to json(r.task.id),
                    "time" to json(r.time?.toString()),
                    "kind" to json(if (r.time == null) null else if (r.byDeadline) "deadline" else "start"),
                    "overdue" to json(r.overdue),
                ),
            )
            val now = c["now"].at()
            val overdue = v.overdue.map { JsonObject(mapOf("id" to json(it.id), "reason" to json(if (passed(it.deadline, now)) "deadline" else "start"))) }
            report.check(c["why"], e["overdue"], JsonArray(overdue))
            report.check(c["why"], e["timed"], JsonArray(v.timed.map(::row)))
            report.check(c["why"], e["anyTime"], JsonArray(v.anytime.map(::row)))
            report.check(c["why"], e["next"].text, v.next)
            report.check(
                c["why"], e["gaps"].items.map { it["before"].text to it["label"].text },
                v.timed.filter { it.free != null }.map { it.task.id to minutesText(it.free!!) + " free" },
            )
            report.check(c["why"], e["empty"].text, if (!v.isEmpty) null else if (v.allDone) "allDone" else "nothing")
        }
        for (c in f["deadlineLabel"].items) {
            val today = c["now"].at().toLocalDate()
            report.check(c, c["h12"].text, dueText(c["deadline"].text!!, today, false))
            report.check(c, c["h24"].text, dueText(c["deadline"].text!!, today, true))
        }
        for (c in f["widget"].items) {
            val w = snapshot(c["tasks"], c["lists"]).widget(c["now"].at(), c["limit"].number, false)
            report.check(c["why"], c["expect"]["heading"].text, w.heading)
            report.check(c["why"], c["expect"]["more"].number, w.more)
            report.check(
                c["why"], c["expect"]["rows"].items.map { Triple(it["id"].text, it["label"].text, it["overdue"].yes) },
                w.rows.map { Triple(it.id, it.time, it.overdue) },
            )
        }
        for (c in f["moveToToday"].items) report.check(c["why"], c["expect"].text, startToday(c["start"].text, c["now"].at()))
        report.done(100)
    }

    @Test
    fun deadlines() {
        val f = fixture("deadlines")
        val now = f["now"].at()
        fun ids(rows: List<Record>) = rows.map { it.id }
        for (c in f["lists"].items) {
            val rows = snapshot(c["tasks"]).deadlines()
            report.check(c["why"], c["list"].items.map { it.text }, ids(rows))
            c["buckets"]?.let { b -> for (t in rows) report.check("${c["why"]}: ${t.id}", b[t.id].text, bucket(t, now).name.lowercase()) }
            for (by in listOf(DueFilter.Today, DueFilter.Tomorrow, DueFilter.Week)) c[by.name.lowercase()]?.let {
                report.check("${c["why"]}: $by", it.items.map { x -> x.text }, ids(rows.filter(by, now)))
            }
        }
        for (c in f["moves"].items) {
            val snap = snapshot(c["tasks"])
            val edits = snap.drag(c["visible"].items.map { it.text!! }, c["id"].text!!, c["to"].number)
            report.check(c["why"], c["write"], JsonObject(edits.associate { it.id to it.set.getValue("order") }))
            val after = snap.records + edits.associate { e -> e.id to snap.records.getValue(e.id).let { it.copy(f = it.f + e.set.mapValues { (_, v) -> Field(v, T0) }) } }
            report.check(c["why"], c["after"].items.map { it.text }, ids(Snapshot(after).deadlines()))
        }
        for (c in f["history"].items) {
            val done = snapshot(c["tasks"]).completed(c["tz"].zone())
            report.check(c["why"], c["completed"], JsonArray(done.map { JsonArray(listOf(json(it.task.id), json("${it.day}"), it.onTime?.let(::json) ?: JsonNull)) }))
            val y = heatmap(done, c["year"].number, c["now"].at().toLocalDate())
            report.check(c["why"], c["expect"], JsonObject(mapOf(
                "days" to JsonObject(y.days.entries.associate { (d, n) -> "$d" to json(n) }), "months" to JsonArray(y.months.map { json(it) }),
                "total" to json(y.total), "onTime" to json(y.onTime), "late" to json(y.late), "streak" to json(y.streak), "best" to json(y.best),
            )))
        }
        for (l in f["levels"].items) report.check(l, l.items[1].number, level(l.items[0].number))
        val next = nextOccurrence(f["carry"]["task"].record, LocalDate.parse(f["carry"]["today"].text))!!.third
        report.check("carry", f["carry"]["expectColor"].text, next["color"]?.v.text)
        report.check("carry", false, "order" in next)
        report.done(35)
    }

    private fun Parsed.plain() = JsonObject(
        buildMap {
            put("title", json(title))
            start?.let { put("start", json(it)) }
            deadline?.let { put("deadline", json(it)) }
            duration?.let { put("duration", json(it)) }
            if (high) put("prio", json(1))
            list?.let { put("list", json(it)) }
            repeat?.let { put("repeat", it.toJson()) }
            put("spans", JsonArray(spans.map { s ->
                JsonObject(buildMap {
                    put("kind", json(s.kind))
                    put("start", json(s.start))
                    put("end", json(s.end))
                    put("text", json(s.text))
                    if (s.guess) put("guess", json(true))
                })
            }))
        },
    )

    private fun context(f: JsonObject, c: JsonElement): Pair<Instant, ZoneId> {
        val ctx = f["contexts"][c["ctx"].text!!]
        return Instant.parse(ctx["at"].text) to ctx["tz"].zone()
    }

    @Test
    fun parse() {
        val f = fixture("parse")
        for (c in f["cases"].items + f["ignore"].items) {
            val (at, zone) = context(f, c)
            val ignore = c["ignore"].items.map { it.items[0].number until it.items[1].number }
            report.check(c["text"], c["expect"], parse(c["text"].text!!, at, zone, ignore).plain())
        }
        report.done(160)
    }

    @Test
    fun split() {
        val f = fixture("split")
        for (c in f["cases"].items) {
            val (at, zone) = context(f, c)
            val text = c["text"].text!!
            report.check(text, c["parts"].items.map { it.text }, split(text))
            report.check(text, c["tasks"], JsonArray(parseAll(text, at, zone).map { it.plain() }))
        }
        report.done(60)
    }

    @Test
    fun crypto() {
        val f = fixture("crypto")
        val secret = ByteArray(32) { f["secretHex"].text!!.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
        val keys = Keys(secret)
        assertEquals(f["space"].text, keys.space)
        assertEquals(f["bonjourId"].text, keys.beacon)
        assertEquals(f["encKeyHex"].text, hex(hkdf(secret, "grove/enc", 32)))
        for (c in f["sealed"].items) {
            val nonce = c["nonceHex"].text!!.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
            report.check(c["why"], c["body"].text, keys.seal(c["plaintext"].text!!, c["aad"].text!!, nonce))
            report.check(c["why"], c["plaintext"].text, keys.open(c["body"].text!!, c["aad"].text!!))
        }
        for (c in f["mustFail"].items) report.check(c["why"], null, keys.open(c["body"].text!!, c["aad"].text!!))
        val build = f["pair"]["build"]
        val link = PairLink(secret, build["hosts"].items.map { it.text!! }, build["port"].number, build["name"].text!!)
        report.check("build", build["link"].text, link.toUri())
        for (c in f["pair"]["parse"].items) {
            val p = PairLink.parse(c["link"].text!!)
            report.check(c["why"], hex(secret), p?.secret?.let(::hex))
            report.check(c["why"], c["hosts"].items.map { it.text }, p?.hosts)
            report.check(c["why"], c["port"].text, p?.port?.toString())
            report.check(c["why"], c["name"].text, p?.name)
        }
        for (c in f["pair"]["reject"].items) report.check(c["why"], null, PairLink.parse(c["link"].text!!))
        report.done(30)
    }
}

private fun JsonElement?.orNull(): JsonElement = this ?: JsonNull
