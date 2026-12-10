package com.gema.gema_agent

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Base64
import java.io.ByteArrayOutputStream

class PrivilegedController(
    private val context: Context,
    private val deviceController: DeviceController
) {
    private val adb = LocalAdbClient(context.applicationContext)

    fun getStatus(): Map<String, Any?> {
        val portOpen = adb.isAvailable()
        return if (portOpen) {
            val test = adb.runShell("id -u", timeoutMs = 2500, allowAuthPrompt = false)
            val ok = test["ok"] == true && (test["output"]?.toString()?.contains("2000") == true || test["output"]?.toString()?.contains("0") == true)
            mapOf("portOpen" to true, "authorized" to ok, "detail" to test["output"], "error" to test["error"])
        } else {
            mapOf("portOpen" to false, "authorized" to false)
        }
    }

    fun connectAndAuthorize(): Map<String, Any?> {
        val res = adb.testConnection(timeoutMs = 30000, allowAuthPrompt = true)
        if (res["ok"] == true) {
            grantSelfDeepPermissions()
        }
        return res
    }

    fun runShell(command: String): Map<String, Any?> {
        return adb.runShell(command)
    }

    fun grantSelfDeepPermissions(): Map<String, Any?> {
        val pkg = context.packageName
        val cmds = listOf(
            "pm grant $pkg android.permission.WRITE_SECURE_SETTINGS",
            "pm grant $pkg android.permission.DUMP",
            "pm grant $pkg android.permission.PACKAGE_USAGE_STATS",
            "appops set $pkg SCHEDULE_EXACT_ALARM allow",
            "appops set $pkg SYSTEM_ALERT_WINDOW allow",
            "appops set $pkg RUN_ANY_IN_BACKGROUND allow",
            "appops set $pkg PROJECT_MEDIA allow",
            "dumpsys deviceidle whitelist +$pkg"
        )
        val res = adb.runShell(cmds.joinToString(" ; "))
        return mapOf("ok" to (res["ok"] == true), "output" to res["output"], "error" to res["error"])
    }

    fun toggleWifi(enabled: Boolean): Map<String, Any?> {
        return adb.runShell("svc wifi ${if (enabled) "enable" else "disable"}")
            .toMutableMap().apply { put("wifi", enabled) }
    }

    fun toggleMobileData(enabled: Boolean): Map<String, Any?> {
        return adb.runShell("svc data ${if (enabled) "enable" else "disable"}")
            .toMutableMap().apply { put("mobileData", enabled) }
    }

    fun toggleBluetooth(enabled: Boolean): Map<String, Any?> {
        val cmd = if (enabled) {
            "cmd bluetooth_manager enable || svc bluetooth enable"
        } else {
            "cmd bluetooth_manager disable || svc bluetooth disable"
        }
        return adb.runShell(cmd).toMutableMap().apply { put("bluetooth", enabled) }
    }

    fun toggleAirplaneMode(enabled: Boolean): Map<String, Any?> {
        val mode = if (enabled) "enable" else "disable"
        return adb.runShell("cmd connectivity airplane-mode $mode")
            .toMutableMap().apply { put("airplaneMode", enabled) }
    }

    fun toggleLocation(enabled: Boolean): Map<String, Any?> {
        val valInt = if (enabled) 3 else 0
        return adb.runShell("settings put secure location_mode $valInt")
            .toMutableMap().apply { put("location", enabled) }
    }

    fun toggleDarkMode(enabled: Boolean): Map<String, Any?> {
        val valStr = if (enabled) "yes" else "no"
        return adb.runShell("cmd uimode night $valStr")
            .toMutableMap().apply { put("darkMode", enabled) }
    }

    fun setScreenTimeoutSeconds(seconds: Int): Map<String, Any?> {
        val ms = (seconds.coerceIn(10, 1800)) * 1000
        return adb.runShell("settings put system screen_off_timeout $ms")
            .toMutableMap().apply { put("screenTimeoutSeconds", seconds.coerceIn(10, 1800)) }
    }

    fun controlStatusBar(action: String): Map<String, Any?> {
        val sub = when (action.lowercase()) {
            "expand_notifications", "notifications" -> "expand-notifications"
            "expand_settings", "quick_settings" -> "expand-settings"
            "collapse", "close" -> "collapse"
            else -> return mapOf("ok" to false, "error" to "Unknown statusbar action: $action")
        }
        return adb.runShell("cmd statusbar $sub")
    }

    fun forceStopApp(appNameOrPackage: String): Map<String, Any?> {
        val pkg = resolvePackage(appNameOrPackage)
            ?: return mapOf("ok" to false, "error" to "App '$appNameOrPackage' not found")
        return adb.runShell("am force-stop $pkg").toMutableMap().apply {
            put("stoppedPackage", pkg)
        }
    }

    fun launchAppPrivileged(appNameOrPackage: String): Map<String, Any?> {
        val pkg = resolvePackage(appNameOrPackage)
            ?: return mapOf("ok" to false, "error" to "App '$appNameOrPackage' not found")
        val res = adb.runShell("monkey -p $pkg -c android.intent.category.LAUNCHER 1")
        return res.toMutableMap().apply { put("launchedPackage", pkg) }
    }

    fun inputTap(x: Float, y: Float): Map<String, Any?> {
        return adb.runShell("input tap ${x.toInt()} ${y.toInt()}")
    }

    fun inputSwipe(sx: Float, sy: Float, ex: Float, ey: Float, durationMs: Long): Map<String, Any?> {
        return adb.runShell("input swipe ${sx.toInt()} ${sy.toInt()} ${ex.toInt()} ${ey.toInt()} $durationMs")
    }

    fun inputText(text: String): Map<String, Any?> {
        val escaped = text.replace("\\", "\\\\")
            .replace("\"", "\\\"")
            .replace(" ", "%s")
            .replace("'", "\\'")
        return adb.runShell("input text \"$escaped\"")
    }

    fun inputKeyEvent(keyCode: Int): Map<String, Any?> {
        return adb.runShell("input keyevent $keyCode")
    }

    fun captureScreenBase64Fallback(maxWidth: Int = 720, quality: Int = 58): Map<String, Any?> {
        val res = adb.runShellBytes("screencap -p")
        return res.fold(
            onSuccess = { pngBytes ->
                if (pngBytes.isEmpty()) {
                    mapOf("ok" to false, "error" to "Empty screencap output")
                } else {
                    val bmp = BitmapFactory.decodeByteArray(pngBytes, 0, pngBytes.size)
                        ?: return mapOf("ok" to false, "error" to "Failed to decode screencap PNG")
                    val scaled = if (bmp.width > maxWidth) {
                        val ratio = maxWidth.toFloat() / bmp.width.toFloat()
                        val th = (bmp.height * ratio).toInt().coerceAtLeast(1)
                        Bitmap.createScaledBitmap(bmp, maxWidth, th, true).also { bmp.recycle() }
                    } else bmp
                    val baos = ByteArrayOutputStream()
                    scaled.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(25, 95), baos)
                    scaled.recycle()
                    val b64 = Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP)
                    mapOf("ok" to true, "base64" to b64, "mimeType" to "image/jpeg", "source" to "adb_screencap")
                }
            },
            onFailure = { err ->
                mapOf("ok" to false, "error" to err.message)
            }
        )
    }

    private fun resolvePackage(appNameOrPackage: String): String? {
        val target = appNameOrPackage.trim()
        if (target.isEmpty()) return null
        if (context.packageManager.getLaunchIntentForPackage(target) != null) return target
        val apps = deviceController.listInstalledApps(null)
        val lower = target.lowercase()
        val matched = apps.firstOrNull { it["name"]?.lowercase() == lower }
            ?: apps.firstOrNull { it["name"]?.lowercase()?.startsWith(lower) == true }
            ?: apps.firstOrNull { it["name"]?.lowercase()?.contains(lower) == true }
            ?: apps.firstOrNull { it["packageName"]?.lowercase()?.contains(lower) == true }
        return matched?.get("packageName")
    }
}
