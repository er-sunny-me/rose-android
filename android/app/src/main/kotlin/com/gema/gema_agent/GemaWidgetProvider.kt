package com.gema.gema_agent

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Build
import android.widget.RemoteViews

class GemaWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.gema_widget)

            val voiceIntent = Intent(context, MainActivity::class.java).apply {
                action = MainActivity.ACTION_ASSIST_WAKE
                putExtra(MainActivity.EXTRA_ASSIST_WAKE, true)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            val voicePi = PendingIntent.getActivity(
                context,
                4301,
                voiceIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.btn_widget_voice, voicePi)

            val aiIntent = Intent(context, AgentForegroundService::class.java).apply {
                action = AgentForegroundService.ACTION_TOGGLE_PANEL
            }
            val aiPi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                PendingIntent.getForegroundService(
                    context,
                    4302,
                    aiIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            } else {
                PendingIntent.getService(
                    context,
                    4302,
                    aiIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            }
            views.setOnClickPendingIntent(R.id.btn_widget_quick_ai, aiPi)

            val digestIntent = Intent(context, MainActivity::class.java).apply {
                action = MainActivity.ACTION_DAILY_DIGEST
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            val digestPi = PendingIntent.getActivity(
                context,
                4303,
                digestIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.btn_widget_digest, digestPi)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
