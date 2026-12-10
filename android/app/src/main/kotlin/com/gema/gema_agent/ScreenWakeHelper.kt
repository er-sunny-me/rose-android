package com.gema.gema_agent

import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.PowerManager

object ScreenWakeHelper {
    private val mainHandler = Handler(Looper.getMainLooper())

    fun isScreenOn(context: Context): Boolean {
        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        return pm.isInteractive
    }

    fun isDeviceLocked(context: Context): Boolean {
        val km = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        return km.isKeyguardLocked
    }

    fun isKeyguardSecure(context: Context): Boolean {
        val km = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        return km.isKeyguardSecure
    }

    @Suppress("DEPRECATION")
    fun wakeScreen(context: Context, holdMs: Long = 15000L): Boolean {
        val appCtx = context.applicationContext
        val pm = appCtx.getSystemService(Context.POWER_SERVICE) as PowerManager
        if (pm.isInteractive) return true
        return try {
            val wl = pm.newWakeLock(
                PowerManager.SCREEN_BRIGHT_WAKE_LOCK or
                    PowerManager.ACQUIRE_CAUSES_WAKEUP or
                    PowerManager.ON_AFTER_RELEASE,
                "gema:ScreenWakeLock"
            )
            wl.acquire(holdMs.coerceIn(3000L, 60000L))
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun launchUnlockPrompt(context: Context) {
        val appCtx = context.applicationContext
        wakeScreen(appCtx)
        val intent = Intent(appCtx, WakeUnlockActivity::class.java).apply {
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_NO_ANIMATION
            )
        }
        try {
            appCtx.startActivity(intent)
        } catch (_: Throwable) {
        }
    }

    fun ensureScreenReady(
        context: Context,
        requireUnlock: Boolean = true,
        callback: (screenOn: Boolean, unlocked: Boolean, note: String?) -> Unit
    ) {
        val appCtx = context.applicationContext
        val wasOff = !isScreenOn(appCtx)
        if (wasOff) {
            wakeScreen(appCtx)
        }

        val initialDelay = if (wasOff) 400L else 0L
        mainHandler.postDelayed({
            if (!requireUnlock || !isDeviceLocked(appCtx)) {
                callback(isScreenOn(appCtx), !isDeviceLocked(appCtx), null)
                return@postDelayed
            }

            // Swipe lockscreen without PIN/Pattern: try Accessibility upward swipe first
            if (!isKeyguardSecure(appCtx)) {
                val acc = AgentAccessibilityService.instance
                if (acc != null) {
                    val (w, h) = acc.getScreenDimensions()
                    val cx = w / 2f
                    acc.performSwipe(cx, h * 0.82f, cx, h * 0.22f, 260L) { _, _ ->
                        mainHandler.postDelayed({
                            if (!isDeviceLocked(appCtx)) {
                                callback(true, true, "Unlocked swipe lockscreen")
                            } else {
                                launchUnlockPrompt(appCtx)
                                mainHandler.postDelayed({
                                    callback(
                                        isScreenOn(appCtx),
                                        !isDeviceLocked(appCtx),
                                        if (isDeviceLocked(appCtx)) "Unlock requested" else null
                                    )
                                }, 450L)
                            }
                        }, 450L)
                    }
                    return@postDelayed
                }
            }

            // Secure lockscreen or no accessibility: wake & request keyguard dismiss
            launchUnlockPrompt(appCtx)
            mainHandler.postDelayed({
                val locked = isDeviceLocked(appCtx)
                callback(
                    isScreenOn(appCtx),
                    !locked,
                    if (locked) "Screen woken; waiting for user PIN/Biometric unlock" else null
                )
            }, 350L)
        }, initialDelay)
    }
}
