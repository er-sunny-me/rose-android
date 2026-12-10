package com.gema.gema_agent

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import android.os.Process
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.sqrt

class LiveAudioEngine(
    private val context: Context,
    private val onMicChunk: (ByteArray) -> Unit,
    private val onAmplitude: (micRms: Double, speakerRms: Double) -> Unit
) {
    companion object {
        const val INPUT_SAMPLE_RATE = 16000
        const val OUTPUT_SAMPLE_RATE = 24000
        private const val MIC_CHUNK_BYTES = 1920 // 60ms @ 16kHz 16-bit mono
    }

    private val running = AtomicBoolean(false)
    private val muted = AtomicBoolean(false)
    private val speakerphoneEnabled = AtomicBoolean(true)
    private val needsMicRecovery = AtomicBoolean(false)

    @Volatile
    private var audioRecord: AudioRecord? = null
    private var echoCanceler: AcousticEchoCanceler? = null
    private var noiseSuppressor: NoiseSuppressor? = null
    private var recordThread: Thread? = null

    private var audioTrack: AudioTrack? = null
    private val playbackQueue = LinkedBlockingQueue<ByteArray>()
    private var playThread: Thread? = null

    @Volatile
    private var lastSpeakerRms: Double = 0.0
    @Volatile
    private var lastSpeakerUpdateMs: Long = 0L

    fun isRunning(): Boolean = running.get()

    @SuppressLint("MissingPermission")
    private fun createLiveAudioRecord(): AudioRecord? {
        val minRecBuf = AudioRecord.getMinBufferSize(
            INPUT_SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(MIC_CHUNK_BYTES * 4)
        val sources = listOf(
            MediaRecorder.AudioSource.VOICE_COMMUNICATION,
            MediaRecorder.AudioSource.MIC
        )
        for (src in sources) {
            try {
                val candidate = AudioRecord(
                    src,
                    INPUT_SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    minRecBuf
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

    private fun attachAudioEffects(record: AudioRecord) {
        try {
            echoCanceler?.release()
        } catch (_: Throwable) {
        }
        try {
            noiseSuppressor?.release()
        } catch (_: Throwable) {
        }
        echoCanceler = null
        noiseSuppressor = null
        if (AcousticEchoCanceler.isAvailable()) {
            echoCanceler = try {
                AcousticEchoCanceler.create(record.audioSessionId)?.apply { enabled = true }
            } catch (_: Throwable) {
                null
            }
        }
        if (NoiseSuppressor.isAvailable()) {
            noiseSuppressor = try {
                NoiseSuppressor.create(record.audioSessionId)?.apply { enabled = true }
            } catch (_: Throwable) {
                null
            }
        }
    }

    fun ensureMicHealthy() {
        if (!running.get()) return
        val rec = audioRecord
        if (rec == null || rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
            needsMicRecovery.set(true)
        }
    }

    fun setMuted(value: Boolean) {
        muted.set(value)
    }

    fun setSpeakerphone(enabled: Boolean) {
        speakerphoneEnabled.set(enabled)
        if (running.get()) {
            applyAudioRouting()
        }
    }

    @SuppressLint("MissingPermission")
    fun start(speakerphone: Boolean = true): Boolean {
        if (running.get()) return true
        speakerphoneEnabled.set(speakerphone)

        val record = createLiveAudioRecord() ?: return false
        attachAudioEffects(record)

        val minPlayBuf = AudioTrack.getMinBufferSize(
            OUTPUT_SAMPLE_RATE,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(OUTPUT_SAMPLE_RATE / 5 * 2)

        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(OUTPUT_SAMPLE_RATE)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build()
            )
            .setBufferSizeInBytes(minPlayBuf * 2)
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()

        audioRecord = record
        audioTrack = track
        playbackQueue.clear()
        needsMicRecovery.set(false)
        running.set(true)

        applyAudioRouting()
        record.startRecording()
        track.play()

        recordThread = Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            val buf = ByteArray(MIC_CHUNK_BYTES)
            var lastAmpEmit = 0L
            var badReads = 0
            while (running.get()) {
                var activeRec = audioRecord
                if (activeRec == null || needsMicRecovery.getAndSet(false)) {
                    try {
                        activeRec?.stop()
                    } catch (_: Throwable) {
                    }
                    try {
                        activeRec?.release()
                    } catch (_: Throwable) {
                    }
                    activeRec = createLiveAudioRecord()
                    audioRecord = activeRec
                    if (activeRec != null) {
                        attachAudioEffects(activeRec)
                        try {
                            activeRec.startRecording()
                        } catch (_: Throwable) {
                        }
                    } else {
                        try {
                            Thread.sleep(400L)
                        } catch (_: InterruptedException) {
                            break
                        }
                        continue
                    }
                }

                val read = try {
                    activeRec.read(buf, 0, buf.size)
                } catch (_: Throwable) {
                    -1
                }
                if (read > 0) {
                    badReads = 0
                    val now = System.currentTimeMillis()
                    if (now - lastSpeakerUpdateMs > 250L) {
                        lastSpeakerRms = 0.0
                    }
                    if (!muted.get()) {
                        val copy = buf.copyOf(read)
                        onMicChunk(copy)
                        if (now - lastAmpEmit >= 65L) {
                            lastAmpEmit = now
                            val rms = computeRms(copy, read)
                            onAmplitude(rms, lastSpeakerRms)
                        }
                    } else if (now - lastAmpEmit >= 65L) {
                        lastAmpEmit = now
                        onAmplitude(0.0, lastSpeakerRms)
                    }
                } else {
                    badReads++
                    try {
                        Thread.sleep(35L)
                    } catch (_: InterruptedException) {
                        break
                    }
                    if (badReads >= 12) {
                        badReads = 0
                        needsMicRecovery.set(true)
                    }
                }
            }
        }, "RoseMicThread").apply { start() }

        playThread = Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            while (running.get()) {
                try {
                    val chunk = playbackQueue.take()
                    if (!running.get() || chunk.isEmpty()) continue
                    lastSpeakerRms = computeRms(chunk, chunk.size)
                    lastSpeakerUpdateMs = System.currentTimeMillis()
                    var offset = 0
                    while (offset < chunk.size && running.get()) {
                        val written = track.write(chunk, offset, chunk.size - offset)
                        if (written <= 0) break
                        offset += written
                    }
                } catch (_: InterruptedException) {
                    break
                } catch (_: Throwable) {
                }
            }
        }, "RosePlayThread").apply { start() }

        return true
    }

    fun playAudioChunk(pcmBytes: ByteArray) {
        if (!running.get() || pcmBytes.isEmpty()) return
        playbackQueue.offer(pcmBytes)
    }

    fun flushPlayback() {
        playbackQueue.clear()
        lastSpeakerRms = 0.0
        val track = audioTrack ?: return
        try {
            if (track.playState == AudioTrack.PLAYSTATE_PLAYING) {
                track.pause()
                track.flush()
                track.play()
            }
        } catch (_: Throwable) {
        }
    }

    fun stop() {
        if (!running.getAndSet(false)) return
        playbackQueue.clear()
        playbackQueue.offer(ByteArray(0))

        try {
            recordThread?.join(400)
        } catch (_: Throwable) {
        }
        try {
            playThread?.join(400)
        } catch (_: Throwable) {
        }
        recordThread = null
        playThread = null

        try {
            echoCanceler?.release()
        } catch (_: Throwable) {
        }
        try {
            noiseSuppressor?.release()
        } catch (_: Throwable) {
        }
        echoCanceler = null
        noiseSuppressor = null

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
            audioTrack?.pause()
            audioTrack?.flush()
            audioTrack?.stop()
        } catch (_: Throwable) {
        }
        try {
            audioTrack?.release()
        } catch (_: Throwable) {
        }
        audioTrack = null

        restoreAudioRouting()
    }

    private fun applyAudioRouting() {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        try {
            am.mode = AudioManager.MODE_IN_COMMUNICATION
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val devices = am.availableCommunicationDevices
                val hasHeadset = devices.any {
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                        it.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                        it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                        it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                        it.type == AudioDeviceInfo.TYPE_USB_HEADSET
                }
                if (!hasHeadset && speakerphoneEnabled.get()) {
                    val speaker = devices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
                    if (speaker != null) {
                        am.setCommunicationDevice(speaker)
                    }
                } else if (hasHeadset) {
                    val headset = devices.firstOrNull {
                        it.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                            it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                            it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                            it.type == AudioDeviceInfo.TYPE_USB_HEADSET
                    }
                    if (headset != null) {
                        am.setCommunicationDevice(headset)
                    }
                } else {
                    am.clearCommunicationDevice()
                }
            } else {
                @Suppress("DEPRECATION")
                am.isSpeakerphoneOn = speakerphoneEnabled.get()
            }
        } catch (_: Throwable) {
        }
    }

    private fun restoreAudioRouting() {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                am.clearCommunicationDevice()
            } else {
                @Suppress("DEPRECATION")
                am.isSpeakerphoneOn = false
            }
            am.mode = AudioManager.MODE_NORMAL
        } catch (_: Throwable) {
        }
    }

    private fun computeRms(pcm: ByteArray, length: Int): Double {
        if (length < 2) return 0.0
        var sumSq = 0.0
        var count = 0
        var i = 0
        while (i + 1 < length) {
            val lo = pcm[i].toInt() and 0xFF
            val hi = pcm[i + 1].toInt()
            val sample = (hi shl 8) or lo
            val norm = sample / 32768.0
            sumSq += norm * norm
            count++
            i += 2
        }
        if (count == 0) return 0.0
        return (sqrt(sumSq / count) * 3.2).coerceIn(0.0, 1.0)
    }
}
