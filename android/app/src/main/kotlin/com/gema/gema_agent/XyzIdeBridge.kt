package com.gema.gema_agent

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/**
 * Bridge to Xyz.IDE (Mobile Code, package com.xyzide) through its
 * Termux RUN_COMMAND API.
 *
 * Rose sends an intent to Xyz.IDE's exported RunCommandService; the
 * command runs inside Xyz.IDE's Linux environment (Termux prefix, or
 * the Ubuntu PRoot when the script wraps itself in proot-distro).
 * Background mode returns stdout/stderr/exit code through a
 * PendingIntent broadcast; terminal mode opens a visible session.
 *
 * Two one-time gates on the phone, both surfaced as clear errors:
 *  1. Runtime permission com.xyzide.permission.RUN_COMMAND (dangerous,
 *     user taps Allow once).
 *  2. `allow-external-apps=true` in Xyz.IDE's termux.properties.
 *     Without it the service silently refuses, which looks exactly
 *     like a timeout from here — the timeout error says so.
 */
object XyzIdeBridge {

    const val XYZ_PACKAGE = "com.xyzide"
    const val PERMISSION_RUN_COMMAND = "com.xyzide.permission.RUN_COMMAND"

    private const val ACTION_RUN_COMMAND = "com.xyzide.RUN_COMMAND"
    private const val RUN_COMMAND_SERVICE = "com.xyzide.app.RunCommandService"

    // Termux RUN_COMMAND extras (TermuxConstants in Xyz.IDE).
    private const val EXTRA_COMMAND_PATH = "com.xyzide.RUN_COMMAND_PATH"
    private const val EXTRA_ARGUMENTS = "com.xyzide.RUN_COMMAND_ARGUMENTS"
    private const val EXTRA_WORKDIR = "com.xyzide.RUN_COMMAND_WORKDIR"
    private const val EXTRA_BACKGROUND = "com.xyzide.RUN_COMMAND_BACKGROUND"
    private const val EXTRA_SESSION_ACTION = "com.xyzide.RUN_COMMAND_SESSION_ACTION"
    private const val EXTRA_PENDING_INTENT = "com.xyzide.RUN_COMMAND_PENDING_INTENT"
    private const val EXTRA_COMMAND_LABEL = "com.xyzide.RUN_COMMAND_COMMAND_LABEL"

    /** Bash inside Xyz.IDE's Termux prefix. */
    const val BASH_PATH = "/data/data/com.xyzide/files/usr/bin/bash"
    const val HOME_PATH = "/data/data/com.xyzide/files/home"

    // Session action: switch to a new session and open the activity.
    private const val SESSION_ACTION_NEW_AND_OPEN = 0

    private val mainHandler = Handler(Looper.getMainLooper())
    private val pending = ConcurrentHashMap<String, BroadcastReceiver>()

    fun isInstalled(context: Context): Boolean = try {
        context.packageManager.getPackageInfo(XYZ_PACKAGE, 0)
        true
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    fun hasPermission(context: Context): Boolean =
        ContextCompat.checkSelfPermission(context, PERMISSION_RUN_COMMAND) ==
            PackageManager.PERMISSION_GRANTED

    fun status(context: Context): Map<String, Any?> = mapOf(
        "ok" to true,
        "installed" to isInstalled(context),
        "permissionGranted" to hasPermission(context),
        "package" to XYZ_PACKAGE
    )

    private fun notInstalledError(): Map<String, Any?> = mapOf(
        "ok" to false,
        "errorCode" to "xyz_not_installed",
        "error" to "Xyz.IDE (Mobile Code) phone par installed nahi hai. " +
            "Pehle Xyz.IDE install karo, phir coding chalegi."
    )

    private fun noPermissionError(): Map<String, Any?> = mapOf(
        "ok" to false,
        "errorCode" to "xyz_permission_denied",
        "error" to "Rose ko Xyz.IDE me command chalane ki permission nahi mili. " +
            "Settings > Xyz.IDE Coding me jaakar 'Permission do' dabao aur Allow karo."
    )

    /**
     * Run [script] with Xyz.IDE's bash in the background and deliver
     * stdout/stderr/exitCode to [callback] on the main thread.
     * [timeoutMs] covers the whole run; on timeout the callback gets
     * an error that names the likely cause (allow-external-apps off).
     */
    fun runBackground(
        activity: Activity,
        script: String,
        workdir: String?,
        timeoutMs: Long,
        label: String,
        callback: (Map<String, Any?>) -> Unit
    ) {
        if (!isInstalled(activity)) return callback(notInstalledError())
        if (!hasPermission(activity)) return callback(noPermissionError())

        val token = UUID.randomUUID().toString()
        val resultAction = "com.gema.gema_agent.XYZ_RESULT.$token"

        val appContext = activity.applicationContext
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (pending.remove(token) == null) return
                try {
                    appContext.unregisterReceiver(this)
                } catch (_: Exception) {
                }
                val bundle = intent.getBundleExtra("result")
                if (bundle == null) {
                    callback(
                        mapOf(
                            "ok" to false,
                            "errorCode" to "xyz_empty_result",
                            "error" to "Xyz.IDE se khaali result aaya. " +
                                "Xyz.IDE khol kar dekho, phir dobara try karo."
                        )
                    )
                    return
                }
                val err = bundle.getInt("err", 0)
                val errmsg = bundle.getString("errmsg") ?: ""
                val exitCode = bundle.getInt("exitCode", -1)
                callback(
                    mapOf(
                        "ok" to (err == 0),
                        "exitCode" to exitCode,
                        "stdout" to (bundle.getString("stdout") ?: ""),
                        "stderr" to (bundle.getString("stderr") ?: ""),
                        "stdoutOriginalLength" to
                            bundle.getInt("stdout_original_length", -1),
                        "stderrOriginalLength" to
                            bundle.getInt("stderr_original_length", -1),
                        "err" to err,
                        "error" to if (err == 0) null else errmsg.ifEmpty {
                            "Xyz.IDE command fail hua (err=$err)."
                        }
                    )
                )
            }
        }
        pending[token] = receiver
        val filter = IntentFilter(resultAction)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            appContext.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            appContext.registerReceiver(receiver, filter)
        }

        val resultIntent = Intent(resultAction).setPackage(activity.packageName)
        val pendingIntent = PendingIntent.getBroadcast(
            activity,
            token.hashCode(),
            resultIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        )

        val intent = Intent(ACTION_RUN_COMMAND).apply {
            component = ComponentName(XYZ_PACKAGE, RUN_COMMAND_SERVICE)
            putExtra(EXTRA_COMMAND_PATH, BASH_PATH)
            putExtra(EXTRA_ARGUMENTS, arrayOf("-lc", script))
            if (!workdir.isNullOrBlank()) putExtra(EXTRA_WORKDIR, workdir)
            putExtra(EXTRA_BACKGROUND, true)
            putExtra(EXTRA_COMMAND_LABEL, label)
            putExtra(EXTRA_PENDING_INTENT, pendingIntent)
        }

        try {
            activity.startService(intent)
        } catch (e: SecurityException) {
            pending.remove(token)
            try { appContext.unregisterReceiver(receiver) } catch (_: Exception) {}
            callback(noPermissionError())
            return
        } catch (e: Exception) {
            pending.remove(token)
            try { appContext.unregisterReceiver(receiver) } catch (_: Exception) {}
            callback(
                mapOf(
                    "ok" to false,
                    "errorCode" to "xyz_start_failed",
                    "error" to "Xyz.IDE ko command bhejna fail hua: ${e.message}"
                )
            )
            return
        }

        mainHandler.postDelayed({
            if (pending.remove(token) != null) {
                try {
                    appContext.unregisterReceiver(receiver)
                } catch (_: Exception) {
                }
                callback(
                    mapOf(
                        "ok" to false,
                        "errorCode" to "xyz_timeout",
                        "timedOut" to true,
                        "error" to "Xyz.IDE se ${timeoutMs / 1000}s me jawab nahi aaya. " +
                            "Sabse aam wajah: Xyz.IDE me allow-external-apps ON nahi hai " +
                            "(Settings > Xyz.IDE Coding me guide hai), ya command bahut lamba chal raha hai."
                    )
                )
            }
        }, timeoutMs)
    }

    /** Open a visible terminal session in Xyz.IDE running [script]. */
    fun openTerminal(
        activity: Activity,
        script: String,
        workdir: String?,
        label: String
    ): Map<String, Any?> {
        if (!isInstalled(activity)) return notInstalledError()
        if (!hasPermission(activity)) return noPermissionError()
        val intent = Intent(ACTION_RUN_COMMAND).apply {
            component = ComponentName(XYZ_PACKAGE, RUN_COMMAND_SERVICE)
            putExtra(EXTRA_COMMAND_PATH, BASH_PATH)
            putExtra(EXTRA_ARGUMENTS, arrayOf("-lc", script))
            if (!workdir.isNullOrBlank()) putExtra(EXTRA_WORKDIR, workdir)
            putExtra(EXTRA_BACKGROUND, false)
            putExtra(EXTRA_SESSION_ACTION, SESSION_ACTION_NEW_AND_OPEN)
            putExtra(EXTRA_COMMAND_LABEL, label)
        }
        return try {
            activity.startService(intent)
            mapOf(
                "ok" to true,
                "note" to "Xyz.IDE terminal khul raha hai. Agar screen par na aaye to " +
                    "allow-external-apps check karo (Settings > Xyz.IDE Coding)."
            )
        } catch (e: SecurityException) {
            noPermissionError()
        } catch (e: Exception) {
            mapOf(
                "ok" to false,
                "errorCode" to "xyz_start_failed",
                "error" to "Xyz.IDE terminal kholna fail hua: ${e.message}"
            )
        }
    }
}
