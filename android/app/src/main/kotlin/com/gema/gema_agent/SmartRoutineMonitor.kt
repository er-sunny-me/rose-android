package com.gema.gema_agent

import android.app.usage.UsageStatsManager
import android.bluetooth.BluetoothDevice
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.BatteryManager
import android.os.Build
import java.util.Calendar

class SmartRoutineMonitor(private val context: Context) {

    companion object {
        @Volatile
        var onRoutineTriggered: ((Map<String, Any?>) -> Unit)? = null

        fun getTodayAppUsageStats(context: Context, limit: Int = 12): List<Map<String, Any?>> {
            val usm = context.getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
                ?: return emptyList()
            val cal = Calendar.getInstance().apply {
                set(Calendar.HOUR_OF_DAY, 0)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            val start = cal.timeInMillis
            val end = System.currentTimeMillis()
            val stats = try {
                usm.queryUsageStats(UsageStatsManager.INTERVAL_DAILY, start, end) ?: emptyList()
            } catch (_: Throwable) {
                emptyList()
            }
            val pm = context.packageManager
            val merged = HashMap<String, Long>()
            for (u in stats) {
                if (u.totalTimeInForeground <= 60_000L) continue
                val prev = merged[u.packageName] ?: 0L
                merged[u.packageName] = prev + u.totalTimeInForeground
            }
            return merged.entries
                .sortedByDescending { it.value }
                .take(limit)
                .map { (pkg, ms) ->
                    val label = try {
                        val ai = pm.getApplicationInfo(pkg, 0)
                        pm.getApplicationLabel(ai).toString()
                    } catch (_: Throwable) {
                        pkg
                    }
                    mapOf(
                        "packageName" to pkg,
                        "appName" to label,
                        "minutesToday" to (ms / 60_000L)
                    )
                }
        }
    }

    private var registered = false
    private var lastWifiState: Boolean? = null
    private var wifiCallback: ConnectivityManager.NetworkCallback? = null

    private val eventReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent?) {
            when (intent?.action) {
                Intent.ACTION_BATTERY_CHANGED -> {
                    val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
                    val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, 100).coerceAtLeast(1)
                    val pct = (level * 100) / scale
                    val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
                    val charging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
                        status == BatteryManager.BATTERY_STATUS_FULL
                    if (!charging && pct in 1..40) {
                        evaluateTrigger("battery_low") { param ->
                            val threshold = param.toIntOrNull() ?: 20
                            pct <= threshold
                        }
                    }
                }
                Intent.ACTION_POWER_CONNECTED -> {
                    evaluateTrigger("charging_connected") { true }
                }
                BluetoothDevice.ACTION_ACL_CONNECTED -> {
                    val devName = try {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra<BluetoothDevice>(BluetoothDevice.EXTRA_DEVICE)?.name ?: ""
                    } catch (_: Throwable) {
                        ""
                    }
                    evaluateTrigger("bluetooth_connected") { param ->
                        param.isBlank() || devName.contains(param, ignoreCase = true)
                    }
                }
            }
        }
    }

    fun start() {
        if (registered) return
        registered = true
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_BATTERY_CHANGED)
            addAction(Intent.ACTION_POWER_CONNECTED)
            addAction(BluetoothDevice.ACTION_ACL_CONNECTED)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(eventReceiver, filter, Context.RECEIVER_EXPORTED)
            } else {
                context.registerReceiver(eventReceiver, filter)
            }
        } catch (_: Throwable) {
        }

        try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val req = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .build()
            val cb = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    if (lastWifiState == false) {
                        evaluateTrigger("wifi_connected") { true }
                    }
                    lastWifiState = true
                }

                override fun onLost(network: Network) {
                    if (lastWifiState == true) {
                        evaluateTrigger("wifi_disconnected") { true }
                    }
                    lastWifiState = false
                }
            }
            cm.registerNetworkCallback(req, cb)
            wifiCallback = cb
        } catch (_: Throwable) {
        }
    }

    fun stop() {
        if (!registered) return
        registered = false
        try {
            context.unregisterReceiver(eventReceiver)
        } catch (_: Throwable) {
        }
        try {
            wifiCallback?.let {
                val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                cm.unregisterNetworkCallback(it)
            }
        } catch (_: Throwable) {
        }
        wifiCallback = null
    }

    fun checkUsageLimits() {
        val db = GemaMemoryDb.getInstance(context)
        val routines = db.listRoutines(includeDisabled = false)
            .filter { it["triggerType"] == "app_usage_limit" }
        if (routines.isEmpty()) return

        val usage = getTodayAppUsageStats(context, limit = 30)
        if (usage.isEmpty()) return

        val now = System.currentTimeMillis()
        for (r in routines) {
            val id = (r["id"] as? Number)?.toLong() ?: continue
            val cooldownMs = ((r["cooldownSec"] as? Number)?.toLong() ?: 1800L) * 1000L
            val lastAt = (r["lastTriggeredAt"] as? Number)?.toLong() ?: 0L
            if (now - lastAt < cooldownMs) continue

            val param = r["triggerParam"]?.toString() ?: ""
            val parts = param.split(":")
            val targetApp = parts.getOrNull(0)?.trim()?.lowercase() ?: ""
            val maxMinutes = parts.getOrNull(1)?.trim()?.toLongOrNull() ?: 30L
            if (targetApp.isEmpty()) continue

            val match = usage.firstOrNull { u ->
                val pkg = u["packageName"]?.toString()?.lowercase() ?: ""
                val app = u["appName"]?.toString()?.lowercase() ?: ""
                (pkg.contains(targetApp) || app.contains(targetApp)) &&
                    ((u["minutesToday"] as? Number)?.toLong() ?: 0L) >= maxMinutes
            }
            if (match != null) {
                db.markRoutineTriggered(id, now)
                onRoutineTriggered?.invoke(
                    HashMap<String, Any?>(r).apply {
                        put("matchedApp", match["appName"])
                        put("minutesToday", match["minutesToday"])
                    }
                )
            }
        }
    }

    private fun evaluateTrigger(type: String, predicate: (String) -> Boolean) {
        val db = GemaMemoryDb.getInstance(context)
        val now = System.currentTimeMillis()
        val routines = db.listRoutines(includeDisabled = false)
            .filter { it["triggerType"] == type }
        for (r in routines) {
            val id = (r["id"] as? Number)?.toLong() ?: continue
            val cooldownMs = ((r["cooldownSec"] as? Number)?.toLong() ?: 1800L) * 1000L
            val lastAt = (r["lastTriggeredAt"] as? Number)?.toLong() ?: 0L
            if (now - lastAt < cooldownMs) continue

            val param = r["triggerParam"]?.toString() ?: ""
            if (predicate(param)) {
                db.markRoutineTriggered(id, now)
                onRoutineTriggered?.invoke(r)
            }
        }
    }
}
