package com.gema.gema_agent

import android.content.Context
import android.content.Intent
import org.json.JSONArray
import org.json.JSONObject

object PendingUnlockQueue {
    private const val PREFS = "gema_pending_unlock_queue"
    private const val KEY_ITEMS = "items"
    private const val KEY_SILENT_UNLOCK = "silent_unlock_mercury"

    @Volatile
    var onSilentCronReady: ((title: String, instruction: String) -> Unit)? = null

    fun setSilentUnlockEnabled(context: Context, enabled: Boolean) {
        context.applicationContext
            .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_SILENT_UNLOCK, enabled)
            .apply()
    }

    fun isSilentUnlockEnabled(context: Context): Boolean {
        return context.applicationContext
            .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getBoolean(KEY_SILENT_UNLOCK, true)
    }

    @Synchronized
    fun enqueue(
        context: Context,
        title: String,
        instruction: String,
        actionType: String,
        actionTarget: String,
        autoExecute: Boolean
    ) {
        val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val arr = try {
            JSONArray(prefs.getString(KEY_ITEMS, "[]") ?: "[]")
        } catch (_: Throwable) {
            JSONArray()
        }
        val obj = JSONObject().apply {
            put("title", title)
            put("instruction", instruction)
            put("actionType", actionType)
            put("actionTarget", actionTarget)
            put("autoExecute", autoExecute)
            put("queuedAt", System.currentTimeMillis())
        }
        arr.put(obj)
        prefs.edit().putString(KEY_ITEMS, arr.toString()).apply()
    }

    @Synchronized
    fun hasPending(context: Context): Boolean {
        val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_ITEMS, "[]") ?: "[]"
        return raw.length > 2
    }

    @Synchronized
    fun flushAndExecute(context: Context): Int {
        val appCtx = context.applicationContext
        val prefs = appCtx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val arr = try {
            JSONArray(prefs.getString(KEY_ITEMS, "[]") ?: "[]")
        } catch (_: Throwable) {
            JSONArray()
        }
        if (arr.length() == 0) return 0
        prefs.edit().remove(KEY_ITEMS).apply()

        val now = System.currentTimeMillis()
        val controller = DeviceController(appCtx)
        var executed = 0

        for (i in 0 until arr.length()) {
            val item = arr.optJSONObject(i) ?: continue
            val queuedAt = item.optLong("queuedAt", now)
            // Ignore stale entries older than 30 minutes
            if (now - queuedAt > 30 * 60_000L) continue

            val title = item.optString("title", "Reminder")
            val instruction = item.optString("instruction", "")
            val actionType = item.optString("actionType", "agent")
            val actionTarget = item.optString("actionTarget", "")
            val autoExec = item.optBoolean("autoExecute", false)

            val handled = ReminderReceiver.tryDirectExecution(
                controller = controller,
                actionType = actionType,
                actionTarget = actionTarget,
                title = title,
                instruction = instruction
            )

            if (!handled && autoExec) {
                val useSilent = isSilentUnlockEnabled(appCtx)
                val silentCb = onSilentCronReady
                if (useSilent && silentCb != null) {
                    silentCb.invoke(title, instruction)
                } else {
                    val launch = Intent(appCtx, MainActivity::class.java).apply {
                        action = if (useSilent) {
                            MainActivity.ACTION_SILENT_CRON
                        } else {
                            MainActivity.ACTION_ASSIST_WAKE
                        }
                        putExtra(MainActivity.EXTRA_ASSIST_WAKE, !useSilent)
                        putExtra(MainActivity.EXTRA_SILENT_CRON, useSilent)
                        putExtra(
                            MainActivity.EXTRA_CRON_PROMPT,
                            "[SCHEDULED CRON TRIGGERED: $title] Execute this task now: $instruction"
                        )
                        addFlags(
                            Intent.FLAG_ACTIVITY_NEW_TASK or
                                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                                Intent.FLAG_ACTIVITY_CLEAR_TOP
                        )
                    }
                    try {
                        appCtx.startActivity(launch)
                    } catch (_: Throwable) {
                    }
                }
            }
            executed++
        }
        return executed
    }
}
