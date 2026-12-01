package com.kuzayengineering.lockbox

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/**
 * 1×1 home-screen widgets: "Lockbox photo" and "Lockbox video". Each opens
 * the phone's camera through Lockbox; what is taken goes straight into
 * Lockbox's Unsorted folder (no passcode needed, nothing left in the gallery).
 */
abstract class CaptureWidget(private val action: String, private val layout: Int) : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val open = PendingIntent.getActivity(
            context, action.hashCode(),
            Intent(context, MainActivity::class.java).setAction(action)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val views = RemoteViews(context.packageName, layout).apply {
            setOnClickPendingIntent(R.id.widget_button, open)
        }
        for (id in ids) manager.updateAppWidget(id, views)
    }
}

class CameraWidget : CaptureWidget(ACTION_PHOTO, R.layout.widget_photo) {
    companion object {
        const val ACTION_PHOTO = "com.kuzayengineering.lockbox.CAPTURE_PHOTO"
        const val ACTION_VIDEO = "com.kuzayengineering.lockbox.CAPTURE_VIDEO"
    }
}

class VideoWidget : CaptureWidget(CameraWidget.ACTION_VIDEO, R.layout.widget_video)
