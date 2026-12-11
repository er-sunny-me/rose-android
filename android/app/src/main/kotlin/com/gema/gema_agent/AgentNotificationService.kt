package com.gema.gema_agent

import android.app.Notification
import android.app.RemoteInput
import android.content.Intent
import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

class AgentNotificationService : NotificationListenerService() {

    companion object {
        @Volatile
        var instance: AgentNotificationService? = null
            private set

        @Volatile
        var onNotificationPostedCallback: ((Map<String, Any?>) -> Unit)? = null

        private val recentSignatures = LinkedHashMap<String, Long>()

        fun isConnected(): Boolean = instance != null
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
    }

    override fun onListenerDisconnected() {
        instance = null
        super.onListenerDisconnected()
    }

    override fun onDestroy() {
        instance = null
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        super.onNotificationPosted(sbn)
        if (sbn == null) return
        val pkg = sbn.packageName ?: return
        if (pkg == packageName || pkg == "android" || pkg == "com.android.systemui") return
        val notif = sbn.notification ?: return
        if (sbn.isOngoing || (notif.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return

        val extras = notif.extras
        val title = extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim() ?: ""
        val text = extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim() ?: ""
        val bigText = extras?.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim() ?: ""
        val body = if (bigText.isNotEmpty()) bigText else text
        if (title.isEmpty() && body.isEmpty()) return

        val sig = "${sbn.key}|$title|$body"
        val now = System.currentTimeMillis()
        synchronized(recentSignatures) {
            val prev = recentSignatures[sig]
            if (prev != null && now - prev < 45_000L) return
            recentSignatures[sig] = now
            if (recentSignatures.size > 80) {
                val oldestKey = recentSignatures.entries.minByOrNull { it.value }?.key
                if (oldestKey != null) recentSignatures.remove(oldestKey)
            }
        }

        val appName = try {
            val ai = packageManager.getApplicationInfo(pkg, 0)
            packageManager.getApplicationLabel(ai).toString()
        } catch (_: Throwable) {
            pkg
        }
        val canReply = findReplyAction(notif) != null

        val payload = mapOf(
            "key" to sbn.key,
            "packageName" to pkg,
            "appName" to appName,
            "title" to title,
            "text" to body,
            "canReply" to canReply,
            "postTime" to sbn.postTime
        )
        // Morning Brief history: capped, 24h expiry, OTP-masked, and only
        // while the user keeps it enabled in Settings.
        NotificationHistoryStore.record(this, payload)
        onNotificationPostedCallback?.invoke(payload)
    }

    fun getActiveNotificationsSummary(limit: Int = 20): List<Map<String, Any?>> {
        val list = mutableListOf<Map<String, Any?>>()
        val active: Array<StatusBarNotification> = try {
            activeNotifications ?: emptyArray()
        } catch (_: Throwable) {
            emptyArray()
        }

        val pm = packageManager
        for (sbn in active.take(limit)) {
            val extras = sbn.notification.extras
            val title = extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString()
            val text = extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString()
            val bigText = extras?.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()
            val appName = try {
                val ai = pm.getApplicationInfo(sbn.packageName, 0)
                pm.getApplicationLabel(ai).toString()
            } catch (_: Throwable) {
                sbn.packageName
            }

            val hasReply = findReplyAction(sbn.notification) != null
            list.add(
                mapOf(
                    "key" to sbn.key,
                    "packageName" to sbn.packageName,
                    "appName" to appName,
                    "title" to title,
                    "text" to (bigText ?: text),
                    "postTime" to sbn.postTime,
                    "canReply" to hasReply,
                    "ongoing" to sbn.isOngoing
                )
            )
        }
        return list
    }

    fun replyToNotification(key: String, replyText: String): Boolean {
        val sbn = activeNotifications?.firstOrNull { it.key == key } ?: return false
        val pair = findReplyAction(sbn.notification) ?: return false
        val (action, remoteInput) = pair
        val intent = Intent()
        val bundle = Bundle().apply {
            putCharSequence(remoteInput.resultKey, replyText)
        }
        RemoteInput.addResultsToIntent(arrayOf(remoteInput), intent, bundle)
        return try {
            action.actionIntent.send(this, 0, intent)
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun dismissNotification(key: String): Boolean {
        return try {
            cancelNotification(key)
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun openNotification(key: String): Boolean {
        val sbn = activeNotifications?.firstOrNull { it.key == key } ?: return false
        val pi = sbn.notification.contentIntent ?: return false
        return try {
            pi.send()
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun findReplyAction(notification: Notification): Pair<Notification.Action, RemoteInput>? {
        val actions = notification.actions ?: return null
        for (action in actions) {
            val inputs = action.remoteInputs ?: continue
            if (inputs.isNotEmpty()) {
                return Pair(action, inputs[0])
            }
        }
        return null
    }
}
