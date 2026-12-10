package com.gema.gema_agent

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioRecordingConfiguration
import android.media.MediaRecorder
import android.os.Build
import android.os.Process
import android.util.Log
import androidx.core.content.ContextCompat
import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import java.io.File
import java.nio.FloatBuffer
import java.util.Collections
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs

class HeyRoseWakeWordEngine(
    private val context: Context,
    private val onWakeDetected: (Float) -> Unit
) {
    companion object {
        private const val TAG = "HeyRoseWakeWord"
        private const val SAMPLE_RATE = 16000
        private const val CHUNK_SAMPLES = 1280
        private const val CONTEXT_SAMPLES = 480 // 160 * 3
        private const val MEL_FRAMES = 76
        private const val MEL_BINS = 32
        private const val MEL_NEW_FRAMES = 8
        private const val EMB_DIM = 96
        private const val FEAT_FRAMES = 16
        private const val COOLDOWN_MS = 3000L

        private val ASSET_FILES = listOf(
            "melspectrogram.onnx",
            "embedding_model.onnx",
            "hey_rose.onnx",
            "hey_rose.onnx.data"
        )
    }

    private val running = AtomicBoolean(false)
    private val needsAudioRestart = AtomicBoolean(false)
    private var workerThread: Thread? = null
    @Volatile
    private var audioRecord: AudioRecord? = null
    @Volatile
    private var silencedSinceMs: Long = 0L
    private var recordingCallback: Any? = null

    @Volatile
    var threshold: Float = 0.40f

    @Volatile
    private var ortEnv: OrtEnvironment? = null
    private var melSession: OrtSession? = null
    private var embSession: OrtSession? = null
    private var wakeSession: OrtSession? = null

    fun isRunning(): Boolean = running.get()

    fun ensureActiveOrRestart() {
        if (!running.get()) return
        val rec = audioRecord
        if (rec == null || rec.recordingState != AudioRecord.RECORDSTATE_RECORDING || silencedSinceMs > 0L) {
            needsAudioRestart.set(true)
        }
    }

    @SuppressLint("MissingPermission")
    private fun createAudioRecord(): AudioRecord? {
        val minBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        )
        val bufBytes = maxOf(minBuf * 2, CHUNK_SAMPLES * 2 * 4)
        val sources = listOf(
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
            MediaRecorder.AudioSource.MIC
        )
        for (src in sources) {
            try {
                val candidate = AudioRecord(
                    src,
                    SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    bufBytes
                )
                if (candidate.state == AudioRecord.STATE_INITIALIZED) {
                    return candidate
                } else {
                    candidate.release()
                }
            } catch (_: Throwable) {
            }
        }
        return null
    }

    private fun registerSilencedWatcher(sessionId: Int) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        unregisterSilencedWatcher()
        try {
            val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val cb = object : AudioManager.AudioRecordingCallback() {
                override fun onRecordingConfigChanged(configs: MutableList<AudioRecordingConfiguration>?) {
                    val mine = configs?.firstOrNull { it.clientAudioSessionId == sessionId }
                    if (mine != null && mine.isClientSilenced) {
                        if (silencedSinceMs == 0L) {
                            silencedSinceMs = System.currentTimeMillis()
                        }
                    } else {
                        silencedSinceMs = 0L
                    }
                }
            }
            am.registerAudioRecordingCallback(cb, null)
            recordingCallback = cb
        } catch (_: Throwable) {
        }
    }

    private fun unregisterSilencedWatcher() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val cb = recordingCallback as? AudioManager.AudioRecordingCallback ?: return
        recordingCallback = null
        try {
            val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            am.unregisterAudioRecordingCallback(cb)
        } catch (_: Throwable) {
        }
        silencedSinceMs = 0L
    }

    @Synchronized
    fun start(): Boolean {
        if (running.get()) return true
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO)
            != PackageManager.PERMISSION_GRANTED
        ) {
            Log.w(TAG, "RECORD_AUDIO permission missing; cannot start wake word.")
            return false
        }

        if (!ensureModelsLoaded()) return false

        val rec = createAudioRecord()
        if (rec == null) {
            Log.e(TAG, "Failed to initialize AudioRecord for wake word.")
            return false
        }

        audioRecord = rec
        needsAudioRestart.set(false)
        registerSilencedWatcher(rec.audioSessionId)
        running.set(true)
        workerThread = Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            runInferenceLoop()
        }, "HeyRoseWakeThread").apply { start() }
        Log.i(TAG, "Hey Rose wake word listener started (threshold=$threshold)")
        return true
    }

    @Synchronized
    fun stop() {
        running.set(false)
        needsAudioRestart.set(false)
        unregisterSilencedWatcher()
        try {
            audioRecord?.stop()
        } catch (_: Throwable) {
        }
        try {
            audioRecord?.release()
        } catch (_: Throwable) {
        }
        audioRecord = null
        try {
            workerThread?.join(500)
        } catch (_: Throwable) {
        }
        workerThread = null
    }

    @Synchronized
    fun release() {
        stop()
        try {
            melSession?.close()
            embSession?.close()
            wakeSession?.close()
        } catch (_: Throwable) {
        }
        melSession = null
        embSession = null
        wakeSession = null
    }

    private fun ensureModelsLoaded(): Boolean {
        if (melSession != null && embSession != null && wakeSession != null) return true
        return try {
            val dir = File(context.filesDir, "wakeword").apply { mkdirs() }
            for (name in ASSET_FILES) {
                val dst = File(dir, name)
                context.assets.open("wakeword/$name").use { inp ->
                    val expected = inp.available().toLong()
                    if (!dst.exists() || dst.length() == 0L || (expected > 0 && abs(dst.length() - expected) > 16)) {
                        dst.outputStream().use { out -> inp.copyTo(out) }
                    }
                }
            }

            val env = ortEnv ?: OrtEnvironment.getEnvironment().also { ortEnv = it }
            val opts = OrtSession.SessionOptions().apply {
                setIntraOpNumThreads(1)
                setInterOpNumThreads(1)
            }
            melSession = env.createSession(File(dir, "melspectrogram.onnx").absolutePath, opts)
            embSession = env.createSession(File(dir, "embedding_model.onnx").absolutePath, opts)
            wakeSession = env.createSession(File(dir, "hey_rose.onnx").absolutePath, opts)
            true
        } catch (t: Throwable) {
            Log.e(TAG, "Failed to load wake word ONNX models: ${t.message}", t)
            false
        }
    }

    private fun runInferenceLoop() {
        val env = ortEnv ?: return
        val mSess = melSession ?: return
        val eSess = embSession ?: return
        val wSess = wakeSession ?: return

        val melInputName = mSess.inputNames.firstOrNull() ?: "input"
        val embInputName = eSess.inputNames.firstOrNull() ?: "input_1"
        val wakeInputName = wSess.inputNames.firstOrNull() ?: "x"

        val pcmShorts = ShortArray(CHUNK_SAMPLES)
        val pcmContext = FloatArray(CONTEXT_SAMPLES) // trailing 480 samples
        val melCombined = FloatArray(CONTEXT_SAMPLES + CHUNK_SAMPLES) // 1760 samples
        val melBuffer = FloatArray(MEL_FRAMES * MEL_BINS) { 1.0f } // 76 x 32
        val featBuffer = FloatArray(FEAT_FRAMES * EMB_DIM) // 16 x 96

        var warmupEmbeddings = 0
        var lastTriggerMs = 0L

        while (running.get()) {
            val rec = audioRecord ?: createAudioRecord()?.also {
                audioRecord = it
                registerSilencedWatcher(it.audioSessionId)
            }
            if (rec == null) {
                try {
                    Thread.sleep(600L)
                } catch (_: InterruptedException) {
                    break
                }
                continue
            }

            try {
                if (rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                    rec.startRecording()
                }
            } catch (t: Throwable) {
                Log.w(TAG, "AudioRecord startRecording failed, retrying: ${t.message}")
                try {
                    rec.release()
                } catch (_: Throwable) {
                }
                if (audioRecord === rec) audioRecord = null
                try {
                    Thread.sleep(500L)
                } catch (_: InterruptedException) {
                    break
                }
                continue
            }

            var consecutiveBadReads = 0
            while (running.get() && !needsAudioRestart.get()) {
                val silMs = silencedSinceMs
                if (silMs > 0L && System.currentTimeMillis() - silMs >= 1600L) {
                    Log.w(TAG, "AudioRecord silenced by policy; restarting capture.")
                    needsAudioRestart.set(true)
                    break
                }

                var readTotal = 0
                while (readTotal < CHUNK_SAMPLES && running.get() && !needsAudioRestart.get()) {
                    val n = try {
                        rec.read(pcmShorts, readTotal, CHUNK_SAMPLES - readTotal)
                    } catch (_: Throwable) {
                        -1
                    }
                    if (n <= 0) break
                    readTotal += n
                }
                if (!running.get()) break
                if (readTotal < CHUNK_SAMPLES) {
                    consecutiveBadReads++
                    try {
                        Thread.sleep(45L)
                    } catch (_: InterruptedException) {
                        break
                    }
                    if (consecutiveBadReads >= 12) {
                        Log.w(TAG, "AudioRecord stalled ($consecutiveBadReads errors); reopening mic.")
                        needsAudioRestart.set(true)
                        break
                    }
                    continue
                }
                consecutiveBadReads = 0

            // Assemble [prev 480 samples, new 1280 samples] as float32 in int16 scale
            System.arraycopy(pcmContext, 0, melCombined, 0, CONTEXT_SAMPLES)
            for (i in 0 until CHUNK_SAMPLES) {
                melCombined[CONTEXT_SAMPLES + i] = pcmShorts[i].toFloat()
            }
            System.arraycopy(
                melCombined,
                melCombined.size - CONTEXT_SAMPLES,
                pcmContext,
                0,
                CONTEXT_SAMPLES
            )

            try {
                // 1. Run melspectrogram.onnx -> [1, 1, 8, 32]
                val melShape = longArrayOf(1, melCombined.size.toLong())
                val newMelFloats = FloatArray(MEL_NEW_FRAMES * MEL_BINS)
                OnnxTensor.createTensor(env, FloatBuffer.wrap(melCombined), melShape).use { inTensor ->
                    mSess.run(Collections.singletonMap(melInputName, inTensor)).use { res ->
                        val outTensor = res[0] as OnnxTensor
                        val fb = outTensor.floatBuffer
                        val take = minOf(newMelFloats.size, fb.remaining())
                        fb.get(newMelFloats, 0, take)
                    }
                }
                for (i in newMelFloats.indices) {
                    newMelFloats[i] = newMelFloats[i] / 10.0f + 2.0f
                }

                // Shift melBuffer left by 8 frames (256 floats) & append
                val shiftMel = MEL_NEW_FRAMES * MEL_BINS
                System.arraycopy(melBuffer, shiftMel, melBuffer, 0, melBuffer.size - shiftMel)
                System.arraycopy(newMelFloats, 0, melBuffer, melBuffer.size - shiftMel, shiftMel)

                // 2. Run embedding_model.onnx: [1, 76, 32, 1] -> [96]
                val embShape = longArrayOf(1, MEL_FRAMES.toLong(), MEL_BINS.toLong(), 1)
                val newEmb = FloatArray(EMB_DIM)
                OnnxTensor.createTensor(env, FloatBuffer.wrap(melBuffer), embShape).use { embIn ->
                    eSess.run(Collections.singletonMap(embInputName, embIn)).use { res ->
                        val outTensor = res[0] as OnnxTensor
                        val fb = outTensor.floatBuffer
                        val take = minOf(EMB_DIM, fb.remaining())
                        fb.get(newEmb, 0, take)
                    }
                }

                // Shift featBuffer left by 1 frame (96 floats) & append
                System.arraycopy(featBuffer, EMB_DIM, featBuffer, 0, featBuffer.size - EMB_DIM)
                System.arraycopy(newEmb, 0, featBuffer, featBuffer.size - EMB_DIM, EMB_DIM)
                if (warmupEmbeddings < FEAT_FRAMES) {
                    warmupEmbeddings++
                    continue
                }

                // 3. Run hey_rose.onnx: [1, 16, 96] -> scalar probability
                val wakeShape = longArrayOf(1, FEAT_FRAMES.toLong(), EMB_DIM.toLong())
                var score = 0.0f
                OnnxTensor.createTensor(env, FloatBuffer.wrap(featBuffer), wakeShape).use { wIn ->
                    wSess.run(Collections.singletonMap(wakeInputName, wIn)).use { res ->
                        val outTensor = res[0] as OnnxTensor
                        val fb = outTensor.floatBuffer
                        if (fb.hasRemaining()) {
                            score = fb.get()
                        }
                    }
                }

                if (score >= threshold) {
                    val now = System.currentTimeMillis()
                    if (now - lastTriggerMs >= COOLDOWN_MS) {
                        lastTriggerMs = now
                        // Reset warmup slightly so trailing word tail doesn't double-fire
                        warmupEmbeddings = 0
                        Log.i(TAG, "Hey Rose detected! score=$score")
                        onWakeDetected(score)
                    }
                }
            } catch (t: Throwable) {
                Log.w(TAG, "Inference frame error: ${t.message}")
            }
            }

            if (running.get() && needsAudioRestart.getAndSet(false)) {
                unregisterSilencedWatcher()
                try {
                    rec.stop()
                } catch (_: Throwable) {
                }
                try {
                    rec.release()
                } catch (_: Throwable) {
                }
                if (audioRecord === rec) {
                    audioRecord = null
                }
                warmupEmbeddings = 0
                try {
                    Thread.sleep(180L)
                } catch (_: InterruptedException) {
                    break
                }
            }
        }
    }
}
