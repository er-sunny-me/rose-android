package com.gema.gema_agent

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationCompat

class ReminderReceiver : BroadcastReceiver() {

    companion object {
        const val ACTION_TRIGGER_REMINDER = "com.gema.gema_agent.TRIGGER_REMINDER"
        const val CHANNEL_ID = "gema_reminders_channel"
        private const val REQ_ALARM_BASE = 7100
        private const val REQ_SHOW_ALARM = 7101

        @Volatile
        var onReminderTriggered: ((Map<String, Any?>) -> Unit)? = null

        fun scheduleNextAlarm(context: Context) {
            val appCtx = context.applicationContext
            val db = GemaMemoryDb.getInstance(appCtx)
            val jobs = db.listCronJobs(includeDisabled = false)
            val am = appCtx.getSystemService(Context.ALARM_SERVICE) as AlarmManager

            val intent = Intent(appCtx, ReminderReceiver::class.java).apply {
                action = ACTION_TRIGGER_REMINDER
            }
            val pending = PendingIntent.getBroadcast(
                appCtx,
                REQ_ALARM_BASE,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            val nextJob = jobs.firstOrNull()
            if (nextJob == null) {
                am.cancel(pending)
                return
            }

            val triggerAt = (nextJob["nextRunAt"] as? Long) ?: return
            val canExact = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                am.canScheduleExactAlarms()
            } else true

            try {
                if (canExact) {
                    am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pending)
                } else {
                    val showIntent = PendingIntent.getActivity(
                        appCtx,
                        REQ_SHOW_ALARM,
                        Intent(appCtx, MainActivity::class.java),
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    )
                    am.setAlarmClock(AlarmManager.AlarmClockInfo(triggerAt, showIntent), pending)
                }
            } catch (_: Throwable) {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pending)
            }
        }

        fun processDueJobs(context: Context): List<Map<String, Any?>> {
            val appCtx = context.applicationContext
            val db = GemaMemoryDb.getInstance(appCtx)
            val due = db.pollDueJobs()
            if (due.isEmpty()) return emptyList()

            // Always turn screen ON first when a scheduled reminder or cron job fires
            ScreenWakeHelper.wakeScreen(appCtx, 20000L)

            val needsUnlock = due.any {
                (it["autoExecute"] == true) ||
                    ((it["actionType"]?.toString()?.lowercase() ?: "agent") != "agent")
            }

            ScreenWakeHelper.ensureScreenReady(appCtx, requireUnlock = needsUnlock) { _, unlocked, _ ->
                val controller = DeviceController(appCtx)
                for (job in due) {
                    val autoExec = job["autoExecute"] == true
                    val actionType = job["actionType"]?.toString()?.lowercase() ?: "agent"
                    val actionTarget = job["actionTarget"]?.toString() ?: ""
                    val title = job["title"]?.toString() ?: ""
                    val instruction = job["instruction"]?.toString() ?: ""

                    var directHandled = false
                    var queuedForUnlock = false

                    if (autoExec || actionType != "agent") {
                        if (unlocked) {
                            directHandled = tryDirectExecution(
                                controller,
                                actionType,
                                actionTarget,
                                title,
                                instruction
                            )
                        } else {
                            // Locked with PIN/Biometric: queue until unlocked + show unlock prompt
                            PendingUnlockQueue.enqueue(
                                context = appCtx,
                                title = title,
                                instruction = instruction,
                                actionType = actionType,
                                actionTarget = actionTarget,
                                autoExecute = autoExec
                            )
                            queuedForUnlock = true
                        }
                    }

                    showReminderNotification(appCtx, job, directHandled, queuedForUnlock)

                    val listener = onReminderTriggered
                    if (listener != null) {
                        val copy = HashMap<String, Any?>(job)
                        copy["directHandled"] = directHandled
                        copy["queuedForUnlock"] = queuedForUnlock
                        listener.invoke(copy)
                    } else if (autoExec && !directHandled && unlocked && Settings.canDrawOverlays(appCtx)) {
                        val launch = Intent(appCtx, MainActivity::class.java).apply {
                            action = MainActivity.ACTION_ASSIST_WAKE
                            putExtra(MainActivity.EXTRA_ASSIST_WAKE, true)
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
                scheduleNextAlarm(appCtx)
            }
            return due
        }

        private fun controllerContext(controller: DeviceController): Context = controller.appContext

        fun tryDirectExecution(
            controller: DeviceController,
            actionType: String,
            actionTarget: String,
            title: String,
            instruction: String
        ): Boolean {
            when (actionType) {
                "open_app" -> {
                    if (actionTarget.isNotBlank()) {
                        if (controller.openApp(actionTarget)["ok"] == true) return true
                        return PrivilegedController(controllerContext(controller), controller)
                            .launchAppPrivileged(actionTarget)["ok"] == true
                    }
                }
                "toggle_wifi" -> {
                    val on = actionTarget.lowercase() in listOf("on", "true", "1", "enable")
                    return PrivilegedController(controllerContext(controller), controller).toggleWifi(on)["ok"] == true
                }
                "toggle_mobile_data" -> {
                    val on = actionTarget.lowercase() in listOf("on", "true", "1", "enable")
                    return PrivilegedController(controllerContext(controller), controller).toggleMobileData(on)["ok"] == true
                }
                "toggle_bluetooth" -> {
                    val on = actionTarget.lowercase() in listOf("on", "true", "1", "enable")
                    return PrivilegedController(controllerContext(controller), controller).toggleBluetooth(on)["ok"] == true
                }
                "force_stop_app" -> {
                    if (actionTarget.isNotBlank()) {
                        return PrivilegedController(controllerContext(controller), controller).forceStopApp(actionTarget)["ok"] == true
                    }
                }
                "open_url" -> {
                    if (actionTarget.isNotBlank()) {
                        return controller.openUrl(actionTarget)["ok"] == true
                    }
                }
                "set_flashlight" -> {
                    val on = actionTarget.lowercase() in listOf("on", "true", "1", "enable")
                    return controller.setFlashlight(on)["ok"] == true
                }
                "set_ringer" -> {
                    if (actionTarget.isNotBlank()) {
                        return controller.setRingerMode(actionTarget)["ok"] == true
                    }
                }
                "media_control" -> {
                    if (actionTarget.isNotBlank()) {
                        return controller.mediaControl(actionTarget)["ok"] == true
                    }
                }
            }

            val combined = "$title $instruction".lowercase()
            val wantsOpen = listOf("open", "launch", "kholo", "kholna", "chalao", "start").any { it in combined }
            if (wantsOpen) {
                val apps = controller.listInstalledApps(null)
                val matched = apps
                    .filter {
                        val n = (it["name"] ?: "").trim().lowercase()
                        n.length >= 3 && combined.contains(n)
                    }
                    .maxByOrNull { (it["name"] ?: "").length }
                if (matched != null) {
                    val pkg = matched["packageName"] ?: return false
                    return controller.openApp(pkg)["ok"] == true
                }
            }
            return false
        }

        private fun showReminderNotification(
            context: Context,
            job: Map<String, Any?>,
            directHandled: Boolean,
            queuedForUnlock: Boolean
        ) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "Rose Reminders & Cron Jobs",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Scheduled reminders and automated agent cron tasks"
                    enableVibration(true)
                }
                nm.createNotificationChannel(channel)
            }

            val id = ((job["id"] as? Long) ?: System.currentTimeMillis()).toInt()
            val title = job["title"]?.toString() ?: "Rose Reminder"
            val instruction = job["instruction"]?.toString() ?: ""
            val body = when {
                directHandled -> "$instruction (Executed)"
                queuedForUnlock -> "Unlock phone to run: $instruction"
                else -> instruction
            }

            val targetIntent = if (queuedForUnlock) {
                Intent(context, WakeUnlockActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                }
            } else {
                Intent(context, MainActivity::class.java).apply {
                    action = MainActivity.ACTION_ASSIST_WAKE
                    putExtra(MainActivity.EXTRA_ASSIST_WAKE, true)
                    addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP
                    )
                }
            }
            val pi = PendingIntent.getActivity(
                context,
                id,
                targetIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            val builder = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setAutoCancel(true)
                .setContentIntent(pi)

            if (queuedForUnlock) {
                builder.setFullScreenIntent(pi, true)
            }

            nm.notify(5000 + (id and 0x0FFF), builder.build())
        }
    }

    override fun onReceive(context: Context, intent: Intent?) {
        when (intent?.action) {
            Intent.ACTION_BOOT_COMPLETED -> scheduleNextAlarm(context)
            Intent.ACTION_USER_PRESENT -> PendingUnlockQueue.flushAndExecute(context)
            else -> processDueJobs(context)
        }
    }
}
