package com.gema.gema_agent

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * Capped, short-lived local notification history for the Morning Brief.
 *
 * Privacy rules:
 * - Recording only happens while the user keeps it enabled in Settings
 *   (synced from Dart via [setEnabled]); turning it off also clears it.
 * - Entries auto-expire after 24 hours and the store is capped.
 * - OTP/PIN values and long digit runs are masked before anything is
 *   written to disk, and title/text are truncated.
 * - Everything stays in app-private SharedPreferences on this phone.
 */
object NotificationHistoryStore {
    private const val PREFS = "rose_notification_history"
    private const val KEY_ENTRIES = "entries_json"
    private const val KEY_ENABLED = "history_enabled"
    private const val MAX_ENTRIES = 200
    private const val MAX_AGE_MS = 24L * 60L * 60L * 1000L
    private const val MAX_TEXT_LEN = 240

    private val otpPattern = Regex(
        "(?i)\\b(otp|one[- ]time|verification code|upi pin|pin is|code is)\\b(\\D{0,24})(\\d{4,8})\\b"
    )
    private val longDigitsPattern = Regex("\\b(?:\\d[ -]?){12,18}\\d\\b")

    private fun mask(text: String): String {
        var cleaned = otpPattern.replace(text) { m ->
            "${m.groupValues[1]}${m.groupValues[2]}[REDACTED]"
        }
        cleaned = longDigitsPattern.replace(cleaned, "[REDACTED_CARD]")
        return cleaned.take(MAX_TEXT_LEN)
    }

    fun setEnabled(context: Context, enabled: Boolean) {
        val prefs = context.applicationContext
            .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val editor = prefs.edit().putBoolean(KEY_ENABLED, enabled)
        if (!enabled) editor.remove(KEY_ENTRIES)
        editor.apply()
    }

    fun isEnabled(context: Context): Boolean {
        return context.applicationContext
            .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getBoolean(KEY_ENABLED, true)
    }

    fun record(context: Context, notif: Map<String, Any?>) {
        try {
            if (!isEnabled(context)) return
            val prefs = context.applicationContext
                .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val now = System.currentTimeMillis()
            val entries = prune(readArray(prefs.getString(KEY_ENTRIES, null)), now)

            val entry = JSONObject().apply {
                put("key", notif["key"]?.toString() ?: "")
                put("packageName", notif["packageName"]?.toString() ?: "")
                put("appName", notif["appName"]?.toString() ?: "")
                put("title", mask(notif["title"]?.toString() ?: ""))
                put("text", mask(notif["text"]?.toString() ?: ""))
                put("canReply", notif["canReply"] == true)
                put(
                    "postTime",
                    (notif["postTime"] as? Number)?.toLong() ?: now
                )
            }
            entries.put(entry)

            val capped = JSONArray()
            val start = maxOf(0, entries.length() - MAX_ENTRIES)
            for (i in start until entries.length()) {
                capped.put(entries.getJSONObject(i))
            }
            prefs.edit().putString(KEY_ENTRIES, capped.toString()).apply()
        } catch (_: Throwable) {
            // History is best-effort; never break notification handling.
        }
    }

    fun recent(context: Context, limit: Int = 100): List<Map<String, Any?>> {
        return try {
            val prefs = context.applicationContext
                .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val now = System.currentTimeMillis()
            val entries = prune(readArray(prefs.getString(KEY_ENTRIES, null)), now)
            prefs.edit().putString(KEY_ENTRIES, entries.toString()).apply()

            val out = mutableListOf<Map<String, Any?>>()
            val start = maxOf(0, entries.length() - limit.coerceIn(1, MAX_ENTRIES))
            for (i in entries.length() - 1 downTo start) {
                val e = entries.getJSONObject(i)
                out.add(
                    mapOf(
                        "key" to e.optString("key"),
                        "packageName" to e.optString("packageName"),
                        "appName" to e.optString("appName"),
                        "title" to e.optString("title"),
                        "text" to e.optString("text"),
                        "canReply" to e.optBoolean("canReply"),
                        "postTime" to e.optLong("postTime"),
                        "ongoing" to false,
                        "fromHistory" to true
                    )
                )
            }
            out
        } catch (_: Throwable) {
            emptyList()
        }
    }

    fun clear(context: Context) {
        context.applicationContext
            .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_ENTRIES)
            .apply()
    }

    private fun readArray(raw: String?): JSONArray {
        if (raw.isNullOrBlank()) return JSONArray()
        return try {
            JSONArray(raw)
        } catch (_: Throwable) {
            JSONArray()
        }
    }

    private fun prune(entries: JSONArray, now: Long): JSONArray {
        val kept = JSONArray()
        for (i in 0 until entries.length()) {
            val e = entries.optJSONObject(i) ?: continue
            val postTime = e.optLong("postTime", 0L)
            if (postTime > 0 && now - postTime <= MAX_AGE_MS) {
                kept.put(e)
            }
        }
        return kept
    }
}
