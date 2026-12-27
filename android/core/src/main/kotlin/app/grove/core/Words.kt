package app.grove.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.int

/** Word lists shared by every implementation, packed from grove/core/fixtures/words.json at build time. */
internal object Words {
    private val root: JsonObject = Json.parseToJsonElement(
        requireNotNull(Words::class.java.getResourceAsStream("/app/grove/core/words.json")) { "words.json is missing" }
            .use { it.readBytes().decodeToString() },
    ) as JsonObject

    private fun text(e: JsonElement) = (e as JsonPrimitive).content
    private fun set(name: String): Set<String> = (root.getValue(name) as JsonArray).mapTo(HashSet(), ::text)
    private fun ints(name: String): Map<String, Int> = (root.getValue(name) as JsonObject).mapValues { (it.value as JsonPrimitive).int }
    private fun texts(name: String): Map<String, String> = (root.getValue(name) as JsonObject).mapValues { text(it.value) }

    val numbers = ints("numbers")
    val hindiNumbers = ints("hindiNumbers")
    val minuteWords = ints("minuteWords")
    val weekdays = ints("weekdays")
    val months = ints("months")
    val relativeDays = ints("relativeDays")
    val dayparts = texts("dayparts")
    val daypartDefaults = ints("daypartDefaults")
    val units = texts("units")
    val ampm = texts("ampm")
    val riskyWeekdays = set("riskyWeekdays")
    val baje = set("baje")
    val half = set("half")
    val oneAndHalf = set("oneAndHalf")
    val twoAndHalf = set("twoAndHalf")
    val plusHalf = set("plusHalf")
    val plusQuarter = set("plusQuarter")
    val minusQuarter = set("minusQuarter")
    val deadlinePrefix = set("deadlinePrefix")
    val startPrefix = set("startPrefix")
    val afterPrefix = set("afterPrefix")
    val openHourPrefix = set("openHourPrefix")
    val notHourNext = set("notHourNext")
    val deadlineSuffix = set("deadlineSuffix")
    val before = set("before")
    val se = set("se")
    val later = set("later")
    val particles = set("particles")
    val ke = set("ke")
    val liye = set("liye")
    val nextWords = set("nextWords")
    val thisWords = set("thisWords")
    val tarikh = set("tarikh")
    val every = set("every")
    val dailyWords = set("dailyWords")
    val and = set("and")
    val priority = set("priority")
    val not = set("not")
    val hai = set("hai")
    val splitWords = set("splitWords")
    val abbreviations = set("abbreviations")
    val fillers = set("fillers")
    val verbs = set("verbs")
    val joiners = set("joiners")
    val shoppingVerbs = set("shoppingVerbs")
    val nounVerbs = set("nounVerbs")
    val determiners = set("determiners")
    val pronouns = set("pronouns")
    val hindiVerbs = set("hindiVerbs")
    val priorityPhrases: Set<Pair<String, String>> = (root.getValue("priorityPhrases") as JsonArray)
        .mapTo(HashSet()) { (it as JsonArray).let { p -> text(p[0]) to text(p[1]) } }
    val quietRepeats: Map<String, Repeat> = (root.getValue("quietRepeats") as JsonObject)
        .mapValues { (it.value as JsonArray).let { p -> Repeat(text(p[0]), (p[1] as JsonPrimitive).int) } }
}
