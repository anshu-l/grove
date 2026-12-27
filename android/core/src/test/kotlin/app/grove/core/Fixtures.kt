package app.grove.core

import java.io.File
import java.time.LocalDateTime
import java.time.ZoneId
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import org.junit.Assert.assertTrue

/** The shared fixtures in grove/core/fixtures. */
fun fixture(name: String): JsonObject =
    Json.parseToJsonElement(File(System.getProperty("grove.fixtures"), "$name.json").readText()) as JsonObject

operator fun JsonElement?.get(name: String): JsonElement? = (this as? JsonObject)?.let { it[name as String?] }?.takeIf { it !is JsonNull }
val JsonElement?.items: List<JsonElement> get() = (this as? JsonArray).orEmpty()
val JsonElement?.text: String? get() = (this as? JsonPrimitive)?.contentOrNull
val JsonElement?.number: Int get() = (this as JsonPrimitive).int
val JsonElement?.yes: Boolean get() = (this as? JsonPrimitive)?.booleanOrNull == true
val JsonElement?.record: Record get() = Record.fromJson(this!!)
fun JsonElement?.at(): LocalDateTime = LocalDateTime.parse(text)
fun JsonElement?.zone(): ZoneId = ZoneId.of(text)

/** Collects every failing case instead of stopping at the first one. */
class Report {
    private val failures = ArrayList<String>()
    private var count = 0

    fun check(why: Any?, expected: Any?, actual: Any?) {
        count++
        val equal = if (expected is JsonElement && actual is JsonElement) same(expected, actual) else expected == actual
        if (!equal) failures += "$why\n  expected $expected\n  actual   $actual"
    }

    fun done(atLeast: Int = 1) {
        assertTrue("only $count checks", count >= atLeast)
        assertTrue("${failures.size} of $count failed\n" + failures.joinToString("\n"), failures.isEmpty())
    }
}
