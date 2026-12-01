package com.kuzayengineering.lockbox

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/**
 * Home-screen widget with Photo and Video buttons. Each opens the phone's
 * camera through Lockbox; what is taken goes straight into Lockbox's
 * Unsorted folder (no passcode needed, nothing left in the gallery).
 */
class CameraWidget : AppWidgetProvider() {
    companion object {
        const val ACTION_PHOTO = "com.kuzayengineering.lockbox.CAPTURE_PHOTO"
        const val ACTION_VIDEO = "com.kuzayengineering.lockbox.CAPTURE_VIDEO"
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        fun open(action: String, code: Int) = PendingIntent.getActivity(
            context, code,
            Intent(context, MainActivity::class.java).setAction(action)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val views = RemoteViews(context.packageName, R.layout.camera_widget).apply {
            setOnClickPendingIntent(R.id.widget_photo, open(ACTION_PHOTO, 1))
            setOnClickPendingIntent(R.id.widget_video, open(ACTION_VIDEO, 2))
        }
        for (id in ids) manager.updateAppWidget(id, views)
    }
}
