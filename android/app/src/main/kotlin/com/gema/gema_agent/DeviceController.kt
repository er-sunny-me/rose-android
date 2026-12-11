package com.gema.gema_agent

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationManager
import android.app.role.RoleManager
import android.bluetooth.BluetoothManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import android.provider.AlarmClock
import android.provider.ContactsContract
import android.provider.Settings
import android.view.KeyEvent
import android.os.Environment
import android.webkit.MimeTypeMap
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import java.io.File
import java.net.URLEncoder

class DeviceController(val appContext: Context) {
    private val context: Context get() = appContext

    fun getPermissionStatus(): Map<String, Boolean> {
        val mic = ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        val cam = ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        val contacts = ContextCompat.checkSelfPermission(context, Manifest.permission.READ_CONTACTS) == PackageManager.PERMISSION_GRANTED
        val call = ContextCompat.checkSelfPermission(context, Manifest.permission.CALL_PHONE) == PackageManager.PERMISSION_GRANTED
        val notificationsPost = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        } else true
        val overlay = Settings.canDrawOverlays(context)
        val writeSettings = Settings.System.canWrite(context)
        val accessibility = isAccessibilityServiceEnabled()
        val notificationListener = AgentNotificationService.isConnected() || isNotificationListenerEnabled()
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val dndAccess = nm.isNotificationPolicyAccessGranted
        val defaultAssistant = isDefaultAssistant()
        val exactAlarm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (context.getSystemService(Context.ALARM_SERVICE) as AlarmManager).canScheduleExactAlarms()
        } else true
        val writeSecureSettings = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.WRITE_SECURE_SETTINGS
        ) == PackageManager.PERMISSION_GRANTED
        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val batteryUnrestricted = pm.isIgnoringBatteryOptimizations(context.packageName)

        return mapOf(
            "microphone" to mic,
            "camera" to cam,
            "accessibility" to accessibility,
            "defaultAssistant" to defaultAssistant,
            "exactAlarm" to exactAlarm,
            "writeSecureSettings" to writeSecureSettings,
            "batteryUnrestricted" to batteryUnrestricted,
            "overlay" to overlay,
            "notificationListener" to notificationListener,
            "postNotifications" to notificationsPost,
            "contacts" to contacts,
            "callPhone" to call,
            "writeSettings" to writeSettings,
            "dndPolicy" to dndAccess
        )
    }

    fun isDefaultAssistant(): Boolean {
        if (GemaVoiceInteractionService.isServiceActive) return true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                val rm = context.getSystemService(Context.ROLE_SERVICE) as? RoleManager
                if (rm != null && rm.isRoleHeld(RoleManager.ROLE_ASSISTANT)) {
                    return true
                }
            } catch (_: Throwable) {
            }
        }
        return try {
            val assist = Settings.Secure.getString(context.contentResolver, "assistant") ?: ""
            val voice = Settings.Secure.getString(context.contentResolver, "voice_interaction_service") ?: ""
            assist.contains(context.packageName) || voice.contains(context.packageName)
        } catch (_: Throwable) {
            false
        }
    }

    fun isAccessibilityServiceEnabled(): Boolean {
        if (AgentAccessibilityService.isConnected()) return true
        val expected = ComponentName(context, AgentAccessibilityService::class.java).flattenToString()
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
        ) ?: return false
        return enabled.split(':').any { it.equals(expected, ignoreCase = true) }
    }

    private fun isNotificationListenerEnabled(): Boolean {
        val expected = ComponentName(context, AgentNotificationService::class.java).flattenToString()
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            "enabled_notification_listeners"
        ) ?: return false
        return enabled.split(':').any { it.equals(expected, ignoreCase = true) }
    }

    fun openPermissionSettings(type: String): Boolean {
        val candidates = when (type.lowercase()) {
            "high_power", "background_power" -> listOf(
                Intent("com.vivo.abe.highpower.search.powermanageractivity"),
                Intent("com.iqoo.powersaving.app_depth_optimization.action"),
                Intent("com.iqoo.powersaving.PowerSavingManagerActivity.search"),
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:${context.packageName}")
                ),
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:${context.packageName}")
                ),
            )
            "autostart" -> listOf(
                Intent().setComponent(
                    ComponentName(
                        "com.vivo.permissionmanager",
                        "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"
                    )
                ),
                Intent().setComponent(
                    ComponentName(
                        "com.iqoo.secure",
                        "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity"
                    )
                ),
                Intent().setComponent(
                    ComponentName(
                        "com.iqoo.secure",
                        "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager"
                    )
                ),
                Intent("com.vivo.abe.highpower.search.powermanageractivity"),
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:${context.packageName}")
                ),
            )
            "accessibility" -> listOf(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            "default_assistant", "assistant" -> listOf(Intent(Settings.ACTION_VOICE_INPUT_SETTINGS))
            "exact_alarm" -> listOf(
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    Intent(
                        Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                        Uri.parse("package:${context.packageName}")
                    )
                } else {
                    Intent(Settings.ACTION_SETTINGS)
                }
            )
            "battery_optimization", "battery" -> listOf(
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:${context.packageName}")
                ),
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:${context.packageName}")
                ),
            )
            "overlay" -> listOf(
                Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:${context.packageName}")
                )
            )
            "notification_listener", "notifications_access" -> listOf(
                Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
            )
            "write_settings" -> listOf(
                Intent(
                    Settings.ACTION_MANAGE_WRITE_SETTINGS,
                    Uri.parse("package:${context.packageName}")
                )
            )
            "dnd", "dnd_policy" -> listOf(Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS))
            "app_details" -> listOf(
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:${context.packageName}")
                )
            )
            else -> listOf(Intent(Settings.ACTION_SETTINGS))
        }
        val pm = context.packageManager
        for (candidate in candidates) {
            try {
                candidate.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (candidate.resolveActivity(pm) != null) {
                    context.startActivity(candidate)
                    return true
                }
            } catch (_: Throwable) {
            }
        }
        return false
    }

    fun listInstalledApps(query: String? = null): List<Map<String, String>> {
        val pm = context.packageManager
        val mainIntent = Intent(Intent.ACTION_MAIN, null).apply {
            addCategory(Intent.CATEGORY_LAUNCHER)
        }
        val resolveInfos = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.queryIntentActivities(mainIntent, PackageManager.ResolveInfoFlags.of(0L))
        } else {
            @Suppress("DEPRECATION")
            pm.queryIntentActivities(mainIntent, 0)
        }

        val q = query?.trim()?.lowercase()
        val apps = mutableListOf<Map<String, String>>()
        val seen = HashSet<String>()

        for (ri in resolveInfos) {
            val pkg = ri.activityInfo?.packageName ?: continue
            if (!seen.add(pkg)) continue
            val label = ri.loadLabel(pm)?.toString() ?: pkg
            if (!q.isNullOrEmpty() &&
                !label.lowercase().contains(q) &&
                !pkg.lowercase().contains(q)
            ) {
                continue
            }
            apps.add(mapOf("name" to label, "packageName" to pkg))
        }
        apps.sortBy { it["name"]?.lowercase() }
        return apps
    }

    fun openApp(appNameOrPackage: String): Map<String, Any?> {
        val target = appNameOrPackage.trim()
        val pm = context.packageManager

        // 1. Direct package match
        pm.getLaunchIntentForPackage(target)?.let { launchIntent ->
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(launchIntent)
            return mapOf("ok" to true, "launchedPackage" to target)
        }

        // 2. Exact or fuzzy app label match
        val apps = listInstalledApps(null)
        val lower = target.lowercase()
        val matched = apps.firstOrNull { it["name"]?.lowercase() == lower }
            ?: apps.firstOrNull { it["name"]?.lowercase()?.startsWith(lower) == true }
            ?: apps.firstOrNull { it["name"]?.lowercase()?.contains(lower) == true }
            ?: apps.firstOrNull { it["packageName"]?.lowercase()?.contains(lower) == true }

        if (matched != null) {
            val pkg = matched["packageName"]!!
            val launchIntent = pm.getLaunchIntentForPackage(pkg)
            if (launchIntent != null) {
                launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(launchIntent)
                return mapOf("ok" to true, "appName" to matched["name"], "launchedPackage" to pkg)
            }
        }

        val suggestions = apps
            .filter { (it["name"] ?: "").lowercase().contains(lower.take(3)) }
            .take(5)
            .map { "${it["name"]} (${it["packageName"]})" }
        return mapOf(
            "ok" to false,
            "error" to "App '$target' not found or could not launch",
            "suggestedApps" to suggestions
        )
    }

    fun openUrl(url: String): Map<String, Any?> {
        val normalized = if (url.startsWith("http://") || url.startsWith("https://") || url.contains("://")) {
            url
        } else {
            "https://$url"
        }
        return try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(normalized)).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            mapOf("ok" to true, "url" to normalized)
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to t.message)
        }
    }

    fun openSystemSettings(section: String): Map<String, Any?> {
        val action = when (section.lowercase()) {
            "wifi", "wi-fi" -> Settings.ACTION_WIFI_SETTINGS
            "bluetooth" -> Settings.ACTION_BLUETOOTH_SETTINGS
            "display", "brightness" -> Settings.ACTION_DISPLAY_SETTINGS
            "sound", "volume" -> Settings.ACTION_SOUND_SETTINGS
            "battery" -> Intent.ACTION_POWER_USAGE_SUMMARY
            "location" -> Settings.ACTION_LOCATION_SOURCE_SETTINGS
            "accessibility" -> Settings.ACTION_ACCESSIBILITY_SETTINGS
            "apps", "applications" -> Settings.ACTION_APPLICATION_SETTINGS
            "security" -> Settings.ACTION_SECURITY_SETTINGS
            "developer" -> Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS
            "date", "time" -> Settings.ACTION_DATE_SETTINGS
            "storage" -> Settings.ACTION_INTERNAL_STORAGE_SETTINGS
            else -> Settings.ACTION_SETTINGS
        }
        return try {
            val intent = Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            mapOf("ok" to true, "opened" to section)
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to t.message)
        }
    }

    fun setFlashlight(enabled: Boolean): Map<String, Any?> {
        return try {
            val cm = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
            val camId = cm.cameraIdList.firstOrNull { id ->
                val chars = cm.getCameraCharacteristics(id)
                chars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true &&
                    chars.get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_BACK
            } ?: cm.cameraIdList.firstOrNull { id ->
                cm.getCameraCharacteristics(id).get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
            }

            if (camId == null) {
                mapOf("ok" to false, "error" to "No flashlight hardware found")
            } else {
                cm.setTorchMode(camId, enabled)
                mapOf("ok" to true, "flashlight" to enabled)
            }
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to t.message)
        }
    }

    fun controlVolume(stream: String, levelPercent: Int? = null, direction: String? = null): Map<String, Any?> {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val streamType = when (stream.lowercase()) {
            "media", "music" -> AudioManager.STREAM_MUSIC
            "ring", "ringtone" -> AudioManager.STREAM_RING
            "alarm" -> AudioManager.STREAM_ALARM
            "notification" -> AudioManager.STREAM_NOTIFICATION
            "call", "voice" -> AudioManager.STREAM_VOICE_CALL
            else -> AudioManager.STREAM_MUSIC
        }
        val max = am.getStreamMaxVolume(streamType).coerceAtLeast(1)
        val current = am.getStreamVolume(streamType)

        return try {
            when {
                levelPercent != null -> {
                    val target = ((levelPercent.coerceIn(0, 100) / 100.0) * max).toInt().coerceIn(0, max)
                    am.setStreamVolume(streamType, target, AudioManager.FLAG_SHOW_UI)
                }
                direction?.lowercase() == "up" -> {
                    am.adjustStreamVolume(streamType, AudioManager.ADJUST_RAISE, AudioManager.FLAG_SHOW_UI)
                }
                direction?.lowercase() == "down" -> {
                    am.adjustStreamVolume(streamType, AudioManager.ADJUST_LOWER, AudioManager.FLAG_SHOW_UI)
                }
                direction?.lowercase() == "mute" -> {
                    am.adjustStreamVolume(streamType, AudioManager.ADJUST_MUTE, AudioManager.FLAG_SHOW_UI)
                }
                direction?.lowercase() == "unmute" -> {
                    am.adjustStreamVolume(streamType, AudioManager.ADJUST_UNMUTE, AudioManager.FLAG_SHOW_UI)
                }
            }
            val updated = am.getStreamVolume(streamType)
            mapOf(
                "ok" to true,
                "stream" to stream,
                "previous" to current,
                "current" to updated,
                "max" to max,
                "percent" to ((updated * 100) / max)
            )
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to t.message)
        }
    }

    fun setRingerMode(mode: String): Map<String, Any?> {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val target = when (mode.lowercase()) {
            "normal" -> AudioManager.RINGER_MODE_NORMAL
            "vibrate" -> AudioManager.RINGER_MODE_VIBRATE
            "silent" -> AudioManager.RINGER_MODE_SILENT
            else -> return mapOf("ok" to false, "error" to "Invalid ringer mode: $mode")
        }
        return try {
            am.ringerMode = target
            mapOf("ok" to true, "ringerMode" to mode.lowercase())
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to "DND policy permission required or denied: ${t.message}")
        }
    }

    fun mediaControl(action: String): Map<String, Any?> {
        val keyCode = when (action.lowercase()) {
            "play_pause", "toggle" -> KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
            "play" -> KeyEvent.KEYCODE_MEDIA_PLAY
            "pause" -> KeyEvent.KEYCODE_MEDIA_PAUSE
            "next" -> KeyEvent.KEYCODE_MEDIA_NEXT
            "previous", "prev" -> KeyEvent.KEYCODE_MEDIA_PREVIOUS
            "stop" -> KeyEvent.KEYCODE_MEDIA_STOP
            else -> return mapOf("ok" to false, "error" to "Unknown media action: $action")
        }
        val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val now = SystemClock.uptimeMillis()
        am.dispatchMediaKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_DOWN, keyCode, 0))
        am.dispatchMediaKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_UP, keyCode, 0))
        return mapOf("ok" to true, "action" to action)
    }

    fun setBrightness(percent: Int): Map<String, Any?> {
        if (!Settings.System.canWrite(context)) {
            return mapOf(
                "ok" to false,
                "error" to "WRITE_SETTINGS permission not granted. Ask user to enable Modify System Settings in Permissions tab."
            )
        }
        return try {
            Settings.System.putInt(
                context.contentResolver,
                Settings.System.SCREEN_BRIGHTNESS_MODE,
                Settings.System.SCREEN_BRIGHTNESS_MODE_MANUAL
            )
            val val255 = ((percent.coerceIn(5, 100) / 100.0) * 255).toInt().coerceIn(5, 255)
            Settings.System.putInt(context.contentResolver, Settings.System.SCREEN_BRIGHTNESS, val255)
            mapOf("ok" to true, "brightnessPercent" to percent.coerceIn(5, 100))
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to t.message)
        }
    }

    fun getClipboard(): Map<String, Any?> {
        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val text = cm.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(context)?.toString()
        return mapOf("ok" to true, "text" to (text ?: ""))
    }

    fun setClipboard(text: String): Map<String, Any?> {
        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        cm.setPrimaryClip(ClipData.newPlainText("gema_clipboard", text))
        return mapOf("ok" to true, "copiedLength" to text.length)
    }

    // ---- Phone ↔ PC handoff (Update 7) --------------------------------
    // Received files land in the app-specific Downloads/RoseHandoff
    // folder: visible to the user, no storage permission needed, and
    // nothing opens until the user taps Open in Rose.

    fun handoffDir(): File {
        val base = context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
            ?: context.filesDir
        val dir = File(base, "RoseHandoff")
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    fun getHandoffDir(): Map<String, Any?> {
        return try {
            mapOf("ok" to true, "path" to handoffDir().absolutePath)
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to (t.message ?: "dir failed"))
        }
    }

    /** Open a received file with the user's chosen app (explicit tap). */
    fun openHandoffFile(path: String): Map<String, Any?> {
        return try {
            val file = File(path)
            if (!file.exists()) {
                return mapOf("ok" to false, "error" to "File nahi mili")
            }
            val uri = FileProvider.getUriForFile(
                context,
                context.packageName + ".fileprovider",
                file
            )
            val ext = file.extension.lowercase()
            val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
                ?: "*/*"
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            mapOf("ok" to true)
        } catch (t: Throwable) {
            mapOf(
                "ok" to false,
                "error" to (t.message ?: "Is file ko kholne wala app nahi mila")
            )
        }
    }

    fun searchContacts(query: String): Map<String, Any?> {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.READ_CONTACTS) != PackageManager.PERMISSION_GRANTED) {
            return mapOf("ok" to false, "error" to "READ_CONTACTS permission not granted")
        }
        val results = mutableListOf<Map<String, String>>()
        val q = query.trim()
        val uri = ContactsContract.CommonDataKinds.Phone.CONTENT_URI
        val projection = arrayOf(
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
            ContactsContract.CommonDataKinds.Phone.NUMBER
        )
        val selection = "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} LIKE ?"
        val selectionArgs = arrayOf("%$q%")

        context.contentResolver.query(uri, projection, selection, selectionArgs, null)?.use { cursor ->
            val nameIdx = cursor.getColumnIndex(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME)
            val numIdx = cursor.getColumnIndex(ContactsContract.CommonDataKinds.Phone.NUMBER)
            while (cursor.moveToNext() && results.size < 15) {
                val name = cursor.getString(nameIdx) ?: ""
                val num = cursor.getString(numIdx) ?: ""
                results.add(mapOf("name" to name, "phone" to num))
            }
        }
        return mapOf("ok" to true, "contacts" to results)
    }

    fun makeCall(target: String, directCall: Boolean = true): Map<String, Any?> {
        var phone = target.trim()
        if (!phone.any { it.isDigit() } || phone.any { it.isLetter() }) {
            val found = searchContacts(phone)
            @Suppress("UNCHECKED_CAST")
            val contacts = found["contacts"] as? List<Map<String, String>>
            if (!contacts.isNullOrEmpty()) {
                phone = contacts.first()["phone"] ?: phone
            } else if (found["ok"] == false) {
                return found
            } else {
                return mapOf("ok" to false, "error" to "No contact found matching '$target'")
            }
        }

        val hasCallPerm = ContextCompat.checkSelfPermission(context, Manifest.permission.CALL_PHONE) == PackageManager.PERMISSION_GRANTED
        val action = if (directCall && hasCallPerm) Intent.ACTION_CALL else Intent.ACTION_DIAL
        return try {
            val intent = Intent(action, Uri.parse("tel:${Uri.encode(phone)}")).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            mapOf("ok" to true, "number" to phone, "mode" to if (action == Intent.ACTION_CALL) "direct_call" else "dialer")
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to t.message)
        }
    }

    fun composeSmsOrWhatsApp(channel: String, recipient: String, message: String): Map<String, Any?> {
        var phone = recipient.trim()
        if (!phone.replace("+", "").replace(" ", "").all { it.isDigit() }) {
            val found = searchContacts(phone)
            @Suppress("UNCHECKED_CAST")
            val contacts = found["contacts"] as? List<Map<String, String>>
            if (!contacts.isNullOrEmpty()) {
                phone = contacts.first()["phone"] ?: phone
            }
        }

        return try {
            if (channel.lowercase() == "whatsapp") {
                val cleanPhone = phone.replace(Regex("[^0-9+]"), "")
                val encodedMsg = URLEncoder.encode(message, "UTF-8")
                val url = if (cleanPhone.isNotEmpty()) {
                    "https://wa.me/$cleanPhone?text=$encodedMsg"
                } else {
                    "https://wa.me/?text=$encodedMsg"
                }
                val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                    setPackage("com.whatsapp")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                try {
                    context.startActivity(intent)
                } catch (_: Throwable) {
                    val fallback = Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    context.startActivity(fallback)
                }
                mapOf("ok" to true, "channel" to "whatsapp", "recipient" to cleanPhone, "note" to "Opened WhatsApp chat. Use get_screen_state and tap Send to complete sending.")
            } else {
                val intent = Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:${Uri.encode(phone)}")).apply {
                    putExtra("sms_body", message)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(intent)
                mapOf("ok" to true, "channel" to "sms", "recipient" to phone)
            }
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to t.message)
        }
    }

    fun setAlarm(hour: Int, minute: Int, label: String?): Map<String, Any?> {
        return try {
            val intent = Intent(AlarmClock.ACTION_SET_ALARM).apply {
                putExtra(AlarmClock.EXTRA_HOUR, hour.coerceIn(0, 23))
                putExtra(AlarmClock.EXTRA_MINUTES, minute.coerceIn(0, 59))
                if (!label.isNullOrBlank()) putExtra(AlarmClock.EXTRA_MESSAGE, label)
                putExtra(AlarmClock.EXTRA_SKIP_UI, true)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            mapOf("ok" to true, "hour" to hour, "minute" to minute, "label" to label)
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to t.message)
        }
    }

    fun setTimer(seconds: Int, label: String?): Map<String, Any?> {
        return try {
            val intent = Intent(AlarmClock.ACTION_SET_TIMER).apply {
                putExtra(AlarmClock.EXTRA_LENGTH, seconds.coerceAtLeast(1))
                if (!label.isNullOrBlank()) putExtra(AlarmClock.EXTRA_MESSAGE, label)
                putExtra(AlarmClock.EXTRA_SKIP_UI, true)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            mapOf("ok" to true, "seconds" to seconds, "label" to label)
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to t.message)
        }
    }

    fun getDeviceStatus(): Map<String, Any?> {
        val bm = context.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val batteryPct = bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        val isCharging = bm.isCharging

        val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val mediaVol = am.getStreamVolume(AudioManager.STREAM_MUSIC)
        val mediaMax = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        val ringer = when (am.ringerMode) {
            AudioManager.RINGER_MODE_SILENT -> "silent"
            AudioManager.RINGER_MODE_VIBRATE -> "vibrate"
            else -> "normal"
        }

        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val caps = cm.getNetworkCapabilities(cm.activeNetwork)
        val wifiConnected = caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
        val cellularConnected = caps?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true

        val btManager = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val btEnabled = try { btManager?.adapter?.isEnabled == true } catch (_: Throwable) { false }

        return mapOf(
            "ok" to true,
            "batteryPercent" to batteryPct,
            "isCharging" to isCharging,
            "mediaVolumePercent" to ((mediaVol * 100) / mediaMax),
            "ringerMode" to ringer,
            "wifiConnected" to wifiConnected,
            "cellularConnected" to cellularConnected,
            "bluetoothEnabled" to btEnabled,
            "screenOn" to ScreenWakeHelper.isScreenOn(context),
            "deviceLocked" to ScreenWakeHelper.isDeviceLocked(context),
            "secureLock" to ScreenWakeHelper.isKeyguardSecure(context),
            "foregroundPackage" to (AgentAccessibilityService.instance?.currentPackageName ?: ""),
            "permissions" to getPermissionStatus()
        )
    }
}
