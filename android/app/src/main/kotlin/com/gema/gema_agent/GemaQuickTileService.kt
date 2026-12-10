package com.gema.gema_agent

import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

class GemaQuickTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        qsTile?.apply {
            state = if (AgentForegroundService.isRunning) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
            label = "Rose AI"
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                subtitle = if (AgentForegroundService.isRunning) "Quick Panel" else "Start"
            }
            updateTile()
        }
    }

    override fun onClick() {
        super.onClick()
        if (Settings.canDrawOverlays(applicationContext)) {
            AgentForegroundService.toggleQuickPanel(applicationContext)
        } else {
            val intent = Intent(applicationContext, MainActivity::class.java).apply {
                action = MainActivity.ACTION_ASSIST_WAKE
                putExtra(MainActivity.EXTRA_ASSIST_WAKE, true)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    val pi = android.app.PendingIntent.getActivity(
                        applicationContext,
                        4209,
                        intent,
                        android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
                    )
                    startActivityAndCollapse(pi)
                } else {
                    @Suppress("DEPRECATION")
                    startActivityAndCollapse(intent)
                }
            } catch (_: Throwable) {
            }
        }
        onStartListening()
    }
}
