package com.gema.gema_agent

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.service.voice.VoiceInteractionSession
import android.service.voice.VoiceInteractionSessionService

class GemaVoiceInteractionSessionService : VoiceInteractionSessionService() {
    override fun onNewSession(args: Bundle?): VoiceInteractionSession {
        return GemaVoiceInteractionSession(this)
    }
}

class GemaVoiceInteractionSession(private val ctx: Context) : VoiceInteractionSession(ctx) {
    override fun onShow(args: Bundle?, showFlags: Int) {
        super.onShow(args, showFlags)
        val launch = Intent(ctx, MainActivity::class.java).apply {
            action = MainActivity.ACTION_ASSIST_WAKE
            putExtra(MainActivity.EXTRA_ASSIST_WAKE, true)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
            )
        }
        ctx.startActivity(launch)
        hide()
    }
}
