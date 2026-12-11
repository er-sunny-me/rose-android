package com.gema.gema_agent

import android.Manifest
import android.app.AlertDialog
import android.app.role.RoleManager
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Base64
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {

    companion object {
        private const val CONTROL_CHANNEL = "com.gema.agent/control"
        private const val AUDIO_STREAM_CHANNEL = "com.gema.agent/audio_in"
        private const val CAMERA_STREAM_CHANNEL = "com.gema.agent/camera_frames"
        private const val EVENTS_CHANNEL = "com.gema.agent/events"
        private const val REQ_PERMISSIONS = 1001
        private const val REQ_ASSISTANT_ROLE = 1002
        private const val REQ_PICK_HANDOFF_FILE = 1003
        private const val REQ_PICK_VISION_IMAGE = 1004
        const val ACTION_ASSIST_WAKE = "com.gema.gema_agent.ASSIST_WAKE"
        const val ACTION_SILENT_CRON = "com.gema.gema_agent.SILENT_CRON"
        const val ACTION_DAILY_DIGEST = "com.gema.gema_agent.DAILY_DIGEST"
        const val EXTRA_ASSIST_WAKE = "extra_assist_wake"
        const val EXTRA_SILENT_CRON = "extra_silent_cron"
        const val EXTRA_CRON_PROMPT = "extra_cron_prompt"
        const val EXTRA_SKIP_CHIME = "extra_skip_chime"
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private lateinit var deviceController: DeviceController
    private lateinit var privilegedController: PrivilegedController
    private lateinit var audioEngine: LiveAudioEngine
    private lateinit var cameraStreamer: LiveCameraStreamer
    private val offlineSpeech: OfflineSpeechController by lazy {
        OfflineSpeechController(applicationContext)
    }

    @Volatile
    private var audioSink: EventChannel.EventSink? = null
    @Volatile
    private var cameraSink: EventChannel.EventSink? = null
    @Volatile
    private var eventSink: EventChannel.EventSink? = null
    @Volatile
    private var pendingAssistWake: Boolean = false
    @Volatile
    private var pendingCronPrompt: String? = null
    @Volatile
    private var pendingSilentCronPrompt: String? = null
    @Volatile
    private var pendingShareText: String? = null
    @Volatile
    private var pendingShareImageB64: String? = null
    @Volatile
    private var pendingShareImageCaption: String? = null
    @Volatile
    private var pendingDailyDigest: Boolean = false

    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingRoleResult: MethodChannel.Result? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingVisionPickResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleAssistIntent(intent)
        // Credential Locker: screen band hote hi vault lock.
        try {
            registerReceiver(
                object : android.content.BroadcastReceiver() {
                    override fun onReceive(
                        context: android.content.Context?,
                        intent: Intent?
                    ) {
                        CredentialVault.lock()
                    }
                },
                android.content.IntentFilter(Intent.ACTION_SCREEN_OFF)
            )
        } catch (_: Throwable) {
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleAssistIntent(intent)
    }

    private fun handleAssistIntent(intent: Intent?) {
        if (intent == null) return

        // Android Share Sheet target (Image / PDF)
        if (intent.action == Intent.ACTION_SEND &&
            (intent.type?.startsWith("image/") == true || intent.type == "application/pdf")
        ) {
            val mimeType = intent.type ?: "image/*"
            val streamUri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
            }
            val caption = listOfNotNull(
                intent.getStringExtra(Intent.EXTRA_SUBJECT)?.trim()?.takeIf { it.isNotEmpty() },
                intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()?.takeIf { it.isNotEmpty() }
            ).joinToString(" • ")

            if (streamUri != null) {
                Thread {
                    val b64 = decodeSharedMediaToBase64(streamUri, mimeType)
                    if (b64 != null) {
                        pendingShareImageB64 = b64
                        pendingShareImageCaption = caption
                        mainHandler.post {
                            val sink = eventSink
                            if (sink != null) {
                                val img = pendingShareImageB64
                                val cap = pendingShareImageCaption ?: ""
                                pendingShareImageB64 = null
                                pendingShareImageCaption = null
                                if (img != null) {
                                    sink.success(
                                        mapOf(
                                            "type" to "share_image_received",
                                            "base64" to img,
                                            "caption" to cap,
                                            "mimeType" to mimeType
                                        )
                                    )
                                }
                            }
                        }
                    }
                }.start()
            }
            return
        }

        // Daily Digest trigger from Home Widget / Notification
        if (intent.action == ACTION_DAILY_DIGEST) {
            pendingDailyDigest = true
            mainHandler.post {
                val sink = eventSink
                if (sink != null) {
                    pendingDailyDigest = false
                    sink.success(mapOf("type" to "daily_digest_requested"))
                }
            }
            return
        }

        // Android Share Sheet target (text/plain)
        if (intent.action == Intent.ACTION_SEND && intent.type?.startsWith("text/") == true) {
            val subj = intent.getStringExtra(Intent.EXTRA_SUBJECT)?.trim()
            val body = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()
            val combined = listOfNotNull(
                subj?.takeIf { it.isNotEmpty() },
                body?.takeIf { it.isNotEmpty() }
            ).joinToString("\n\n")
            if (combined.isNotEmpty()) {
                pendingShareText = combined
                mainHandler.post {
                    val sink = eventSink
                    if (sink != null) {
                        val txt = pendingShareText
                        pendingShareText = null
                        if (!txt.isNullOrEmpty()) {
                            sink.success(mapOf("type" to "share_received", "text" to txt))
                        }
                    }
                }
            }
            return
        }

        // Silent Mercury Unlock Cron wake (no voice mic activation)
        val isSilentCron = intent.action == ACTION_SILENT_CRON ||
            intent.getBooleanExtra(EXTRA_SILENT_CRON, false)
        if (isSilentCron) {
            val cp = intent.getStringExtra(EXTRA_CRON_PROMPT)
            if (!cp.isNullOrBlank()) {
                pendingSilentCronPrompt = cp
                mainHandler.post {
                    val sink = eventSink
                    if (sink != null) {
                        val promptToRun = pendingSilentCronPrompt
                        pendingSilentCronPrompt = null
                        if (!promptToRun.isNullOrBlank()) {
                            sink.success(mapOf("type" to "silent_cron_wake", "cronPrompt" to promptToRun))
                        }
                    }
                    moveTaskToBack(true)
                }
            }
            return
        }

        val isAssist = intent.action == Intent.ACTION_ASSIST ||
            intent.action == Intent.ACTION_VOICE_COMMAND ||
            intent.action == ACTION_ASSIST_WAKE ||
            intent.getBooleanExtra(EXTRA_ASSIST_WAKE, false)
        if (!isAssist) return

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            )
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        ScreenWakeHelper.wakeScreen(applicationContext, 20000L)
        if (!intent.getBooleanExtra(EXTRA_SKIP_CHIME, false)) {
            WakeSoundHelper.playWakeChimeAsync(applicationContext)
        }

        val cronPrompt = intent.getStringExtra(EXTRA_CRON_PROMPT)
        if (!cronPrompt.isNullOrBlank()) {
            pendingCronPrompt = cronPrompt
        }
        pendingAssistWake = true
        mainHandler.post {
            val sink = eventSink
            if (sink != null) {
                val cp = pendingCronPrompt
                pendingAssistWake = false
                pendingCronPrompt = null
                sink.success(mapOf("type" to "assist_wake", "cronPrompt" to cp))
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        deviceController = DeviceController(applicationContext)
        privilegedController = PrivilegedController(applicationContext, deviceController)
        cameraStreamer = LiveCameraStreamer(applicationContext) { jpegBytes ->
            mainHandler.post {
                cameraSink?.success(jpegBytes)
            }
        }
        audioEngine = LiveAudioEngine(
            context = applicationContext,
            onMicChunk = { bytes ->
                mainHandler.post {
                    audioSink?.success(bytes)
                }
            },
            onAmplitude = { micRms, speakerRms ->
                mainHandler.post {
                    eventSink?.success(
                        mapOf(
                            "type" to "amplitude",
                            "mic" to micRms,
                            "speaker" to speakerRms
                        )
                    )
                }
            }
        )

        AgentAccessibilityService.onStatusChanged = { connected ->
            mainHandler.post {
                eventSink?.success(
                    mapOf(
                        "type" to "accessibility_status",
                        "connected" to connected
                    )
                )
            }
        }

        AgentForegroundService.onStopSignal = {
            mainHandler.post {
                audioEngine.stop()
                eventSink?.success(mapOf("type" to "stop_requested"))
            }
        }

        AgentForegroundService.onQuickPromptSignal = { prompt ->
            mainHandler.post {
                eventSink?.success(mapOf("type" to "overlay_prompt", "prompt" to prompt))
            }
        }

        AgentForegroundService.onWakeWordDetected = { score ->
            mainHandler.post {
                val sink = eventSink
                if (sink != null) {
                    sink.success(mapOf("type" to "wake_word_triggered", "score" to score.toDouble()))
                } else {
                    pendingAssistWake = true
                }
            }
        }

        AgentForegroundService.onScreenOffWhileLive = {
            audioEngine.ensureMicHealthy()
        }

        AgentNotificationService.onNotificationPostedCallback = { notif ->
            mainHandler.post {
                val payload = HashMap<String, Any?>(notif)
                payload["type"] = "notification_posted"
                eventSink?.success(payload)
            }
        }

        PendingUnlockQueue.onSilentCronReady = { title, instruction ->
            mainHandler.post {
                eventSink?.success(
                    mapOf(
                        "type" to "silent_cron_wake",
                        "title" to title,
                        "cronPrompt" to "[SCHEDULED CRON TRIGGERED: $title] Execute this task now: $instruction"
                    )
                )
            }
        }

        ReminderReceiver.onReminderTriggered = { job ->
            mainHandler.post {
                val payload = HashMap<String, Any?>(job)
                payload["type"] = "reminder_triggered"
                eventSink?.success(payload)
            }
        }

        SmartRoutineMonitor.onRoutineTriggered = { routine ->
            mainHandler.post {
                val payload = HashMap<String, Any?>(routine)
                payload["type"] = "routine_triggered"
                eventSink?.success(payload)
            }
        }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_STREAM_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    audioSink = events
                }

                override fun onCancel(arguments: Any?) {
                    audioSink = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, CAMERA_STREAM_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    cameraSink = events
                }

                override fun onCancel(arguments: Any?) {
                    cameraSink = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CONTROL_CHANNEL)
            .setMethodCallHandler { call, result ->
                handleControlCall(call, result)
            }
    }

    private fun handleControlCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // Permissions & Service Status
            "getPermissions" -> result.success(deviceController.getPermissionStatus())
            "requestRuntimePermissions" -> requestRuntimePermissions(result)
            "requestDefaultAssistantRole" -> requestDefaultAssistantRole(result)
            "consumePendingAssistWake" -> {
                val had = pendingAssistWake
                val cp = pendingCronPrompt
                pendingAssistWake = false
                pendingCronPrompt = null
                result.success(mapOf("wake" to had, "cronPrompt" to cp))
            }
            "consumePendingShare" -> {
                val txt = pendingShareText
                pendingShareText = null
                result.success(mapOf("text" to txt))
            }
            "consumePendingShareImage" -> {
                val img = pendingShareImageB64
                val cap = pendingShareImageCaption
                pendingShareImageB64 = null
                pendingShareImageCaption = null
                result.success(mapOf("base64" to img, "caption" to cap))
            }
            "consumePendingDailyDigest" -> {
                val d = pendingDailyDigest
                pendingDailyDigest = false
                result.success(mapOf("digest" to d))
            }
            "showDigestNotification" -> {
                val title = call.argument<String>("title") ?: "Rose Daily Digest"
                val body = call.argument<String>("body") ?: ""
                AgentForegroundService.showDigestNotification(applicationContext, title, body)
                result.success(true)
            }
            "authenticateBiometric" -> {
                val reason = call.argument<String>("reason") ?: "Confirm sensitive financial action"
                runBiometricAuth(reason, result)
            }
            // Credential Locker (Update 9). Secrets stay native: Dart
            // only sends ids/fields and receives metadata or booleans.
            "vaultStatus" -> result.success(CredentialVault.status(applicationContext))
            "vaultCreate" -> {
                val master = call.argument<String>("masterPassword") ?: ""
                runAsync { CredentialVault.create(applicationContext, master) }
                    .invokeOnResult(result)
            }
            "vaultUnlockMaster" -> {
                val master = call.argument<String>("masterPassword") ?: ""
                runAsync {
                    CredentialVault.unlockWithMaster(applicationContext, master)
                }.invokeOnResult(result)
            }
            "vaultUnlockBiometric" ->
                result.success(CredentialVault.unlockWithBiometric(applicationContext))
            "vaultEnableBiometric" ->
                result.success(CredentialVault.enableBiometric(applicationContext))
            "vaultDisableBiometric" ->
                result.success(CredentialVault.disableBiometric(applicationContext))
            "vaultLock" -> {
                CredentialVault.lock()
                result.success(mapOf("ok" to true, "unlocked" to false))
            }
            "vaultSetAutoLock" -> {
                val minutes = call.argument<Int>("minutes") ?: 2
                result.success(
                    CredentialVault.setAutoLockMinutes(applicationContext, minutes)
                )
            }
            "vaultList" -> {
                val includeUsername = call.argument<Boolean>("includeUsername") ?: false
                result.success(
                    CredentialVault.listMetadata(applicationContext, includeUsername)
                )
            }
            "vaultUpsert" -> {
                @Suppress("UNCHECKED_CAST")
                val entry = (call.arguments as? Map<String, Any?>) ?: emptyMap()
                result.success(CredentialVault.upsert(applicationContext, entry))
            }
            "vaultDelete" -> {
                val id = call.argument<String>("id") ?: ""
                result.success(CredentialVault.delete(applicationContext, id))
            }
            "vaultReveal" -> {
                val id = call.argument<String>("id") ?: ""
                result.success(CredentialVault.reveal(applicationContext, id))
            }
            "vaultCopyField" -> {
                val id = call.argument<String>("id") ?: ""
                val field = call.argument<String>("field") ?: "password"
                result.success(
                    CredentialVault.copyField(applicationContext, id, field)
                )
            }
            "vaultFill" -> {
                val id = call.argument<String>("id") ?: ""
                val field = call.argument<String>("field") ?: "password"
                CredentialVault.fillForAgent(applicationContext, id, field) { res ->
                    mainHandler.post { result.success(res) }
                }
            }
            "vaultHealth" ->
                result.success(CredentialVault.health(applicationContext))
            "vaultExport" -> {
                val password = call.argument<String>("password") ?: ""
                runAsync {
                    CredentialVault.exportVault(applicationContext, password)
                }.invokeOnResult(result)
            }
            "vaultImport" -> {
                val envelope = call.argument<String>("envelope") ?: ""
                val password = call.argument<String>("password") ?: ""
                val replace = call.argument<Boolean>("replace") ?: false
                runAsync {
                    CredentialVault.importVault(
                        applicationContext, envelope, password, replace
                    )
                }.invokeOnResult(result)
            }
            "setSecureScreen" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                mainHandler.post {
                    if (enabled) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                }
                result.success(true)
            }

            "getAppUsageStats" -> {
                val limit = call.argument<Int>("limit") ?: 12
                runAsync {
                    mapOf("ok" to true, "apps" to SmartRoutineMonitor.getTodayAppUsageStats(applicationContext, limit))
                }.invokeOnResult(result)
            }
            "createRoutine" -> {
                val title = call.argument<String>("title") ?: "Routine"
                val triggerType = call.argument<String>("triggerType") ?: "battery_low"
                val triggerParam = call.argument<String>("triggerParam") ?: ""
                val instruction = call.argument<String>("instruction") ?: ""
                val cooldownSec = call.argument<Int>("cooldownSec") ?: 1800
                result.success(
                    GemaMemoryDb.getInstance(applicationContext)
                        .createRoutine(title, triggerType, triggerParam, instruction, cooldownSec)
                )
            }
            "listRoutines" -> {
                val includeDisabled = call.argument<Boolean>("includeDisabled") ?: true
                result.success(
                    mapOf(
                        "ok" to true,
                        "routines" to GemaMemoryDb.getInstance(applicationContext).listRoutines(includeDisabled)
                    )
                )
            }
            "toggleRoutine" -> {
                val id = (call.argument<Number>("id")?.toLong()) ?: 0L
                val enabled = call.argument<Boolean>("enabled") ?: true
                val ok = GemaMemoryDb.getInstance(applicationContext).toggleRoutine(id, enabled)
                result.success(mapOf("ok" to ok, "id" to id, "enabled" to enabled))
            }
            "deleteRoutine" -> {
                val id = (call.argument<Number>("id")?.toLong()) ?: 0L
                val ok = GemaMemoryDb.getInstance(applicationContext).deleteRoutine(id)
                result.success(mapOf("ok" to ok, "id" to id))
            }
            "createMacro" -> {
                val title = call.argument<String>("title") ?: "Macro"
                val instruction = call.argument<String>("instruction") ?: ""
                val iconName = call.argument<String>("iconName") ?: "bolt"
                result.success(
                    GemaMemoryDb.getInstance(applicationContext).createMacro(title, instruction, iconName)
                )
            }
            "listMacros" -> {
                result.success(
                    mapOf(
                        "ok" to true,
                        "macros" to GemaMemoryDb.getInstance(applicationContext).listMacros()
                    )
                )
            }
            "deleteMacro" -> {
                val id = (call.argument<Number>("id")?.toLong()) ?: 0L
                val ok = GemaMemoryDb.getInstance(applicationContext).deleteMacro(id)
                result.success(mapOf("ok" to ok, "id" to id))
            }
            "consumePendingSilentCron" -> {
                val cp = pendingSilentCronPrompt
                pendingSilentCronPrompt = null
                result.success(mapOf("cronPrompt" to cp))
            }
            "showOverlayResult" -> {
                val text = call.argument<String>("text") ?: ""
                AgentForegroundService.showOverlayResult(text)
                result.success(true)
            }
            "setMercuryNativePrefs" -> {
                val silentUnlock = call.argument<Boolean>("silentUnlock") ?: true
                val showStandbyOverlay = call.argument<Boolean>("showStandbyOverlay") ?: true
                PendingUnlockQueue.setSilentUnlockEnabled(applicationContext, silentUnlock)
                AgentForegroundService.standbyOverlayEnabled = showStandbyOverlay
                result.success(true)
            }
            "setWakeWordConfig" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                val threshold = (call.argument<Number>("threshold")?.toDouble() ?: 0.40).toFloat()
                AgentForegroundService.setWakeWordConfig(applicationContext, enabled, threshold)
                result.success(true)
            }
            "setKeepScreenOn" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                mainHandler.post {
                    if (enabled) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                }
                AgentForegroundService.setScreenKeepOn(applicationContext, enabled)
                result.success(true)
            }
            "openPermissionSettings" -> {
                val type = call.argument<String>("type") ?: "accessibility"
                result.success(deviceController.openPermissionSettings(type))
            }

            // Live Audio Engine
            "startAudio" -> {
                AgentForegroundService.pauseWakeWord()
                val speakerphone = call.argument<Boolean>("speakerphone") ?: true
                Thread {
                    WakeSoundHelper.awaitChimeSettled(260L)
                    val ok = audioEngine.start(speakerphone)
                    mainHandler.post { result.success(ok) }
                }.start()
            }
            "stopAudio" -> {
                audioEngine.stop()
                AgentForegroundService.resumeWakeWordIfEnabled()
                result.success(true)
            }
            "playAudioChunk" -> {
                val data = call.argument<ByteArray>("data")
                if (data != null) audioEngine.playAudioChunk(data)
                result.success(true)
            }
            "flushAudio" -> {
                audioEngine.flushPlayback()
                result.success(true)
            }
            "setMuted" -> {
                val muted = call.argument<Boolean>("muted") ?: false
                audioEngine.setMuted(muted)
                result.success(true)
            }
            "setSpeakerphone" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                audioEngine.setSpeakerphone(enabled)
                result.success(true)
            }

            // Live Camera Vision
            "startCameraVision" -> {
                if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
                    result.success(mapOf("ok" to false, "error" to "Camera permission not granted. Grant Camera in Permissions tab."))
                    return
                }
                val facing = call.argument<String>("facing") ?: "back"
                AgentForegroundService.cameraActive = true
                cameraStreamer.start(facing) { ok, err ->
                    if (!ok) {
                        AgentForegroundService.cameraActive = false
                    }
                    mainHandler.post {
                        result.success(mapOf("ok" to ok, "facing" to facing, "error" to err))
                    }
                }
            }
            "stopCameraVision" -> {
                AgentForegroundService.cameraActive = false
                cameraStreamer.stop()
                result.success(mapOf("ok" to true))
            }

            // Foreground Service & Floating Overlay HUD
            "startOrUpdateService" -> {
                val statusText = call.argument<String>("statusText") ?: "Rose • Listening"
                val state = call.argument<String>("state") ?: "listening"
                val showOverlay = call.argument<Boolean>("showOverlay") ?: true
                val mode = call.argument<String>("mode") ?: "live"
                AgentForegroundService.startOrUpdate(applicationContext, statusText, state, showOverlay, mode)
                result.success(true)
            }
            "startStandbyService" -> {
                AgentForegroundService.startStandby(applicationContext)
                result.success(true)
            }
            "stopService" -> {
                AgentForegroundService.stop(applicationContext)
                result.success(true)
            }
            "moveToBackground" -> {
                moveTaskToBack(true)
                result.success(true)
            }

            // Screen Wake & Lockscreen Control
            "wakeScreen" -> {
                val requireUnlock = call.argument<Boolean>("requireUnlock") ?: true
                ScreenWakeHelper.ensureScreenReady(applicationContext, requireUnlock) { screenOn, unlocked, note ->
                    mainHandler.post {
                        result.success(
                            mapOf(
                                "ok" to screenOn,
                                "screenOn" to screenOn,
                                "unlocked" to unlocked,
                                "secureLock" to ScreenWakeHelper.isKeyguardSecure(applicationContext),
                                "note" to note
                            )
                        )
                    }
                }
            }

            // Accessibility Screen Perception
            "getScreenState" -> {
                val acc = AgentAccessibilityService.instance
                if (acc == null) {
                    result.success(
                        mapOf(
                            "ok" to false,
                            "error" to "Accessibility Service is not enabled. Ask user to enable Rose Agent in Accessibility settings."
                        )
                    )
                    return
                }
                val includeAll = call.argument<Boolean>("includeAll") ?: false
                withScreenReady(requireUnlock = false) { _, unlocked, note ->
                    val state = HashMap<String, Any?>(acc.getScreenState(includeAll))
                    state["screenOn"] = true
                    state["deviceLocked"] = !unlocked
                    if (note != null) state["wakeNote"] = note
                    result.success(state)
                }
            }
            "captureScreenshot" -> {
                val acc = AgentAccessibilityService.instance
                val maxWidth = call.argument<Int>("maxWidth") ?: 720
                val quality = call.argument<Int>("quality") ?: 60
                withScreenReady(requireUnlock = false) { _, _, _ ->
                    if (acc != null) {
                        acc.captureScreenshotBase64(maxWidth, quality) { res ->
                            res.onSuccess { b64 ->
                                mainHandler.post {
                                    result.success(mapOf("ok" to true, "base64" to b64, "mimeType" to "image/jpeg"))
                                }
                            }.onFailure { err ->
                                runAsync {
                                    val fallback = privilegedController.captureScreenBase64Fallback(maxWidth, quality)
                                    if (fallback["ok"] == true) fallback else mapOf("ok" to false, "error" to err.message)
                                }.invokeOnResult(result)
                            }
                        }
                    } else {
                        runAsync { privilegedController.captureScreenBase64Fallback(maxWidth, quality) }
                            .invokeOnResult(result)
                    }
                }
            }

            // Accessibility Gestures & Input (with Local ADB hardware fallback)
            "tap" -> {
                val acc = AgentAccessibilityService.instance
                val x = (call.argument<Number>("x")?.toFloat()) ?: 0f
                val y = (call.argument<Number>("y")?.toFloat()) ?: 0f
                val doubleTap = call.argument<Boolean>("doubleTap") ?: false
                val longPress = call.argument<Boolean>("longPress") ?: false
                withScreenReady(requireUnlock = false) { _, _, _ ->
                    if (acc == null) {
                        runAsync { privilegedController.inputTap(x, y) }.invokeOnResult(result)
                        return@withScreenReady
                    }
                    if (doubleTap) {
                        acc.performDoubleTap(x, y) { ok, err ->
                            mainHandler.post { result.success(mapOf("ok" to ok, "x" to x, "y" to y, "error" to err)) }
                        }
                    } else {
                        val dur = if (longPress) 800L else 70L
                        acc.performTap(x, y, dur) { ok, err ->
                            if (ok) {
                                mainHandler.post { result.success(mapOf("ok" to true, "x" to x, "y" to y)) }
                            } else {
                                runAsync {
                                    val adbRes = privilegedController.inputTap(x, y)
                                    if (adbRes["ok"] == true) adbRes else mapOf("ok" to false, "error" to err)
                                }.invokeOnResult(result)
                            }
                        }
                    }
                }
            }
            "tapElement" -> {
                val acc = AgentAccessibilityService.instance
                if (acc == null) {
                    result.success(mapOf("ok" to false, "error" to "Accessibility Service not enabled"))
                    return
                }
                val elementId = call.argument<String>("elementId")
                val query = call.argument<String>("query")
                val longPress = call.argument<Boolean>("longPress") ?: false
                withScreenReady(requireUnlock = false) { _, _, _ ->
                    acc.tapElement(elementId, query, longPress) { ok, info ->
                        mainHandler.post {
                            val out = HashMap<String, Any?>(info)
                            out["ok"] = ok
                            result.success(out)
                        }
                    }
                }
            }
            "swipe" -> {
                val acc = AgentAccessibilityService.instance
                val sx = call.argument<Number>("startX")?.toFloat() ?: 0f
                val sy = call.argument<Number>("startY")?.toFloat() ?: 0f
                val ex = call.argument<Number>("endX")?.toFloat() ?: 0f
                val ey = call.argument<Number>("endY")?.toFloat() ?: 0f
                val dur = call.argument<Number>("durationMs")?.toLong() ?: 350L
                withScreenReady(requireUnlock = false) { _, _, _ ->
                    if (acc == null) {
                        runAsync { privilegedController.inputSwipe(sx, sy, ex, ey, dur) }.invokeOnResult(result)
                        return@withScreenReady
                    }
                    acc.performSwipe(sx, sy, ex, ey, dur) { ok, err ->
                        if (ok) {
                            mainHandler.post { result.success(mapOf("ok" to true)) }
                        } else {
                            runAsync {
                                val adbRes = privilegedController.inputSwipe(sx, sy, ex, ey, dur)
                                if (adbRes["ok"] == true) adbRes else mapOf("ok" to false, "error" to err)
                            }.invokeOnResult(result)
                        }
                    }
                }
            }
            "scroll" -> {
                val acc = AgentAccessibilityService.instance
                if (acc == null) {
                    result.success(mapOf("ok" to false, "error" to "Accessibility Service not enabled"))
                    return
                }
                val dir = call.argument<String>("direction") ?: "down"
                val frac = call.argument<Number>("distance")?.toFloat() ?: 0.55f
                withScreenReady(requireUnlock = false) { _, _, _ ->
                    acc.performScroll(dir, frac) { ok, err ->
                        mainHandler.post { result.success(mapOf("ok" to ok, "direction" to dir, "error" to err)) }
                    }
                }
            }
            "typeText" -> {
                val acc = AgentAccessibilityService.instance
                val text = call.argument<String>("text") ?: ""
                val elementId = call.argument<String>("elementId")
                val query = call.argument<String>("query")
                val append = call.argument<Boolean>("append") ?: false
                val submit = call.argument<Boolean>("submit") ?: false
                withScreenReady(requireUnlock = false) { _, _, _ ->
                    if (acc == null) {
                        runAsync { privilegedController.inputText(text) }.invokeOnResult(result)
                        return@withScreenReady
                    }
                    acc.typeText(text, elementId, query, append, submit) { ok, info ->
                        if (ok) {
                            mainHandler.post {
                                val out = HashMap<String, Any?>(info)
                                out["ok"] = true
                                result.success(out)
                            }
                        } else {
                            runAsync {
                                val adbRes = privilegedController.inputText(text)
                                if (adbRes["ok"] == true) adbRes else (HashMap<String, Any?>(info).apply { put("ok", false) })
                            }.invokeOnResult(result)
                        }
                    }
                }
            }
            "pressGlobalKey" -> {
                val acc = AgentAccessibilityService.instance
                val key = call.argument<String>("key") ?: "back"
                withScreenReady(requireUnlock = false) { _, _, _ ->
                    if (acc != null) {
                        val ok = acc.performGlobalKey(key)
                        result.success(mapOf("ok" to ok, "key" to key))
                    } else {
                        val keyCode = when (key.lowercase()) {
                            "back" -> 4
                            "home" -> 3
                            "recents", "recent" -> 187
                            "power", "power_dialog" -> 26
                            "notifications" -> 83
                            else -> 0
                        }
                        if (keyCode != 0) {
                            runAsync { privilegedController.inputKeyEvent(keyCode) }.invokeOnResult(result)
                        } else {
                            result.success(mapOf("ok" to false, "error" to "Accessibility Service not enabled"))
                        }
                    }
                }
            }

            // Apps & System Control
            "listInstalledApps" -> {
                val q = call.argument<String>("query")
                result.success(mapOf("ok" to true, "apps" to deviceController.listInstalledApps(q)))
            }
            "openApp" -> {
                val app = call.argument<String>("app") ?: ""
                withScreenReady(requireUnlock = true) { screenOn, unlocked, note ->
                    if (!unlocked) {
                        PendingUnlockQueue.enqueue(
                            context = applicationContext,
                            title = "Open $app",
                            instruction = "Open $app",
                            actionType = "open_app",
                            actionTarget = app,
                            autoExecute = true
                        )
                        result.success(
                            mapOf(
                                "ok" to false,
                                "screenOn" to screenOn,
                                "locked" to true,
                                "queuedForUnlock" to true,
                                "error" to (note ?: "Device is locked. Screen woken and unlock requested; '$app' will open automatically as soon as unlocked.")
                            )
                        )
                    } else {
                        val res = deviceController.openApp(app)
                        if (res["ok"] == true) {
                            result.success(res)
                        } else {
                            runAsync { privilegedController.launchAppPrivileged(app) }.invokeOnResult(result)
                        }
                    }
                }
            }
            "openUrl" -> {
                val url = call.argument<String>("url") ?: ""
                withScreenReady(requireUnlock = true) { screenOn, unlocked, note ->
                    if (!unlocked) {
                        PendingUnlockQueue.enqueue(
                            context = applicationContext,
                            title = "Open URL",
                            instruction = "Open $url",
                            actionType = "open_url",
                            actionTarget = url,
                            autoExecute = true
                        )
                        result.success(
                            mapOf(
                                "ok" to false,
                                "screenOn" to screenOn,
                                "locked" to true,
                                "queuedForUnlock" to true,
                                "error" to (note ?: "Device is locked. Screen woken and unlock requested; URL will open automatically as soon as unlocked.")
                            )
                        )
                    } else {
                        result.success(deviceController.openUrl(url))
                    }
                }
            }
            "openSystemSettings" -> {
                val section = call.argument<String>("section") ?: "general"
                result.success(deviceController.openSystemSettings(section))
            }
            "setFlashlight" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                result.success(deviceController.setFlashlight(enabled))
            }
            "controlVolume" -> {
                val stream = call.argument<String>("stream") ?: "media"
                val percent = call.argument<Int>("percent")
                val direction = call.argument<String>("direction")
                result.success(deviceController.controlVolume(stream, percent, direction))
            }
            "setRingerMode" -> {
                val mode = call.argument<String>("mode") ?: "normal"
                result.success(deviceController.setRingerMode(mode))
            }
            "mediaControl" -> {
                val action = call.argument<String>("action") ?: "play_pause"
                result.success(deviceController.mediaControl(action))
            }
            "setBrightness" -> {
                val percent = call.argument<Int>("percent") ?: 50
                result.success(deviceController.setBrightness(percent))
            }
            "getClipboard" -> result.success(deviceController.getClipboard())
            "setClipboard" -> {
                val text = call.argument<String>("text") ?: ""
                result.success(deviceController.setClipboard(text))
            }
            // Phone ↔ PC handoff (Update 7)
            "getHandoffDir" -> result.success(deviceController.getHandoffDir())
            "openHandoffFile" -> {
                val path = call.argument<String>("path") ?: ""
                result.success(deviceController.openHandoffFile(path))
            }
            "pickHandoffFile" -> {
                if (pendingPickResult != null) {
                    result.success(mapOf("ok" to false, "error" to "Picker pehle se khula hai"))
                } else {
                    pendingPickResult = result
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        startActivityForResult(intent, REQ_PICK_HANDOFF_FILE)
                    } catch (t: Throwable) {
                        pendingPickResult = null
                        result.success(
                            mapOf("ok" to false, "error" to (t.message ?: "Picker nahi khula"))
                        )
                    }
                }
            }
            "pickVisionImage" -> {
                // Update 8: gallery photo for one-shot vision. The picked
                // image is downscaled natively (max 1024px JPEG) and
                // returned as base64; nothing is stored.
                if (pendingVisionPickResult != null) {
                    result.success(mapOf("ok" to false, "error" to "Picker pehle se khula hai"))
                } else {
                    pendingVisionPickResult = result
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "image/*"
                        }
                        startActivityForResult(intent, REQ_PICK_VISION_IMAGE)
                    } catch (t: Throwable) {
                        pendingVisionPickResult = null
                        result.success(
                            mapOf("ok" to false, "error" to (t.message ?: "Picker nahi khula"))
                        )
                    }
                }
            }
            "startFindMyPhone" -> result.success(FindMyPhone.start(this))
            "stopFindMyPhone" -> result.success(FindMyPhone.stop(this))
            "findMyPhoneStatus" ->
                result.success(mapOf("ok" to true, "ringing" to FindMyPhone.isRinging))
            "searchContacts" -> {
                val q = call.argument<String>("query") ?: ""
                result.success(deviceController.searchContacts(q))
            }
            "makeCall" -> {
                val target = call.argument<String>("target") ?: ""
                val direct = call.argument<Boolean>("directCall") ?: true
                result.success(deviceController.makeCall(target, direct))
            }
            "composeMessage" -> {
                val channel = call.argument<String>("channel") ?: "whatsapp"
                val recipient = call.argument<String>("recipient") ?: ""
                val message = call.argument<String>("message") ?: ""
                result.success(deviceController.composeSmsOrWhatsApp(channel, recipient, message))
            }
            "setAlarm" -> {
                val hour = call.argument<Int>("hour") ?: 7
                val minute = call.argument<Int>("minute") ?: 0
                val label = call.argument<String>("label")
                result.success(deviceController.setAlarm(hour, minute, label))
            }
            "setTimer" -> {
                val seconds = call.argument<Int>("seconds") ?: 60
                val label = call.argument<String>("label")
                result.success(deviceController.setTimer(seconds, label))
            }
            "getDeviceStatus" -> result.success(deviceController.getDeviceStatus())

            // Offline Hinglish mode (Update 3): connectivity, built-in
            // hi-IN speech recognition (prefer-offline) and TTS.
            "getConnectivityStatus" ->
                result.success(offlineSpeech.connectivityStatus())
            "getOfflineSpeechStatus" ->
                result.success(offlineSpeech.speechStatus())
            "startOfflineSpeechRecognition" ->
                offlineSpeech.startListening(result)
            "stopOfflineSpeechRecognition" -> {
                offlineSpeech.stopListening()
                result.success(mapOf("ok" to true))
            }
            "speakOfflineText" -> {
                val text = call.argument<String>("text") ?: ""
                result.success(offlineSpeech.speak(text))
            }
            "stopOfflineSpeaking" -> {
                offlineSpeech.stopSpeaking()
                result.success(mapOf("ok" to true))
            }

            // Macro Recorder live capture (Update 4): clicks only,
            // element-based, no typed/password text ever captured.
            "startMacroRecording" -> {
                val started = AgentAccessibilityService.startMacroRecording()
                result.success(
                    mapOf(
                        "ok" to started,
                        "recording" to started,
                        "error" to if (started) null
                        else "Accessibility service on karo pehle (Permissions tab)"
                    )
                )
            }
            "stopMacroRecording" -> {
                val steps = AgentAccessibilityService.stopMacroRecording()
                result.success(
                    mapOf("ok" to true, "recording" to false, "steps" to steps)
                )
            }
            "getMacroRecordingStatus" ->
                result.success(AgentAccessibilityService.macroRecordingStatus())

            // Notifications
            "getNotifications" -> {
                val ns = AgentNotificationService.instance
                if (ns == null) {
                    result.success(mapOf("ok" to false, "error" to "Notification Listener permission not granted"))
                } else {
                    val limit = call.argument<Int>("limit") ?: 20
                    result.success(mapOf("ok" to true, "notifications" to ns.getActiveNotificationsSummary(limit)))
                }
            }
            "replyToNotification" -> {
                val ns = AgentNotificationService.instance
                if (ns == null) {
                    result.success(mapOf("ok" to false, "error" to "Notification Listener permission not granted"))
                } else {
                    val key = call.argument<String>("key") ?: ""
                    val reply = call.argument<String>("replyText") ?: ""
                    result.success(mapOf("ok" to ns.replyToNotification(key, reply)))
                }
            }
            "dismissNotification" -> {
                val ns = AgentNotificationService.instance
                if (ns == null) {
                    result.success(mapOf("ok" to false, "error" to "Notification Listener permission not granted"))
                } else {
                    val key = call.argument<String>("key") ?: ""
                    result.success(mapOf("ok" to ns.dismissNotification(key)))
                }
            }
            "openNotification" -> {
                val ns = AgentNotificationService.instance
                if (ns == null) {
                    result.success(mapOf("ok" to false, "error" to "Notification Listener permission not granted"))
                } else {
                    val key = call.argument<String>("key") ?: ""
                    result.success(mapOf("ok" to ns.openNotification(key)))
                }
            }
            "getNotificationHistory" -> {
                val limit = call.argument<Int>("limit") ?: 100
                result.success(
                    mapOf(
                        "ok" to true,
                        "enabled" to NotificationHistoryStore.isEnabled(applicationContext),
                        "notifications" to NotificationHistoryStore.recent(
                            applicationContext,
                            limit
                        )
                    )
                )
            }
            "clearNotificationHistory" -> {
                NotificationHistoryStore.clear(applicationContext)
                result.success(mapOf("ok" to true))
            }
            "setNotificationHistoryEnabled" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                NotificationHistoryStore.setEnabled(applicationContext, enabled)
                result.success(mapOf("ok" to true, "enabled" to enabled))
            }

            // SQLite Vector Memory & Cron Reminders
            "saveMemory" -> {
                val content = call.argument<String>("content") ?: ""
                val category = call.argument<String>("category") ?: "fact"
                val importance = call.argument<Int>("importance") ?: 3
                val tags = call.argument<String>("tags") ?: ""
                val apiKey = call.argument<String>("apiKey")
                val expiresAt = call.argument<Number>("expiresAt")?.toLong()
                val pinned = call.argument<Boolean>("pinned") ?: false
                val source = call.argument<String>("source") ?: ""
                Thread {
                    val res = GemaMemoryDb.getInstance(applicationContext)
                        .saveMemory(content, category, importance, tags, apiKey, expiresAt, pinned, source)
                    mainHandler.post { result.success(res) }
                }.start()
            }
            "searchMemory" -> {
                val query = call.argument<String>("query") ?: ""
                val category = call.argument<String>("category")
                val limit = call.argument<Int>("limit") ?: 8
                val apiKey = call.argument<String>("apiKey")
                Thread {
                    val items = GemaMemoryDb.getInstance(applicationContext)
                        .searchMemories(query, category, limit, apiKey)
                    mainHandler.post { result.success(mapOf("ok" to true, "memories" to items)) }
                }.start()
            }
            "listMemories" -> {
                val limit = call.argument<Int>("limit") ?: 30
                val items = GemaMemoryDb.getInstance(applicationContext).listRecentMemories(limit)
                result.success(mapOf("ok" to true, "memories" to items))
            }
            "deleteMemory" -> {
                val id = (call.argument<Number>("id")?.toLong()) ?: 0L
                val ok = GemaMemoryDb.getInstance(applicationContext).deleteMemory(id)
                result.success(mapOf("ok" to ok, "id" to id))
            }
            "updateMemory" -> {
                val id = (call.argument<Number>("id")?.toLong()) ?: 0L
                val content = call.argument<String>("content") ?: ""
                val category = call.argument<String>("category") ?: "fact"
                val tags = call.argument<String>("tags") ?: ""
                val importance = call.argument<Int>("importance") ?: 3
                val expiresAt = call.argument<Number>("expiresAt")?.toLong()
                val clearExpiry = call.argument<Boolean>("clearExpiry") ?: false
                val pinned = call.argument<Boolean>("pinned") ?: false
                val apiKey = call.argument<String>("apiKey")
                Thread {
                    val ok = GemaMemoryDb.getInstance(applicationContext)
                        .updateMemory(id, content, category, tags, importance, expiresAt, clearExpiry, pinned, apiKey)
                    mainHandler.post { result.success(mapOf("ok" to ok, "id" to id)) }
                }.start()
            }
            "setMemoryPinned" -> {
                val id = (call.argument<Number>("id")?.toLong()) ?: 0L
                val pinned = call.argument<Boolean>("pinned") ?: false
                val ok = GemaMemoryDb.getInstance(applicationContext).setMemoryPinned(id, pinned)
                result.success(mapOf("ok" to ok, "id" to id, "pinned" to pinned))
            }
            "deleteExpiredMemories" -> {
                val count = GemaMemoryDb.getInstance(applicationContext).deleteExpiredMemories()
                result.success(mapOf("ok" to true, "deleted" to count))
            }
            "deleteAllMemories" -> {
                val count = GemaMemoryDb.getInstance(applicationContext).deleteAllMemories()
                result.success(mapOf("ok" to true, "deleted" to count))
            }
            "setUserProfile" -> {
                val key = call.argument<String>("key") ?: ""
                val value = call.argument<String>("value") ?: ""
                result.success(GemaMemoryDb.getInstance(applicationContext).setProfile(key, value))
            }
            "getUserProfile" -> {
                result.success(mapOf("ok" to true, "profile" to GemaMemoryDb.getInstance(applicationContext).getProfile()))
            }
            "getMemoryContextSnapshot" -> {
                result.success(GemaMemoryDb.getInstance(applicationContext).buildContextSnapshot())
            }
            "createCronJob" -> {
                val title = call.argument<String>("title") ?: "Reminder"
                val instruction = call.argument<String>("instruction") ?: ""
                val scheduleType = call.argument<String>("scheduleType") ?: "once"
                val scheduleValue = call.argument<String>("scheduleValue") ?: "10m"
                val autoExecute = call.argument<Boolean>("autoExecute") ?: false
                val actionType = call.argument<String>("actionType") ?: "agent"
                val actionTarget = call.argument<String>("actionTarget") ?: ""
                try {
                    val res = GemaMemoryDb.getInstance(applicationContext)
                        .createCronJob(title, instruction, scheduleType, scheduleValue, autoExecute, actionType, actionTarget)
                    ReminderReceiver.scheduleNextAlarm(applicationContext)
                    result.success(res)
                } catch (t: Throwable) {
                    result.success(mapOf("ok" to false, "error" to t.message))
                }
            }
            "processDueCronJobs" -> {
                val due = ReminderReceiver.processDueJobs(applicationContext)
                result.success(mapOf("ok" to true, "triggered" to due.size))
            }
            "listCronJobs" -> {
                val includeDisabled = call.argument<Boolean>("includeDisabled") ?: true
                val jobs = GemaMemoryDb.getInstance(applicationContext).listCronJobs(includeDisabled)
                result.success(mapOf("ok" to true, "reminders" to jobs))
            }
            "toggleCronJob" -> {
                val id = (call.argument<Number>("id")?.toLong()) ?: 0L
                val enabled = call.argument<Boolean>("enabled") ?: true
                val ok = GemaMemoryDb.getInstance(applicationContext).toggleCronJob(id, enabled)
                ReminderReceiver.scheduleNextAlarm(applicationContext)
                result.success(mapOf("ok" to ok, "id" to id, "enabled" to enabled))
            }
            "deleteCronJob" -> {
                val id = (call.argument<Number>("id")?.toLong()) ?: 0L
                val ok = GemaMemoryDb.getInstance(applicationContext).deleteCronJob(id)
                ReminderReceiver.scheduleNextAlarm(applicationContext)
                result.success(mapOf("ok" to ok, "id" to id))
            }

            // Deep Local ADB Control (127.0.0.1:5555 - No Root, No Shizuku)
            "getAdbStatus" -> runAsync { privilegedController.getStatus() }.invokeOnResult(result)
            "connectLocalAdb" -> runAsync { privilegedController.connectAndAuthorize() }.invokeOnResult(result)
            "grantSelfDeepPermissions" -> runAsync { privilegedController.grantSelfDeepPermissions() }.invokeOnResult(result)
            "toggleWifi" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                runAsync { privilegedController.toggleWifi(enabled) }.invokeOnResult(result)
            }
            "toggleMobileData" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                runAsync { privilegedController.toggleMobileData(enabled) }.invokeOnResult(result)
            }
            "toggleBluetooth" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                runAsync { privilegedController.toggleBluetooth(enabled) }.invokeOnResult(result)
            }
            "toggleAirplaneMode" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                runAsync { privilegedController.toggleAirplaneMode(enabled) }.invokeOnResult(result)
            }
            "toggleLocation" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                runAsync { privilegedController.toggleLocation(enabled) }.invokeOnResult(result)
            }
            "toggleDarkMode" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                runAsync { privilegedController.toggleDarkMode(enabled) }.invokeOnResult(result)
            }
            "setScreenTimeout" -> {
                val seconds = call.argument<Int>("seconds") ?: 60
                runAsync { privilegedController.setScreenTimeoutSeconds(seconds) }.invokeOnResult(result)
            }
            "controlStatusBar" -> {
                val action = call.argument<String>("action") ?: "expand_notifications"
                runAsync { privilegedController.controlStatusBar(action) }.invokeOnResult(result)
            }
            "forceStopApp" -> {
                val app = call.argument<String>("app") ?: ""
                runAsync { privilegedController.forceStopApp(app) }.invokeOnResult(result)
            }
            "runAdbShell" -> {
                val cmd = call.argument<String>("command") ?: ""
                runAsync { privilegedController.runShell(cmd) }.invokeOnResult(result)
            }
            "saveSecureSecrets" -> {
                val raw = call.argument<Map<*, *>>("secrets") ?: emptyMap<Any, Any>()
                val secrets = mutableMapOf<String, String>()
                for ((k, v) in raw) {
                    val key = k?.toString() ?: continue
                    secrets[key] = v?.toString() ?: ""
                }
                result.success(SecurePrefsStore.saveSecrets(applicationContext, secrets))
            }
            "loadSecureSecrets" -> {
                val rawKeys = call.argument<List<*>>("keys") ?: emptyList<Any>()
                val keys = rawKeys.mapNotNull { it?.toString() }
                result.success(SecurePrefsStore.loadSecrets(applicationContext, keys))
            }

            else -> result.notImplemented()
        }
    }

    private fun requestRuntimePermissions(result: MethodChannel.Result) {
        val needed = mutableListOf<String>()
        val perms = mutableListOf(
            Manifest.permission.RECORD_AUDIO,
            Manifest.permission.CAMERA,
            Manifest.permission.READ_CONTACTS,
            Manifest.permission.CALL_PHONE
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            perms.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        for (p in perms) {
            if (ContextCompat.checkSelfPermission(this, p) != PackageManager.PERMISSION_GRANTED) {
                needed.add(p)
            }
        }
        if (needed.isEmpty()) {
            result.success(deviceController.getPermissionStatus())
            return
        }
        pendingPermResult = result
        ActivityCompat.requestPermissions(this, needed.toTypedArray(), REQ_PERMISSIONS)
    }

    private class AsyncTaskWrapper(private val fn: () -> Map<String, Any?>) {
        fun invokeOnResult(result: MethodChannel.Result) {
            Thread {
                val res = try {
                    fn()
                } catch (t: Throwable) {
                    mapOf("ok" to false, "error" to (t.message ?: t.javaClass.simpleName))
                }
                Handler(Looper.getMainLooper()).post {
                    result.success(res)
                }
            }.start()
        }
    }

    private fun runAsync(fn: () -> Map<String, Any?>): AsyncTaskWrapper = AsyncTaskWrapper(fn)

    private fun withScreenReady(
        requireUnlock: Boolean,
        action: (screenOn: Boolean, unlocked: Boolean, note: String?) -> Unit
    ) {
        val screenOff = !ScreenWakeHelper.isScreenOn(applicationContext)
        val locked = ScreenWakeHelper.isDeviceLocked(applicationContext)
        if (!screenOff && (!requireUnlock || !locked)) {
            action(true, !locked, null)
            return
        }
        ScreenWakeHelper.ensureScreenReady(applicationContext, requireUnlock) { screenOn, unlocked, note ->
            mainHandler.post {
                action(screenOn, unlocked, note)
            }
        }
    }

    private fun requestDefaultAssistantRole(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                val rm = getSystemService(RoleManager::class.java)
                if (rm != null && rm.isRoleAvailable(RoleManager.ROLE_ASSISTANT) && !rm.isRoleHeld(RoleManager.ROLE_ASSISTANT)) {
                    pendingRoleResult = result
                    @Suppress("DEPRECATION")
                    startActivityForResult(rm.createRequestRoleIntent(RoleManager.ROLE_ASSISTANT), REQ_ASSISTANT_ROLE)
                    return
                }
            } catch (_: Throwable) {
            }
        }
        deviceController.openPermissionSettings("default_assistant")
        result.success(deviceController.isDefaultAssistant())
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_ASSISTANT_ROLE) {
            val isHeld = deviceController.isDefaultAssistant()
            if (!isHeld) {
                deviceController.openPermissionSettings("default_assistant")
            }
            pendingRoleResult?.success(isHeld)
            pendingRoleResult = null
        }
        if (requestCode == REQ_PICK_HANDOFF_FILE) {
            val pending = pendingPickResult
            pendingPickResult = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) {
                pending?.success(mapOf("ok" to false, "cancelled" to true))
                return
            }
            // Copy the picked file into the handoff folder on a worker
            // thread; the PC then downloads that copy.
            Thread {
                val out = copyPickedFileToHandoff(uri)
                mainHandler.post { pending?.success(out) }
            }.start()
        }
        if (requestCode == REQ_PICK_VISION_IMAGE) {
            val pending = pendingVisionPickResult
            pendingVisionPickResult = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) {
                pending?.success(mapOf("ok" to false, "cancelled" to true))
                return
            }
            Thread {
                val b64 = decodeSharedMediaToBase64(uri, "image/jpeg")
                val out: Map<String, Any?> = if (b64.isNullOrEmpty()) {
                    mapOf("ok" to false, "error" to "Photo padh nahi payi")
                } else {
                    mapOf("ok" to true, "base64" to b64)
                }
                mainHandler.post { pending?.success(out) }
            }.start()
        }
    }

    private fun copyPickedFileToHandoff(uri: Uri): Map<String, Any?> {
        return try {
            var displayName = "rose-file"
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val idx = cursor.getColumnIndex(
                    android.provider.OpenableColumns.DISPLAY_NAME
                )
                if (idx >= 0 && cursor.moveToFirst()) {
                    cursor.getString(idx)?.let { displayName = it }
                }
            }
            val safeName = displayName
                .substringAfterLast('/')
                .substringAfterLast('\\')
                .replace(Regex("[\\u0000-\\u001f\\u007f<>:\"|?*]"), "_")
                .trimStart('.', ' ')
                .ifEmpty { "rose-file" }
            val dir = deviceController.handoffDir()
            var target = java.io.File(dir, safeName)
            var n = 1
            while (target.exists()) {
                val dot = safeName.lastIndexOf('.')
                val renamed = if (dot > 0) {
                    safeName.substring(0, dot) + " ($n)" + safeName.substring(dot)
                } else {
                    "$safeName ($n)"
                }
                target = java.io.File(dir, renamed)
                n++
            }
            val input = contentResolver.openInputStream(uri)
                ?: return mapOf("ok" to false, "error" to "File padh nahi payi")
            input.use { ins ->
                target.outputStream().use { outs -> ins.copyTo(outs) }
            }
            mapOf(
                "ok" to true,
                "name" to target.name,
                "path" to target.absolutePath,
                "sizeBytes" to target.length()
            )
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to (t.message ?: "Copy fail ho gaya"))
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_PERMISSIONS) {
            pendingPermResult?.success(deviceController.getPermissionStatus())
            pendingPermResult = null
        }
    }

    private fun decodeSharedMediaToBase64(uri: Uri, mimeType: String): String? {
        return try {
            var bmp: Bitmap? = null
            if (mimeType == "application/pdf") {
                contentResolver.openFileDescriptor(uri, "r")?.use { pfd ->
                    PdfRenderer(pfd).use { renderer ->
                        if (renderer.pageCount > 0) {
                            renderer.openPage(0).use { page ->
                                val rendered = Bitmap.createBitmap(
                                    page.width.coerceAtLeast(1),
                                    page.height.coerceAtLeast(1),
                                    Bitmap.Config.ARGB_8888
                                )
                                rendered.eraseColor(Color.WHITE)
                                page.render(rendered, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                bmp = rendered
                            }
                        }
                    }
                }
            } else {
                contentResolver.openInputStream(uri)?.use { stream ->
                    bmp = BitmapFactory.decodeStream(stream)
                }
            }
            val rawBmp = bmp ?: return null
            val maxDim = 1024
            val w = rawBmp.width
            val h = rawBmp.height
            val scaled = if (w > maxDim || h > maxDim) {
                val ratio = maxDim.toFloat() / maxOf(w, h).toFloat()
                Bitmap.createScaledBitmap(
                    rawBmp,
                    (w * ratio).toInt().coerceAtLeast(1),
                    (h * ratio).toInt().coerceAtLeast(1),
                    true
                )
            } else {
                rawBmp
            }
            val baos = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, 76, baos)
            if (scaled !== rawBmp) scaled.recycle()
            rawBmp.recycle()
            Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP)
        } catch (_: Throwable) {
            null
        }
    }

    private fun runBiometricAuth(reason: String, result: MethodChannel.Result) {
        mainHandler.post {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                try {
                    val canAuth = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        val bm = getSystemService(BiometricManager::class.java)
                        bm?.canAuthenticate(
                            BiometricManager.Authenticators.BIOMETRIC_WEAK or
                                BiometricManager.Authenticators.DEVICE_CREDENTIAL
                        ) == BiometricManager.BIOMETRIC_SUCCESS
                    } else {
                        true
                    }
                    if (!canAuth) {
                        showConfirmFallbackDialog(reason, result)
                        return@post
                    }

                    val builder = BiometricPrompt.Builder(this)
                        .setTitle("Rose Security Gate")
                        .setSubtitle("Financial / UPI action verification")
                        .setDescription(reason)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        builder.setAllowedAuthenticators(
                            BiometricManager.Authenticators.BIOMETRIC_WEAK or
                                BiometricManager.Authenticators.DEVICE_CREDENTIAL
                        )
                    } else {
                        builder.setNegativeButton("Cancel", mainExecutor) { _, _ ->
                            result.success(mapOf("ok" to false, "error" to "Cancelled by user"))
                        }
                    }

                    val signal = CancellationSignal()
                    val prompt = builder.build()
                    prompt.authenticate(
                        signal,
                        mainExecutor,
                        object : BiometricPrompt.AuthenticationCallback() {
                            override fun onAuthenticationSucceeded(authResult: BiometricPrompt.AuthenticationResult?) {
                                CredentialVault.markBiometricVerified()
                                result.success(mapOf("ok" to true, "authenticated" to true))
                            }

                            override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                                result.success(
                                    mapOf(
                                        "ok" to false,
                                        "error" to (errString?.toString() ?: "Auth error ($errorCode)")
                                    )
                                )
                            }
                        }
                    )
                    return@post
                } catch (_: Throwable) {
                }
            }
            showConfirmFallbackDialog(reason, result)
        }
    }

    private fun showConfirmFallbackDialog(reason: String, result: MethodChannel.Result) {
        AlertDialog.Builder(this)
            .setTitle("Rose Security Gate")
            .setMessage(reason)
            .setPositiveButton("Allow") { _, _ ->
                result.success(mapOf("ok" to true, "authenticated" to true))
            }
            .setNegativeButton("Cancel") { _, _ ->
                result.success(mapOf("ok" to false, "error" to "Cancelled by user"))
            }
            .setCancelable(false)
            .show()
    }

    override fun onDestroy() {
        try {
            offlineSpeech.shutdown()
        } catch (_: Throwable) {
        }
        cameraStreamer.stop()
        audioEngine.stop()
        AgentAccessibilityService.onStatusChanged = null
        AgentForegroundService.onStopSignal = null
        AgentForegroundService.onWakeWordDetected = null
        AgentForegroundService.onScreenOffWhileLive = null
        super.onDestroy()
    }
}
