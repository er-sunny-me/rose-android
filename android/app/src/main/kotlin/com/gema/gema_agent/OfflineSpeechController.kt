package com.gema.gema_agent

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Offline Hinglish speech plumbing (Update 3).
 *
 * Recognition uses the phone's built-in recognizer — on-device first
 * (API 31+ createOnDeviceSpeechRecognizer when available), otherwise the
 * regular recognizer with EXTRA_PREFER_OFFLINE — always asking for hi-IN.
 * No model is bundled in the APK; the Hindi offline language pack is the
 * one the phone already uses for Hindi voice typing. On API 33+ a missing
 * pack is detected via checkRecognitionSupport and its download is
 * triggered instead of failing silently.
 *
 * Speech output is Android TextToSpeech, hi-IN with en-IN/default
 * fallback. Everything is try/catch guarded: OEM recognizer/TTS variance
 * must degrade to a clear Hinglish message, never a crash.
 */
class OfflineSpeechController(private val context: Context) {

    private val mainHandler = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null
    private var pendingResult: MethodChannel.Result? = null
    private var recognizerMode: String = "unknown"
    private var timeoutRunnable: Runnable? = null

    private var tts: TextToSpeech? = null
    private var ttsReady: Boolean = false
    private var ttsLanguage: String = "unknown"
    private var pendingSpeakText: String? = null

    // ---- Connectivity ---------------------------------------------------

    fun connectivityStatus(): Map<String, Any?> {
        return try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE)
                as ConnectivityManager
            val caps = cm.getNetworkCapabilities(cm.activeNetwork)
            val hasInternet = caps?.hasCapability(
                NetworkCapabilities.NET_CAPABILITY_INTERNET
            ) == true
            val validated = caps?.hasCapability(
                NetworkCapabilities.NET_CAPABILITY_VALIDATED
            ) == true
            val airplane = try {
                Settings.Global.getInt(
                    context.contentResolver,
                    Settings.Global.AIRPLANE_MODE_ON,
                    0
                ) == 1
            } catch (_: Throwable) {
                false
            }
            mapOf(
                "ok" to true,
                "isOnline" to (hasInternet && !airplane),
                "validated" to validated,
                "airplaneMode" to airplane,
                "wifi" to (caps?.hasTransport(
                    NetworkCapabilities.TRANSPORT_WIFI
                ) == true),
                "cellular" to (caps?.hasTransport(
                    NetworkCapabilities.TRANSPORT_CELLULAR
                ) == true)
            )
        } catch (e: Throwable) {
            mapOf("ok" to false, "isOnline" to false, "error" to e.message)
        }
    }

    private fun isOnlineNow(): Boolean =
        connectivityStatus()["isOnline"] == true

    fun speechStatus(): Map<String, Any?> {
        val recognitionAvailable = try {
            SpeechRecognizer.isRecognitionAvailable(context)
        } catch (_: Throwable) {
            false
        }
        val onDeviceAvailable = try {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                SpeechRecognizer.isOnDeviceRecognitionAvailable(context)
        } catch (_: Throwable) {
            false
        }
        return mapOf(
            "ok" to true,
            "recognitionAvailable" to recognitionAvailable,
            "onDeviceRecognitionAvailable" to onDeviceAvailable,
            "ttsReady" to ttsReady,
            "ttsLanguage" to ttsLanguage,
            "sdkInt" to Build.VERSION.SDK_INT
        )
    }

    // ---- Speech recognition ---------------------------------------------

    private fun recognizerIntent(): Intent =
        Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM
            )
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, "hi-IN")
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, "hi-IN")
            putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
            putExtra(
                RecognizerIntent.EXTRA_CALLING_PACKAGE,
                context.packageName
            )
        }

    fun startListening(result: MethodChannel.Result) {
        mainHandler.post {
            try {
                if (pendingResult != null) {
                    result.success(
                        errorMap(
                            "recognizer_busy",
                            "Main pehle se sun rahi hoon — ek second ruko."
                        )
                    )
                    return@post
                }
                val available = try {
                    SpeechRecognizer.isRecognitionAvailable(context)
                } catch (_: Throwable) {
                    false
                }
                if (!available) {
                    result.success(
                        errorMap(
                            "recognizer_unavailable",
                            "Is phone par speech recognition available nahi " +
                                "hai. Neeche type karke command de sakte ho — " +
                                "offline commands type se bhi chalte hain."
                        )
                    )
                    return@post
                }
                pendingResult = result
                maybeCheckLanguagePackThenStart()
            } catch (e: Throwable) {
                completePending(
                    errorMap(
                        "recognizer_error",
                        "Sunne me dikkat aayi (${e.message}). Type karke " +
                            "command de do, offline chalega."
                    )
                )
            }
        }
    }

    /**
     * API 33+: if the hi-IN on-device pack is supported but not installed,
     * trigger its download. Offline with no pack = clear message (text
     * input still works); online with no pack = proceed with the regular
     * recognizer and say so in the result mode.
     */
    private fun maybeCheckLanguagePackThenStart() {
        val onDevice = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && try {
            SpeechRecognizer.isOnDeviceRecognitionAvailable(context)
        } catch (_: Throwable) {
            false
        }
        if (!onDevice || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            startRecognizer(onDevice)
            return
        }
        try {
            val probe = createRecognizer(onDevice = true)
                ?: run {
                    startRecognizer(false)
                    return
                }
            probe.checkRecognitionSupport(
                recognizerIntent(),
                ContextCompat.getMainExecutor(context),
                object : RecognitionSupportCallback {
                    override fun onSupportResult(support: RecognitionSupport) {
                        try {
                            val installed = support.installedOnDeviceLanguages
                                .any { it.startsWith("hi", ignoreCase = true) }
                            if (installed) {
                                recognizer = probe
                                beginListening(onDevice = true)
                                return
                            }
                            val supported = (
                                support.supportedOnDeviceLanguages +
                                    support.pendingOnDeviceLanguages
                                ).any { it.startsWith("hi", ignoreCase = true) }
                            if (supported) {
                                try {
                                    probe.triggerModelDownload(recognizerIntent())
                                } catch (_: Throwable) {
                                }
                            }
                            destroyRecognizer(probe)
                            if (isOnlineNow()) {
                                recognizerMode = "online-fallback"
                                startRecognizer(onDevice = false)
                            } else {
                                completePending(
                                    errorMap(
                                        "language_pack_missing",
                                        "Is phone par Hindi offline voice pack " +
                                            "installed nahi hai, isliye airplane " +
                                            "mode me main sun nahi sakti. Internet " +
                                            "on karke Google voice typing settings " +
                                            "me Hindi offline pack download karo" +
                                            if (supported) {
                                                " — download shuru kar diya hai."
                                            } else {
                                                "."
                                            } +
                                            " Tab tak neeche type karke offline " +
                                            "command de sakte ho."
                                    )
                                )
                            }
                        } catch (_: Throwable) {
                            startRecognizer(onDevice)
                        }
                    }

                    override fun onError(error: Int) {
                        destroyRecognizer(probe)
                        startRecognizer(onDevice)
                    }
                }
            )
        } catch (_: Throwable) {
            startRecognizer(onDevice)
        }
    }

    private fun createRecognizer(onDevice: Boolean): SpeechRecognizer? {
        return try {
            if (onDevice && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
            } else {
                SpeechRecognizer.createSpeechRecognizer(context)
            }
        } catch (_: Throwable) {
            // Some OEMs throw synchronously when no on-device recognizer
            // exists even after the availability check.
            try {
                SpeechRecognizer.createSpeechRecognizer(context)
            } catch (_: Throwable) {
                null
            }
        }
    }

    private fun startRecognizer(onDevice: Boolean) {
        val created = createRecognizer(onDevice)
        if (created == null) {
            completePending(
                errorMap(
                    "recognizer_unavailable",
                    "Speech recognizer start nahi hua. Type karke command " +
                        "de do — offline commands type se bhi chalte hain."
                )
            )
            return
        }
        recognizer = created
        beginListening(onDevice)
    }

    private fun beginListening(onDevice: Boolean) {
        val active = recognizer ?: run {
            completePending(
                errorMap("recognizer_unavailable", "Recognizer ready nahi hai.")
            )
            return
        }
        if (recognizerMode != "online-fallback") {
            recognizerMode = if (onDevice) "on-device" else "prefer-offline"
        }
        try {
            active.setRecognitionListener(listener)
            active.startListening(recognizerIntent())
            timeoutRunnable?.let { mainHandler.removeCallbacks(it) }
            val timeout = Runnable {
                try {
                    recognizer?.cancel()
                } catch (_: Throwable) {
                }
                completePending(
                    errorMap(
                        "speech_timeout",
                        "Kuch suna nahi. Mic ke paas bolkar dobara try karo, " +
                            "ya type kar do."
                    )
                )
            }
            timeoutRunnable = timeout
            mainHandler.postDelayed(timeout, 20_000)
        } catch (e: Throwable) {
            completePending(
                errorMap(
                    "recognizer_error",
                    "Sunna start nahi hua (${e.message}). Type karke try karo."
                )
            )
        }
    }

    private val listener = object : RecognitionListener {
        override fun onReadyForSpeech(params: Bundle?) {}
        override fun onBeginningOfSpeech() {}
        override fun onRmsChanged(rmsdB: Float) {}
        override fun onBufferReceived(buffer: ByteArray?) {}
        override fun onEndOfSpeech() {}
        override fun onPartialResults(partialResults: Bundle?) {}
        override fun onEvent(eventType: Int, params: Bundle?) {}

        override fun onResults(results: Bundle?) {
            val alternatives = try {
                results?.getStringArrayList(
                    SpeechRecognizer.RESULTS_RECOGNITION
                )?.filter { it.isNotBlank() } ?: emptyList()
            } catch (_: Throwable) {
                emptyList()
            }
            if (alternatives.isEmpty()) {
                completePending(
                    errorMap(
                        "no_match",
                        "Samajh nahi aaya. Dobara bolo ya type kar do — " +
                            "example: \"torch jalao\"."
                    )
                )
                return
            }
            completePending(
                mapOf(
                    "ok" to true,
                    "text" to alternatives.first(),
                    "alternatives" to alternatives,
                    "recognizerMode" to recognizerMode,
                    "language" to "hi-IN"
                )
            )
        }

        override fun onError(error: Int) {
            val (code, message) = when (error) {
                SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS ->
                    "mic_permission" to
                        "Mic permission nahi hai. Permissions tab se mic " +
                        "allow karo, ya type karke command do."
                SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
                SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ->
                    "language_pack_missing" to
                        "Hindi offline voice pack is phone par available " +
                        "nahi hai. Internet on karke Google voice typing " +
                        "settings me Hindi pack download karo. Tab tak " +
                        "type karke offline command de sakte ho."
                SpeechRecognizer.ERROR_NETWORK,
                SpeechRecognizer.ERROR_NETWORK_TIMEOUT,
                SpeechRecognizer.ERROR_SERVER,
                SpeechRecognizer.ERROR_SERVER_DISCONNECTED ->
                    "network_needed" to
                        "Is phone ka recognizer internet maang raha hai — " +
                        "Hindi offline pack installed nahi lagta. Pack " +
                        "download karne ke baad airplane mode me bhi " +
                        "sunungi. Abhi type karke command de do."
                SpeechRecognizer.ERROR_SPEECH_TIMEOUT,
                SpeechRecognizer.ERROR_NO_MATCH ->
                    "no_match" to
                        "Kuch samajh nahi aaya. Dobara bolo ya type kar " +
                        "do — example: \"torch jalao\"."
                SpeechRecognizer.ERROR_RECOGNIZER_BUSY,
                SpeechRecognizer.ERROR_TOO_MANY_REQUESTS ->
                    "recognizer_busy" to
                        "Recognizer busy hai — ek second ruk kar dobara bolo."
                else ->
                    "recognizer_error" to
                        "Sunne me dikkat aayi (error $error). Type karke " +
                        "command de do, offline chalega."
            }
            completePending(errorMap(code, message))
        }
    }

    fun stopListening() {
        mainHandler.post {
            try {
                recognizer?.stopListening()
            } catch (_: Throwable) {
            }
            try {
                recognizer?.cancel()
            } catch (_: Throwable) {
            }
            completePending(
                errorMap("cancelled", "Sunna band kar diya.")
            )
        }
    }

    private fun completePending(payload: Map<String, Any?>) {
        timeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        timeoutRunnable = null
        val pending = pendingResult
        pendingResult = null
        recognizer?.let { destroyRecognizer(it) }
        recognizer = null
        recognizerMode = "unknown"
        try {
            pending?.success(payload)
        } catch (_: Throwable) {
        }
    }

    private fun destroyRecognizer(target: SpeechRecognizer) {
        try {
            target.cancel()
        } catch (_: Throwable) {
        }
        try {
            target.destroy()
        } catch (_: Throwable) {
        }
    }

    private fun errorMap(code: String, message: String): Map<String, Any?> =
        mapOf(
            "ok" to false,
            "errorCode" to code,
            "error" to message,
            "recognizerMode" to recognizerMode
        )

    // ---- Text to speech ---------------------------------------------------

    fun speak(text: String): Map<String, Any?> {
        val clean = text.trim()
        if (clean.isEmpty()) return mapOf("ok" to false, "error" to "empty")
        return try {
            ensureTts()
            val engine = tts
            if (engine != null && ttsReady) {
                val rc = engine.speak(
                    clean,
                    TextToSpeech.QUEUE_FLUSH,
                    null,
                    "rose-offline-${System.currentTimeMillis()}"
                )
                mapOf(
                    "ok" to (rc == TextToSpeech.SUCCESS),
                    "language" to ttsLanguage,
                    "queued" to false
                )
            } else {
                pendingSpeakText = clean
                mapOf(
                    "ok" to true,
                    "language" to ttsLanguage,
                    "queued" to true
                )
            }
        } catch (e: Throwable) {
            mapOf("ok" to false, "error" to e.message)
        }
    }

    private fun ensureTts() {
        if (tts != null) return
        try {
            tts = TextToSpeech(context) { status ->
                mainHandler.post {
                    try {
                        if (status == TextToSpeech.SUCCESS) {
                            val engine = tts
                            if (engine != null) {
                                ttsLanguage = pickTtsLanguage(engine)
                                ttsReady = true
                                val queued = pendingSpeakText
                                pendingSpeakText = null
                                if (!queued.isNullOrBlank()) {
                                    engine.speak(
                                        queued,
                                        TextToSpeech.QUEUE_FLUSH,
                                        null,
                                        "rose-offline-queued"
                                    )
                                }
                            }
                        } else {
                            ttsReady = false
                            pendingSpeakText = null
                        }
                    } catch (_: Throwable) {
                        ttsReady = false
                    }
                }
            }
        } catch (_: Throwable) {
            tts = null
            ttsReady = false
        }
    }

    private fun pickTtsLanguage(engine: TextToSpeech): String {
        val candidates = listOf(
            Locale("hi", "IN"),
            Locale("en", "IN"),
            Locale.getDefault()
        )
        for (locale in candidates) {
            try {
                val rc = engine.setLanguage(locale)
                if (rc != TextToSpeech.LANG_MISSING_DATA &&
                    rc != TextToSpeech.LANG_NOT_SUPPORTED
                ) {
                    return locale.toLanguageTag()
                }
            } catch (_: Throwable) {
            }
        }
        return "default"
    }

    fun stopSpeaking() {
        try {
            pendingSpeakText = null
            tts?.stop()
        } catch (_: Throwable) {
        }
    }

    fun shutdown() {
        mainHandler.post {
            try {
                recognizer?.cancel()
                recognizer?.destroy()
            } catch (_: Throwable) {
            }
            recognizer = null
            pendingResult = null
            try {
                tts?.stop()
                tts?.shutdown()
            } catch (_: Throwable) {
            }
            tts = null
            ttsReady = false
        }
    }
}
