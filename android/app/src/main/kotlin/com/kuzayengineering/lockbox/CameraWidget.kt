package com.kuzayengineering.lockbox

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/**
 * 1×1 home-screen camera widget. Tapping it opens Lockbox's lock screen with
 * Photo and Video buttons (no passcode needed); the choice opens the phone's
 * camera in that mode, and the shot goes straight into Lockbox's Unsorted
 * folder, never the gallery.
 */
class CameraWidget : AppWidgetProvider() {
    companion object {
        const val ACTION_CHOOSE = "com.kuzayengineering.lockbox.CAPTURE_CHOOSE"
        const val ACTION_PHOTO = "com.kuzayengineering.lockbox.CAPTURE_PHOTO"
        const val ACTION_VIDEO = "com.kuzayengineering.lockbox.CAPTURE_VIDEO"
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val open = PendingIntent.getActivity(
            context, 1,
            Intent(context, MainActivity::class.java).setAction(ACTION_CHOOSE)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val views = RemoteViews(context.packageName, R.layout.widget_camera).apply {
            setOnClickPendingIntent(R.id.widget_button, open)
        }
        for (id in ids) manager.updateAppWidget(id, views)
    }
}
