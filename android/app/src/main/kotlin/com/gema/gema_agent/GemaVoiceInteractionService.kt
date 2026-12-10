package com.gema.gema_agent

import android.service.voice.VoiceInteractionService

class GemaVoiceInteractionService : VoiceInteractionService() {
    companion object {
        @Volatile
        var isServiceActive: Boolean = false
            private set
    }

    override fun onReady() {
        super.onReady()
        isServiceActive = true
    }

    override fun onShutdown() {
        isServiceActive = false
        super.onShutdown()
    }
}
