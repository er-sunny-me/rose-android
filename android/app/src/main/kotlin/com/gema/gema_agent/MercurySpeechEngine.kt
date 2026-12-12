package com.gema.gema_agent

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale

/**
 * Phone STT/TTS for Mercury Voice. Mercury is a text model, so the
 * phone recognises speech and speaks replies; Dart runs the brain
 * in between. Events go to [emit] as maps:
 *  speech_result {text, final} / speech_error {error} /
 *  tts_done / tts_error.
 * All recognizer/TTS calls happen on the main thread.
 */
class MercurySpeechEngine(
    private val context: Context,
    private val emit: (Map<String, Any?>) -> Unit
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var pendingSpeak: Pair<String, String>? = null

    fun startListening(localeTag: String) {
        mainHandler.post {
            AgentForegroundService.pauseWakeWord()
            if (!SpeechRecognizer.isRecognitionAvailable(context)) {
                emit(mapOf("type" to "speech_error", "error" to "unavailable"))
                return@post
            }
            destroyRecognizer()
            val rec = SpeechRecognizer.createSpeechRecognizer(context)
            recognizer = rec
            rec.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onEvent(eventType: Int, params: Bundle?) {}

                override fun onPartialResults(partialResults: Bundle?) {
                    val text = partialResults
                        ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?.firstOrNull().orEmpty()
                    if (text.isNotBlank()) {
                        emit(
                            mapOf(
                                "type" to "speech_result",
                                "text" to text,
                                "final" to false
                            )
                        )
                    }
                }

                override fun onResults(results: Bundle?) {
                    val text = results
                        ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?.firstOrNull().orEmpty()
                    emit(
                        mapOf(
                            "type" to "speech_result",
                            "text" to text,
                            "final" to true
                        )
                    )
                }

                override fun onError(error: Int) {
                    val name = when (error) {
                        SpeechRecognizer.ERROR_NO_MATCH -> "no_match"
                        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "timeout"
                        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "busy"
                        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS ->
                            "permission"
                        SpeechRecognizer.ERROR_NETWORK,
                        SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "network"
                        SpeechRecognizer.ERROR_AUDIO -> "audio"
                        else -> "error_$error"
                    }
                    emit(mapOf("type" to "speech_error", "error" to name))
                }
            })
            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(
                    RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                    RecognizerIntent.LANGUAGE_MODEL_FREE_FORM
                )
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, localeTag)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                putExtra(
                    RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS,
                    1500L
                )
            }
            try {
                rec.startListening(intent)
            } catch (e: Exception) {
                emit(mapOf("type" to "speech_error", "error" to "busy"))
            }
        }
    }

    fun stopListening() {
        mainHandler.post { destroyRecognizer() }
    }

    private fun destroyRecognizer() {
        try {
            recognizer?.cancel()
        } catch (_: Exception) {
        }
        try {
            recognizer?.destroy()
        } catch (_: Exception) {
        }
        recognizer = null
    }

    fun speak(text: String, localeTag: String) {
        mainHandler.post {
            val engine = tts
            if (engine == null || !ttsReady) {
                pendingSpeak = text to localeTag
                if (engine == null) initTts()
                return@post
            }
            speakNow(engine, text, localeTag)
        }
    }

    private fun initTts() {
        tts = TextToSpeech(context) { status ->
            mainHandler.post {
                ttsReady = status == TextToSpeech.SUCCESS
                val engine = tts
                if (ttsReady && engine != null) {
                    engine.setOnUtteranceProgressListener(
                        object : UtteranceProgressListener() {
                            override fun onStart(utteranceId: String?) {}
                            override fun onDone(utteranceId: String?) {
                                emit(mapOf("type" to "tts_done"))
                            }

                            @Deprecated("Deprecated in Java")
                            override fun onError(utteranceId: String?) {
                                emit(mapOf("type" to "tts_error"))
                            }

                            override fun onError(
                                utteranceId: String?,
                                errorCode: Int
                            ) {
                                emit(mapOf("type" to "tts_error"))
                            }
                        }
                    )
                    val pending = pendingSpeak
                    pendingSpeak = null
                    if (pending != null) {
                        speakNow(engine, pending.first, pending.second)
                    }
                } else {
                    pendingSpeak = null
                    emit(mapOf("type" to "tts_error"))
                }
            }
        }
    }

    private fun speakNow(engine: TextToSpeech, text: String, localeTag: String) {
        val locale = Locale.forLanguageTag(localeTag)
        val langResult = engine.setLanguage(locale)
        if (langResult == TextToSpeech.LANG_MISSING_DATA ||
            langResult == TextToSpeech.LANG_NOT_SUPPORTED
        ) {
            // Hinglish text still speaks (accented) on the default voice;
            // failing the turn would be worse.
            engine.setLanguage(Locale.getDefault())
        }
        val result = engine.speak(
            text,
            TextToSpeech.QUEUE_FLUSH,
            null,
            "mercury_voice_${System.currentTimeMillis()}"
        )
        if (result == TextToSpeech.ERROR) {
            emit(mapOf("type" to "tts_error"))
        }
    }

    fun stopSpeaking() {
        mainHandler.post {
            pendingSpeak = null
            try {
                tts?.stop()
            } catch (_: Exception) {
            }
        }
    }

    fun shutdown() {
        mainHandler.post {
            destroyRecognizer()
            try {
                tts?.stop()
                tts?.shutdown()
            } catch (_: Exception) {
            }
            tts = null
            ttsReady = false
            AgentForegroundService.resumeWakeWordIfEnabled()
        }
    }
}
