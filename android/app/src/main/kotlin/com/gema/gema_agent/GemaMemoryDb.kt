package com.gema.gema_agent

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONArray
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import kotlin.math.abs
import kotlin.math.sqrt

class GemaMemoryDb(context: Context) : SQLiteOpenHelper(context, DB_NAME, null, DB_VERSION) {

    companion object {
        private const val DB_NAME = "gema_memory.db"
        private const val DB_VERSION = 4
        private const val LOCAL_DIM = 256

        @Volatile
        private var instance: GemaMemoryDb? = null

        fun getInstance(context: Context): GemaMemoryDb {
            return instance ?: synchronized(this) {
                instance ?: GemaMemoryDb(context.applicationContext).also { instance = it }
            }
        }
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS memories (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                category TEXT NOT NULL DEFAULT 'fact',
                content TEXT NOT NULL,
                tags TEXT NOT NULL DEFAULT '',
                importance INTEGER NOT NULL DEFAULT 3,
                local_vec TEXT NOT NULL,
                api_vec TEXT,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                expires_at INTEGER,
                pinned INTEGER NOT NULL DEFAULT 0,
                source TEXT NOT NULL DEFAULT ''
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS user_profile (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS cron_jobs (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                title TEXT NOT NULL,
                instruction TEXT NOT NULL,
                schedule_type TEXT NOT NULL,
                schedule_value TEXT NOT NULL,
                next_run_at INTEGER NOT NULL,
                last_run_at INTEGER,
                enabled INTEGER NOT NULL DEFAULT 1,
                auto_execute INTEGER NOT NULL DEFAULT 0,
                action_type TEXT NOT NULL DEFAULT 'agent',
                action_target TEXT NOT NULL DEFAULT '',
                created_at INTEGER NOT NULL
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS routines (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                title TEXT NOT NULL,
                trigger_type TEXT NOT NULL,
                trigger_param TEXT NOT NULL DEFAULT '',
                instruction TEXT NOT NULL,
                enabled INTEGER NOT NULL DEFAULT 1,
                cooldown_sec INTEGER NOT NULL DEFAULT 1800,
                last_triggered_at INTEGER NOT NULL DEFAULT 0,
                created_at INTEGER NOT NULL
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS macros (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                title TEXT NOT NULL,
                instruction TEXT NOT NULL,
                icon_name TEXT NOT NULL DEFAULT 'bolt',
                created_at INTEGER NOT NULL
            )
            """.trimIndent()
        )
        seedDefaultMacrosIfEmpty(db)
    }

    private fun seedDefaultMacrosIfEmpty(db: SQLiteDatabase) {
        val count = db.rawQuery("SELECT COUNT(*) FROM macros", null).use { c ->
            if (c.moveToFirst()) c.getInt(0) else 0
        }
        if (count > 0) return
        val now = System.currentTimeMillis()
        val defaults = listOf(
            Triple("Morning Briefing", "Daily digest chalao: unread notifications, aaj ka screen time, aur pending reminders summarize karo.", "wb_sunny"),
            Triple("Deep Focus Mode", "Do Not Disturb ya silent ringer enable karo aur distraction-free focus advice do.", "self_improvement"),
            Triple("Battery Saver Setup", "Dark mode ON karo, screen brightness low (30%) aur screen timeout 30s kar do.", "battery_saver"),
            Triple("Notification Triage", "Saari active notifications padho, spam ignore karke sirf urgent messages batao.", "notifications_active")
        )
        for ((title, instr, icon) in defaults) {
            val cv = ContentValues().apply {
                put("title", title)
                put("instruction", instr)
                put("icon_name", icon)
                put("created_at", now)
            }
            db.insert("macros", null, cv)
        }
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        onCreate(db)
        if (oldVersion < 4) {
            // Update 6: memory manager expiry / pin / source columns.
            for (sql in listOf(
                "ALTER TABLE memories ADD COLUMN expires_at INTEGER",
                "ALTER TABLE memories ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0",
                "ALTER TABLE memories ADD COLUMN source TEXT NOT NULL DEFAULT ''"
            )) {
                try { db.execSQL(sql) } catch (_: Throwable) {}
            }
        }
        if (oldVersion < 2) {
            try {
                db.execSQL("ALTER TABLE cron_jobs ADD COLUMN action_type TEXT NOT NULL DEFAULT 'agent'")
            } catch (_: Throwable) {
            }
            try {
                db.execSQL("ALTER TABLE cron_jobs ADD COLUMN action_target TEXT NOT NULL DEFAULT ''")
            } catch (_: Throwable) {
            }
        }
    }

    // ---- Vector Math ----
    private fun fnvHash(s: String): Int {
        var h = 0x811c9dc5.toInt()
        for (ch in s) {
            h = h xor ch.code
            h *= 0x01000193
        }
        return abs(h)
    }

    fun computeLocalVector(text: String): FloatArray {
        val vec = FloatArray(LOCAL_DIM)
        val cleaned = text.lowercase(Locale.ROOT).replace(Regex("[^\\p{L}\\p{N}\\s]"), " ").trim()
        if (cleaned.isEmpty()) return vec

        val tokens = cleaned.split(Regex("\\s+"))
        for (tok in tokens) {
            if (tok.isEmpty()) continue
            vec[fnvHash(tok) % LOCAL_DIM] += 2.0f
            if (tok.length >= 3) {
                for (i in 0..tok.length - 3) {
                    val tri = tok.substring(i, i + 3)
                    vec[fnvHash(tri) % LOCAL_DIM] += 0.7f
                }
            }
        }
        var normSq = 0.0
        for (v in vec) normSq += v * v
        val norm = sqrt(normSq).toFloat()
        if (norm > 1e-9f) {
            for (i in vec.indices) vec[i] /= norm
        }
        return vec
    }

    fun computeGeminiEmbedding(text: String, apiKey: String?): FloatArray? {
        val key = apiKey?.trim().orEmpty()
        if (key.isEmpty() || text.isBlank()) return null
        var conn: HttpURLConnection? = null
        return try {
            val url = URL(
                "https://generativelanguage.googleapis.com/v1beta/models/" +
                    "gemini-embedding-001:embedContent?key=${URLEncoder.encode(key, "UTF-8")}"
            )
            conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 6000
                readTimeout = 6000
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
            }
            val payload = JSONObject().apply {
                put("model", "models/gemini-embedding-001")
                put(
                    "content",
                    JSONObject().put("parts", JSONArray().put(JSONObject().put("text", text.take(4000))))
                )
            }
            OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use {
                it.write(payload.toString())
            }
            if (conn.responseCode != 200) return null
            val body = conn.inputStream.bufferedReader().use { it.readText() }
            val values = JSONObject(body).optJSONObject("embedding")?.optJSONArray("values") ?: return null
            if (values.length() == 0) return null
            val arr = FloatArray(values.length())
            var normSq = 0.0
            for (i in 0 until values.length()) {
                val f = values.getDouble(i).toFloat()
                arr[i] = f
                normSq += f * f
            }
            val norm = sqrt(normSq).toFloat()
            if (norm > 1e-9f) {
                for (i in arr.indices) arr[i] /= norm
            }
            arr
        } catch (_: Throwable) {
            null
        } finally {
            conn?.disconnect()
        }
    }

    private fun floatArrayToJson(arr: FloatArray): String {
        val ja = JSONArray()
        for (v in arr) ja.put(v.toDouble())
        return ja.toString()
    }

    private fun jsonToFloatArray(raw: String?): FloatArray? {
        if (raw.isNullOrBlank()) return null
        return try {
            val ja = JSONArray(raw)
            FloatArray(ja.length()) { i -> ja.getDouble(i).toFloat() }
        } catch (_: Throwable) {
            null
        }
    }

    private fun cosineSimilarity(a: FloatArray, b: FloatArray): Double {
        if (a.isEmpty() || a.size != b.size) return 0.0
        var dot = 0.0
        var na = 0.0
        var nb = 0.0
        for (i in a.indices) {
            val va = a[i].toDouble()
            val vb = b[i].toDouble()
            dot += va * vb
            na += va * va
            nb += vb * vb
        }
        val denom = sqrt(na) * sqrt(nb)
        return if (denom > 1e-9) dot / denom else 0.0
    }

    // ---- Memories ----
    @Synchronized
    fun saveMemory(
        content: String,
        category: String = "fact",
        importance: Int = 3,
        tags: String = "",
        apiKey: String? = null,
        expiresAt: Long? = null,
        pinned: Boolean = false,
        source: String = ""
    ): Map<String, Any?> {
        val clean = content.trim()
        if (clean.isEmpty()) return mapOf("ok" to false, "error" to "Empty content")
        val now = System.currentTimeMillis()
        val localVec = computeLocalVector("$clean $tags")
        val apiVec = computeGeminiEmbedding(clean, apiKey)

        val cv = ContentValues().apply {
            put("category", category.trim().ifEmpty { "fact" })
            put("content", clean)
            put("tags", tags.trim())
            put("importance", importance.coerceIn(1, 5))
            put("local_vec", floatArrayToJson(localVec))
            if (apiVec != null) put("api_vec", floatArrayToJson(apiVec))
            put("created_at", now)
            put("updated_at", now)
            if (expiresAt != null && expiresAt > 0) put("expires_at", expiresAt)
            put("pinned", if (pinned) 1 else 0)
            put("source", source.trim())
        }
        val id = writableDatabase.insert("memories", null, cv)
        return mapOf(
            "ok" to (id > 0),
            "id" to id,
            "category" to category,
            "hasCloudVector" to (apiVec != null)
        )
    }

    @Synchronized
    fun searchMemories(
        query: String,
        category: String? = null,
        limit: Int = 8,
        apiKey: String? = null
    ): List<Map<String, Any?>> {
        val q = query.trim()
        val qLocal = computeLocalVector(q)
        val qApi = computeGeminiEmbedding(q, apiKey)

        val qWords = Regex("[\\p{L}\\p{N}]+")
            .findAll(q.lowercase(Locale.ROOT))
            .map { it.value }
            .filter { it.length >= 2 }
            .toSet()

        val nowMs = System.currentTimeMillis()
        val sql = if (!category.isNullOrBlank()) {
            "SELECT * FROM memories WHERE lower(category) = lower(?) " +
                "AND (expires_at IS NULL OR expires_at > ?)"
        } else {
            "SELECT * FROM memories WHERE (expires_at IS NULL OR expires_at > ?)"
        }
        val args = if (!category.isNullOrBlank()) {
            arrayOf(category.trim(), nowMs.toString())
        } else {
            arrayOf(nowMs.toString())
        }

        val scored = mutableListOf<Pair<Double, Map<String, Any?>>>()
        readableDatabase.rawQuery(sql, args).use { c ->
            while (c.moveToNext()) {
                val id = c.getLong(c.getColumnIndexOrThrow("id"))
                val cat = c.getString(c.getColumnIndexOrThrow("category"))
                val content = c.getString(c.getColumnIndexOrThrow("content"))
                val tags = c.getString(c.getColumnIndexOrThrow("tags"))
                val imp = c.getInt(c.getColumnIndexOrThrow("importance"))
                val created = c.getLong(c.getColumnIndexOrThrow("created_at"))
                val localVec = jsonToFloatArray(c.getString(c.getColumnIndexOrThrow("local_vec")))
                val apiVec = jsonToFloatArray(c.getString(c.getColumnIndexOrThrow("api_vec")))

                val vecSim = if (qApi != null && apiVec != null) {
                    cosineSimilarity(qApi, apiVec)
                } else if (localVec != null) {
                    cosineSimilarity(qLocal, localVec)
                } else 0.0

                val cWords = Regex("[\\p{L}\\p{N}]+")
                    .findAll("$content $tags".lowercase(Locale.ROOT))
                    .map { it.value }
                    .toSet()
                val overlap = if (qWords.isNotEmpty()) {
                    qWords.count { it in cWords }.toDouble() / qWords.size.toDouble()
                } else 0.0
                val impBoost = (imp - 1) * 0.03
                val pinnedIdx = c.getColumnIndex("pinned")
                val pinned = pinnedIdx >= 0 && c.getInt(pinnedIdx) == 1
                val score = (vecSim * 0.72) + (overlap * 0.28) + impBoost +
                    if (pinned) 0.05 else 0.0

                scored.add(
                    score to mapOf(
                        "id" to id,
                        "category" to cat,
                        "content" to content,
                        "tags" to tags,
                        "importance" to imp,
                        "score" to ((score * 10000).toInt() / 10000.0),
                        "createdAt" to created,
                        "pinned" to pinned
                    )
                )
            }
        }
        return scored.sortedByDescending { it.first }
            .take(limit.coerceIn(1, 30))
            .map { it.second }
    }

    @Synchronized
    fun listRecentMemories(
        limit: Int = 30,
        includeExpired: Boolean = true
    ): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        val where = if (includeExpired) {
            ""
        } else {
            "WHERE (expires_at IS NULL OR expires_at > ${System.currentTimeMillis()}) "
        }
        readableDatabase.rawQuery(
            "SELECT id, category, content, tags, importance, created_at, " +
                "updated_at, expires_at, pinned, source FROM memories " +
                where + "ORDER BY pinned DESC, updated_at DESC LIMIT ?",
            arrayOf(limit.toString())
        ).use { c ->
            while (c.moveToNext()) {
                out.add(
                    mapOf(
                        "id" to c.getLong(0),
                        "category" to c.getString(1),
                        "content" to c.getString(2),
                        "tags" to c.getString(3),
                        "importance" to c.getInt(4),
                        "createdAt" to c.getLong(5),
                        "updatedAt" to c.getLong(6),
                        "expiresAt" to if (c.isNull(7)) null else c.getLong(7),
                        "pinned" to (c.getInt(8) == 1),
                        "source" to (c.getString(9) ?: "")
                    )
                )
            }
        }
        return out
    }

    /** Edit a memory in place; vectors are recomputed so recall follows
     *  the new text. Without an API key the cloud vector is cleared
     *  (stale) and local-vector search keeps working. */
    @Synchronized
    fun updateMemory(
        id: Long,
        content: String,
        category: String,
        tags: String,
        importance: Int,
        expiresAt: Long?,
        clearExpiry: Boolean,
        pinned: Boolean,
        apiKey: String? = null
    ): Boolean {
        val clean = content.trim()
        if (clean.isEmpty()) return false
        val localVec = computeLocalVector("$clean $tags")
        val apiVec = computeGeminiEmbedding(clean, apiKey)
        val cv = ContentValues().apply {
            put("content", clean)
            put("category", category.trim().ifEmpty { "fact" })
            put("tags", tags.trim())
            put("importance", importance.coerceIn(1, 5))
            put("local_vec", floatArrayToJson(localVec))
            if (apiVec != null) {
                put("api_vec", floatArrayToJson(apiVec))
            } else {
                putNull("api_vec")
            }
            put("updated_at", System.currentTimeMillis())
            if (clearExpiry) {
                putNull("expires_at")
            } else if (expiresAt != null && expiresAt > 0) {
                put("expires_at", expiresAt)
            }
            put("pinned", if (pinned) 1 else 0)
        }
        return writableDatabase.update(
            "memories", cv, "id = ?", arrayOf(id.toString())
        ) > 0
    }

    @Synchronized
    fun setMemoryPinned(id: Long, pinned: Boolean): Boolean {
        val cv = ContentValues().apply { put("pinned", if (pinned) 1 else 0) }
        return writableDatabase.update(
            "memories", cv, "id = ?", arrayOf(id.toString())
        ) > 0
    }

    @Synchronized
    fun deleteExpiredMemories(nowMs: Long = System.currentTimeMillis()): Int {
        return writableDatabase.delete(
            "memories",
            "expires_at IS NOT NULL AND expires_at <= ? AND pinned = 0",
            arrayOf(nowMs.toString())
        )
    }

    @Synchronized
    fun deleteAllMemories(): Int {
        return writableDatabase.delete("memories", null, null)
    }

    @Synchronized
    fun deleteMemory(id: Long): Boolean {
        return writableDatabase.delete("memories", "id = ?", arrayOf(id.toString())) > 0
    }

    // ---- Profile ----
    @Synchronized
    fun setProfile(key: String, value: String): Map<String, Any?> {
        val k = key.trim().lowercase(Locale.ROOT)
        val v = value.trim()
        val cv = ContentValues().apply {
            put("key", k)
            put("value", v)
            put("updated_at", System.currentTimeMillis())
        }
        writableDatabase.insertWithOnConflict("user_profile", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
        return mapOf("ok" to true, "key" to k, "value" to v)
    }

    @Synchronized
    fun getProfile(): Map<String, String> {
        val map = LinkedHashMap<String, String>()
        readableDatabase.rawQuery("SELECT key, value FROM user_profile ORDER BY key", null).use { c ->
            while (c.moveToNext()) {
                map[c.getString(0)] = c.getString(1)
            }
        }
        return map
    }

    // ---- Cron & Reminders ----
    private fun normalizeScheduleType(raw: String): String {
        return when (raw.trim().lowercase(Locale.ROOT)) {
            "relative", "delay", "timer", "after", "one_time", "onetime" -> "once"
            "every" -> "interval"
            else -> raw.trim().lowercase(Locale.ROOT)
        }
    }

    fun computeNextRunMs(scheduleType: String, scheduleValue: String, nowMs: Long = System.currentTimeMillis()): Long {
        val st = normalizeScheduleType(scheduleType)
        val sv = scheduleValue.trim()
        val cal = Calendar.getInstance().apply { timeInMillis = nowMs }
        val durRegex = Regex(
            "^(?:(?:in|after|every)\\s+)?(\\d+)\\s*(s|sec|secs|second|seconds|m|min|mins|minute|minutes|h|hr|hrs|hour|hours|d|day|days)?$",
            RegexOption.IGNORE_CASE
        )

        when (st) {
            "interval" -> {
                val m = durRegex.matchEntire(sv)
                    ?: throw IllegalArgumentException("Invalid interval: $sv")
                val n = m.groupValues[1].toLong()
                val u = m.groupValues[2].lowercase(Locale.ROOT).ifEmpty { "m" }.first()
                val mult = when (u) {
                    's' -> 1000L
                    'm' -> 60_000L
                    'h' -> 3_600_000L
                    else -> 86_400_000L
                }
                return nowMs + (n * mult).coerceAtLeast(5000L)
            }
            "daily" -> {
                val m = Regex("^(\\d{1,2}):(\\d{2})$").matchEntire(sv)
                    ?: throw IllegalArgumentException("Expected HH:MM for daily: $sv")
                val hh = m.groupValues[1].toInt()
                val mm = m.groupValues[2].toInt()
                cal.set(Calendar.HOUR_OF_DAY, hh)
                cal.set(Calendar.MINUTE, mm)
                cal.set(Calendar.SECOND, 0)
                cal.set(Calendar.MILLISECOND, 0)
                if (cal.timeInMillis <= nowMs) cal.add(Calendar.DAY_OF_MONTH, 1)
                return cal.timeInMillis
            }
            "once" -> {
                val rel = durRegex.matchEntire(sv)
                if (rel != null && rel.groupValues[2].isNotEmpty()) {
                    val n = rel.groupValues[1].toLong()
                    val u = rel.groupValues[2].lowercase(Locale.ROOT).first()
                    val mult = when (u) {
                        's' -> 1000L
                        'm' -> 60_000L
                        'h' -> 3_600_000L
                        else -> 86_400_000L
                    }
                    return nowMs + (n * mult).coerceAtLeast(2000L)
                }
                val hm = Regex("^(\\d{1,2}):(\\d{2})$").matchEntire(sv)
                if (hm != null) {
                    cal.set(Calendar.HOUR_OF_DAY, hm.groupValues[1].toInt())
                    cal.set(Calendar.MINUTE, hm.groupValues[2].toInt())
                    cal.set(Calendar.SECOND, 0)
                    cal.set(Calendar.MILLISECOND, 0)
                    if (cal.timeInMillis <= nowMs) cal.add(Calendar.DAY_OF_MONTH, 1)
                    return cal.timeInMillis
                }
                for (pat in listOf("yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss")) {
                    try {
                        val sdf = SimpleDateFormat(pat, Locale.US)
                        val dt = sdf.parse(sv)
                        if (dt != null) return dt.time
                    } catch (_: Throwable) {
                    }
                }
                throw IllegalArgumentException("Invalid one-time schedule: $sv")
            }
            "cron" -> {
                val parts = sv.split(Regex("\\s+"))
                if (parts.size != 5) throw IllegalArgumentException("Cron needs 5 fields: $sv")
                cal.set(Calendar.SECOND, 0)
                cal.set(Calendar.MILLISECOND, 0)
                cal.add(Calendar.MINUTE, 1)
                for (i in 0 until 60 * 24 * 35) {
                    val min = cal.get(Calendar.MINUTE)
                    val hr = cal.get(Calendar.HOUR_OF_DAY)
                    val dom = cal.get(Calendar.DAY_OF_MONTH)
                    val mon = cal.get(Calendar.MONTH) + 1
                    val dow = cal.get(Calendar.DAY_OF_WEEK) - 1 // 0=Sunday..6=Saturday
                    if (matchCronField(parts[0], min) &&
                        matchCronField(parts[1], hr) &&
                        matchCronField(parts[2], dom) &&
                        matchCronField(parts[3], mon) &&
                        matchCronField(parts[4], dow)
                    ) {
                        return cal.timeInMillis
                    }
                    cal.add(Calendar.MINUTE, 1)
                }
                throw IllegalArgumentException("No cron match in 35 days: $sv")
            }
            else -> throw IllegalArgumentException("Unknown schedule_type: $scheduleType")
        }
    }

    private fun matchCronField(field: String, value: Int): Boolean {
        val f = field.trim()
        if (f == "*") return true
        for (part in f.split(",")) {
            val p = part.trim()
            if (p.startsWith("*/")) {
                val step = p.substring(2).toIntOrNull()?.coerceAtLeast(1) ?: continue
                if (value % step == 0) return true
            } else if ("-" in p) {
                val bounds = p.split("-", limit = 2)
                val lo = bounds[0].toIntOrNull() ?: continue
                val hi = bounds[1].toIntOrNull() ?: continue
                if (value in lo..hi) return true
            } else if (p.toIntOrNull() == value) {
                return true
            }
        }
        return false
    }

    @Synchronized
    fun createCronJob(
        title: String,
        instruction: String,
        scheduleType: String,
        scheduleValue: String,
        autoExecute: Boolean = false,
        actionType: String = "agent",
        actionTarget: String = ""
    ): Map<String, Any?> {
        val now = System.currentTimeMillis()
        val normType = normalizeScheduleType(scheduleType)
        val nextRun = computeNextRunMs(normType, scheduleValue, now)
        val cv = ContentValues().apply {
            put("title", title.trim())
            put("instruction", instruction.trim())
            put("schedule_type", normType)
            put("schedule_value", scheduleValue.trim())
            put("next_run_at", nextRun)
            put("enabled", 1)
            put("auto_execute", if (autoExecute) 1 else 0)
            put("action_type", actionType.trim().ifEmpty { "agent" })
            put("action_target", actionTarget.trim())
            put("created_at", now)
        }
        val id = writableDatabase.insert("cron_jobs", null, cv)
        val fmt = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.getDefault()).format(nextRun)
        return mapOf(
            "ok" to (id > 0),
            "id" to id,
            "title" to title,
            "nextRunAt" to nextRun,
            "nextRunFormatted" to fmt
        )
    }

    @Synchronized
    fun listCronJobs(includeDisabled: Boolean = true): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        val sql = if (includeDisabled) {
            "SELECT * FROM cron_jobs ORDER BY next_run_at ASC"
        } else {
            "SELECT * FROM cron_jobs WHERE enabled = 1 ORDER BY next_run_at ASC"
        }
        val sdf = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.getDefault())
        readableDatabase.rawQuery(sql, null).use { c ->
            while (c.moveToNext()) {
                val nextRun = c.getLong(c.getColumnIndexOrThrow("next_run_at"))
                val actTypeIdx = c.getColumnIndex("action_type")
                val actTargetIdx = c.getColumnIndex("action_target")
                out.add(
                    mapOf(
                        "id" to c.getLong(c.getColumnIndexOrThrow("id")),
                        "title" to c.getString(c.getColumnIndexOrThrow("title")),
                        "instruction" to c.getString(c.getColumnIndexOrThrow("instruction")),
                        "scheduleType" to c.getString(c.getColumnIndexOrThrow("schedule_type")),
                        "scheduleValue" to c.getString(c.getColumnIndexOrThrow("schedule_value")),
                        "nextRunAt" to nextRun,
                        "nextRunFormatted" to sdf.format(nextRun),
                        "enabled" to (c.getInt(c.getColumnIndexOrThrow("enabled")) == 1),
                        "autoExecute" to (c.getInt(c.getColumnIndexOrThrow("auto_execute")) == 1),
                        "actionType" to (if (actTypeIdx >= 0) c.getString(actTypeIdx) else "agent"),
                        "actionTarget" to (if (actTargetIdx >= 0) c.getString(actTargetIdx) else "")
                    )
                )
            }
        }
        return out
    }

    @Synchronized
    fun toggleCronJob(id: Long, enabled: Boolean): Boolean {
        val cv = ContentValues().apply { put("enabled", if (enabled) 1 else 0) }
        return writableDatabase.update("cron_jobs", cv, "id = ?", arrayOf(id.toString())) > 0
    }

    @Synchronized
    fun deleteCronJob(id: Long): Boolean {
        return writableDatabase.delete("cron_jobs", "id = ?", arrayOf(id.toString())) > 0
    }

    @Synchronized
    fun pollDueJobs(nowMs: Long = System.currentTimeMillis()): List<Map<String, Any?>> {
        val due = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(
            "SELECT * FROM cron_jobs WHERE enabled = 1 AND next_run_at <= ? ORDER BY next_run_at ASC",
            arrayOf(nowMs.toString())
        ).use { c ->
            while (c.moveToNext()) {
                val id = c.getLong(c.getColumnIndexOrThrow("id"))
                val title = c.getString(c.getColumnIndexOrThrow("title"))
                val instruction = c.getString(c.getColumnIndexOrThrow("instruction"))
                val stype = c.getString(c.getColumnIndexOrThrow("schedule_type"))
                val sval = c.getString(c.getColumnIndexOrThrow("schedule_value"))
                val autoExec = c.getInt(c.getColumnIndexOrThrow("auto_execute")) == 1
                val actTypeIdx = c.getColumnIndex("action_type")
                val actTargetIdx = c.getColumnIndex("action_target")
                val actType = if (actTypeIdx >= 0) c.getString(actTypeIdx) else "agent"
                val actTarget = if (actTargetIdx >= 0) c.getString(actTargetIdx) else ""
                due.add(
                    mapOf(
                        "id" to id,
                        "title" to title,
                        "instruction" to instruction,
                        "scheduleType" to stype,
                        "scheduleValue" to sval,
                        "autoExecute" to autoExec,
                        "actionType" to actType,
                        "actionTarget" to actTarget
                    )
                )
                if (stype == "once") {
                    val cv = ContentValues().apply {
                        put("enabled", 0)
                        put("last_run_at", nowMs)
                    }
                    writableDatabase.update("cron_jobs", cv, "id = ?", arrayOf(id.toString()))
                } else {
                    try {
                        val nextRun = computeNextRunMs(stype, sval, nowMs)
                        val cv = ContentValues().apply {
                            put("next_run_at", nextRun)
                            put("last_run_at", nowMs)
                        }
                        writableDatabase.update("cron_jobs", cv, "id = ?", arrayOf(id.toString()))
                    } catch (_: Throwable) {
                        val cv = ContentValues().apply {
                            put("enabled", 0)
                            put("last_run_at", nowMs)
                        }
                        writableDatabase.update("cron_jobs", cv, "id = ?", arrayOf(id.toString()))
                    }
                }
            }
        }
        return due
    }

    @Synchronized
    fun buildContextSnapshot(): String {
        val lines = mutableListOf<String>()
        val profile = getProfile()
        if (profile.isNotEmpty()) {
            lines.add("User Profile Facts: " + profile.entries.joinToString("; ") { "${it.key}=${it.value}" })
        }
        val recent = listRecentMemories(12, includeExpired = false)
        if (recent.isNotEmpty()) {
            lines.add("Recent/Important Memories:")
            for (m in recent) {
                lines.add("- [${m["category"]}] ${m["content"]}")
            }
        }
        val jobs = listCronJobs(includeDisabled = false).take(6)
        if (jobs.isNotEmpty()) {
            lines.add("Upcoming Reminders / Cron Jobs:")
            for (j in jobs) {
                lines.add("- #${j["id"]} ${j["title"]} (${j["scheduleType"]} @ ${j["nextRunFormatted"]})")
            }
        }
        return lines.joinToString("\n")
    }

    // ---- Smart Event Routines ----
    @Synchronized
    fun createRoutine(
        title: String,
        triggerType: String,
        triggerParam: String,
        instruction: String,
        cooldownSec: Int = 1800
    ): Map<String, Any?> {
        val now = System.currentTimeMillis()
        val cv = ContentValues().apply {
            put("title", title.trim().ifEmpty { "Smart Routine" })
            put("trigger_type", triggerType.trim().lowercase(Locale.ROOT))
            put("trigger_param", triggerParam.trim())
            put("instruction", instruction.trim())
            put("enabled", 1)
            put("cooldown_sec", cooldownSec.coerceIn(60, 86400))
            put("last_triggered_at", 0L)
            put("created_at", now)
        }
        val id = writableDatabase.insert("routines", null, cv)
        return mapOf(
            "ok" to (id > 0),
            "id" to id,
            "title" to title,
            "triggerType" to triggerType
        )
    }

    @Synchronized
    fun listRoutines(includeDisabled: Boolean = true): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        val sql = if (includeDisabled) {
            "SELECT * FROM routines ORDER BY id DESC"
        } else {
            "SELECT * FROM routines WHERE enabled = 1 ORDER BY id DESC"
        }
        readableDatabase.rawQuery(sql, null).use { c ->
            while (c.moveToNext()) {
                out.add(
                    mapOf(
                        "id" to c.getLong(c.getColumnIndexOrThrow("id")),
                        "title" to c.getString(c.getColumnIndexOrThrow("title")),
                        "triggerType" to c.getString(c.getColumnIndexOrThrow("trigger_type")),
                        "triggerParam" to c.getString(c.getColumnIndexOrThrow("trigger_param")),
                        "instruction" to c.getString(c.getColumnIndexOrThrow("instruction")),
                        "enabled" to (c.getInt(c.getColumnIndexOrThrow("enabled")) == 1),
                        "cooldownSec" to c.getInt(c.getColumnIndexOrThrow("cooldown_sec")),
                        "lastTriggeredAt" to c.getLong(c.getColumnIndexOrThrow("last_triggered_at"))
                    )
                )
            }
        }
        return out
    }

    @Synchronized
    fun toggleRoutine(id: Long, enabled: Boolean): Boolean {
        val cv = ContentValues().apply { put("enabled", if (enabled) 1 else 0) }
        return writableDatabase.update("routines", cv, "id = ?", arrayOf(id.toString())) > 0
    }

    @Synchronized
    fun deleteRoutine(id: Long): Boolean {
        return writableDatabase.delete("routines", "id = ?", arrayOf(id.toString())) > 0
    }

    @Synchronized
    fun markRoutineTriggered(id: Long, nowMs: Long = System.currentTimeMillis()) {
        val cv = ContentValues().apply { put("last_triggered_at", nowMs) }
        writableDatabase.update("routines", cv, "id = ?", arrayOf(id.toString()))
    }

    // ---- Saved 1-Tap Macros ----
    @Synchronized
    fun createMacro(title: String, instruction: String, iconName: String = "bolt"): Map<String, Any?> {
        val cv = ContentValues().apply {
            put("title", title.trim())
            put("instruction", instruction.trim())
            put("icon_name", iconName.trim().ifEmpty { "bolt" })
            put("created_at", System.currentTimeMillis())
        }
        val id = writableDatabase.insert("macros", null, cv)
        return mapOf("ok" to (id > 0), "id" to id, "title" to title)
    }

    @Synchronized
    fun listMacros(): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery("SELECT * FROM macros ORDER BY id ASC", null).use { c ->
            while (c.moveToNext()) {
                out.add(
                    mapOf(
                        "id" to c.getLong(c.getColumnIndexOrThrow("id")),
                        "title" to c.getString(c.getColumnIndexOrThrow("title")),
                        "instruction" to c.getString(c.getColumnIndexOrThrow("instruction")),
                        "iconName" to c.getString(c.getColumnIndexOrThrow("icon_name"))
                    )
                )
            }
        }
        return out
    }

    @Synchronized
    fun deleteMacro(id: Long): Boolean {
        return writableDatabase.delete("macros", "id = ?", arrayOf(id.toString())) > 0
    }
}
