package com.gema.gema_agent

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.media.ToneGenerator
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.sin

object WakeSoundHelper {
    private const val SAMPLE_RATE = 24000

    @Volatile
    private var cachedChimePcm: ByteArray? = null

    @Volatile
    private var chimeEndsAtMs: Long = 0L

    fun awaitChimeSettled(maxWaitMs: Long = 280L) {
        val rem = chimeEndsAtMs - System.currentTimeMillis()
        if (rem in 1..maxWaitMs) {
            try {
                Thread.sleep(rem)
            } catch (_: InterruptedException) {
            }
        }
    }

    private fun buildChimePcm(): ByteArray {
        cachedChimePcm?.let { return it }

        // Crisp two-tone ascending chime: D5 (587.33 Hz, 95ms) -> 15ms pause -> A5 (880 Hz, 130ms)
        val seg1Samples = (SAMPLE_RATE * 0.095).toInt()
        val gapSamples = (SAMPLE_RATE * 0.015).toInt()
        val seg2Samples = (SAMPLE_RATE * 0.130).toInt()
        val totalSamples = seg1Samples + gapSamples + seg2Samples

        val buf = ByteBuffer.allocate(totalSamples * 2).order(ByteOrder.LITTLE_ENDIAN)
        val fadeSamples = (SAMPLE_RATE * 0.014).toInt()

        fun writeTone(samples: Int, freqHz: Double, amp: Double) {
            for (i in 0 until samples) {
                var env = 1.0
                if (i < fadeSamples) {
                    env = i.toDouble() / fadeSamples
                } else if (i > samples - fadeSamples * 2) {
                    val rem = (samples - i).coerceAtLeast(0)
                    env = rem.toDouble() / (fadeSamples * 2)
                }
                val t = i.toDouble() / SAMPLE_RATE
                val s = sin(2.0 * PI * freqHz * t) + 0.18 * sin(4.0 * PI * freqHz * t)
                val v = (s * env * amp * Short.MAX_VALUE).toInt().coerceIn(-32767, 32767)
                buf.putShort(v.toShort())
            }
        }

        writeTone(seg1Samples, 587.33, 0.48)
        for (i in 0 until gapSamples) {
            buf.putShort(0)
        }
        writeTone(seg2Samples, 880.0, 0.52)

        return buf.array().also { cachedChimePcm = it }
    }

    fun playWakeChimeAsync(context: Context) {
        val pcm = buildChimePcm()
        chimeEndsAtMs = System.currentTimeMillis() + 260L
        Thread({
            var track: AudioTrack? = null
            try {
                track = AudioTrack.Builder()
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build()
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(SAMPLE_RATE)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                            .build()
                    )
                    .setBufferSizeInBytes(pcm.size)
                    .setTransferMode(AudioTrack.MODE_STATIC)
                    .build()

                val written = track.write(pcm, 0, pcm.size)
                if (written > 0) {
                    track.play()
                    Thread.sleep(260L)
                }
            } catch (_: Throwable) {
                try {
                    val tg = ToneGenerator(AudioManager.STREAM_MUSIC, 80)
                    tg.startTone(ToneGenerator.TONE_PROP_BEEP2, 180)
                    Thread.sleep(210L)
                    tg.release()
                } catch (_: Throwable) {
                }
            } finally {
                chimeEndsAtMs = 0L
                try {
                    track?.stop()
                } catch (_: Throwable) {
                }
                try {
                    track?.release()
                } catch (_: Throwable) {
                }
            }
        }, "RoseWakeChime").start()
    }
}
