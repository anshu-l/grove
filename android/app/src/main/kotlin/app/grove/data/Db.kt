package app.grove.data

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteDatabaseCorruptException
import android.database.sqlite.SQLiteException
import android.database.sqlite.SQLiteOpenHelper
import android.util.Log
import app.grove.core.Entry
import app.grove.core.Field
import app.grove.core.Record
import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/** Plain SQLite: one table of records and one of single values. Room would add a processor for two queries. */
class Db(ctx: Context, name: String = "grove.db", private val onDamage: () -> Unit = {}) :
    SQLiteOpenHelper(ctx, name, null, 1, { db -> setAside(db); onDamage() }) {

    override fun onConfigure(db: SQLiteDatabase) {
        db.enableWriteAheadLogging()
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            "CREATE TABLE record (id TEXT PRIMARY KEY, json TEXT NOT NULL, known TEXT NOT NULL, " +
                "lost TEXT NOT NULL) WITHOUT ROWID",
        )
        db.execSQL("CREATE TABLE meta (name TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
    override fun onDowngrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = throw NewerStore()

    /** Android opens a damaged file without complaint and only fails when it reads. Then a second try gets the new file. */
    private fun <T> read(block: (SQLiteDatabase) -> T): T = try {
        block(readableDatabase)
    } catch (_: SQLiteDatabaseCorruptException) {
        close()
        block(readableDatabase)
    }

    /** A row that cannot be read stays in the file and is left out. If the Mac has that task, it comes back with the daily full comparison. */
    fun load(): HashMap<String, Entry> = read { db ->
        val out = HashMap<String, Entry>()
        db.rawQuery("SELECT json, known, lost FROM record", null).use { c ->
            while (c.moveToNext()) {
                try {
                    val record = Record.parse(c.getString(0))
                    val lost = objectOf(c.getString(2)).mapValues { (_, v) -> fieldOf(v as JsonObject) }
                    out[record.id] = Entry(record, times(c.getString(1)), lost)
                } catch (e: RuntimeException) { // Wrong JSON, a wrong shape, or a missing value.
                    Log.w("Grove", "One row could not be read and was left alone: ${e.javaClass.simpleName}")
                }
            }
        }
        out
    }

    fun meta(name: String): String? = read { db ->
        db.rawQuery("SELECT value FROM meta WHERE name = ?", arrayOf(name)).use {
            if (it.moveToFirst()) it.getString(0) else null
        }
    }

    /** Saves everything or nothing. A null value removes the name. */
    fun save(entries: Collection<Entry>, meta: Map<String, String?> = emptyMap()) {
        if (entries.isEmpty() && meta.isEmpty()) return
        val db = writableDatabase
        db.beginTransaction()
        try {
            for (e in entries) {
                db.insertWithOnConflict("record", null, ContentValues(4).apply {
                    put("id", e.record.id)
                    put("json", e.record.toJson().toString())
                    put("known", text(e.known))
                    put("lost", JsonObject(e.lost.mapValues { (_, x) ->
                        JsonObject(mapOf("v" to x.v, "t" to JsonPrimitive(x.t), "b" to JsonPrimitive(x.b)))
                    }).toString())
                }, SQLiteDatabase.CONFLICT_REPLACE)
            }
            for ((name, value) in meta) {
                if (value == null) db.delete("meta", "name = ?", arrayOf(name))
                else db.insertWithOnConflict("meta", null, ContentValues(2).apply {
                    put("name", name)
                    put("value", value)
                }, SQLiteDatabase.CONFLICT_REPLACE)
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun clear() {
        writableDatabase.delete("record", null, null)
    }

    private fun times(text: String) = objectOf(text).mapValues { (_, v) -> (v as JsonPrimitive).content }
    private fun text(times: Map<String, String>) = JsonObject(times.mapValues { JsonPrimitive(it.value) }).toString()
    private fun objectOf(text: String) = Json.parseToJsonElement(text) as JsonObject
    private fun fieldOf(o: JsonObject) = Field(
        o["v"] ?: JsonNull,
        (o["t"] as JsonPrimitive).content,
        (o["b"] as? JsonPrimitive)?.contentOrNull ?: "",
    )
}

/** The task file was written by a later version of Grove. It is not touched. */
class NewerStore : SQLiteException("made by a newer Grove")

/** Android's own answer to a damaged database is to delete it. This one renames it, so the tasks in it can still be rescued. */
private fun setAside(db: SQLiteDatabase) {
    val path = db.path
    try {
        // While it is still being opened Android goes on with this same object, on the new file.
        if (db.isOpen) db.close()
    } catch (_: SQLiteException) {
        // It is beyond closing; the file can still be moved.
    }
    if (path == null) return
    val stamp = System.currentTimeMillis()
    for (end in listOf("", "-wal", "-journal")) {
        val file = File(path + end)
        if (file.exists()) file.renameTo(File("$path-damaged-$stamp$end"))
    }
    File("$path-shm").delete() // Only an index of the -wal file, made again when needed.
}
