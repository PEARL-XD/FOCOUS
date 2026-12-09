package com.focous.focous

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Locale

internal data class StepEvent(val id: String, val title: String, val at: Long, val hard: Boolean)

internal enum class StepPhase(val minutes: Int) {
    BEFORE(-10), AFTER(10), FINAL(15)
}

class StepAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.data?.pathSegments?.getOrNull(0) ?: return
        val phase = StepPhase.entries.firstOrNull { it.name == intent.data?.lastPathSegment } ?: return
        val event = StepAlarms.event(context, id) ?: return
        if (intent.getLongExtra("at", -1L) != event.at) return
        StepAlarms.deliver(context, event, phase)
    }
}

internal object StepAlarms {
    private const val pingChannel = "step_reminder_v1"
    private const val ringChannel = "step_alarm_v1"
    private const val prefix = "focous:step:"

    internal fun event(context: Context, id: String): StepEvent? =
        scheduled(DevicePlan(context).data())[id]

    fun exact(context: Context): Boolean =
        Build.VERSION.SDK_INT < 31 || context.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()

    fun update(context: Context, before: JSONObject, after: JSONObject) {
        val old = scheduled(before)
        val current = scheduled(after)
        for ((id, event) in old) {
            if (event != current[id]) cancel(context, id)
        }
        for ((id, event) in current) {
            if (event != old[id]) schedule(context, event)
        }
    }

    fun restore(context: Context, plan: JSONObject) {
        for (event in scheduled(plan).values) schedule(context, event)
    }

    private fun scheduled(plan: JSONObject): Map<String, StepEvent> {
        val format = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).apply { isLenient = false }
        return DevicePlan.entries(plan.optJSONArray("steps")).mapNotNull { step ->
            val reminder = step.optString("reminder")
            val minute = step.optInt("startMinute", -1)
            val id = step.optString("id")
            if (id.isBlank() || step.optBoolean("done") || step.optBoolean("started") ||
                minute !in 0..1439 || reminder !in setOf("reminder", "hard")
            ) return@mapNotNull null
            val clock = String.format(Locale.US, "%02d:%02d", minute / 60, minute % 60)
            val at = runCatching { format.parse(step.optString("day") + " " + clock)?.time }.getOrNull()
                ?: return@mapNotNull null
            StepEvent(id, step.optString("title"), at, reminder == "hard")
        }.associateBy { it.id }
    }

    private fun schedule(context: Context, event: StepEvent) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        val now = System.currentTimeMillis()
        for (phase in StepPhase.entries) {
            val at = event.at + phase.minutes * 60_000L
            if (at <= now) continue
            val delivery = operation(context, event.id, phase, event.at)
            try {
                when {
                    !exact(context) -> alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, delivery)
                    phase == StepPhase.FINAL && event.hard -> alarms.setAlarmClock(
                        AlarmManager.AlarmClockInfo(at, activity(context, event.id, "viewStep")), delivery
                    )
                    else -> alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, delivery)
                }
            } catch (_: SecurityException) {
                alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, delivery)
            }
        }
    }

    private fun operation(context: Context, id: String, phase: StepPhase, at: Long): PendingIntent {
        val intent = Intent(context, StepAlarmReceiver::class.java).apply {
            data = Uri.Builder().scheme("focous").authority("step-alarm").appendPath(id)
                .appendPath(phase.name).build()
            putExtra("at", at)
        }
        return PendingIntent.getBroadcast(context, 0, intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun cancel(context: Context, id: String) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        for (phase in StepPhase.entries) {
            val delivery = operation(context, id, phase, -1L)
            alarms.cancel(delivery)
            delivery.cancel()
        }
        clear(context, id)
    }

    fun clear(context: Context, id: String) {
        val manager = context.getSystemService(NotificationManager::class.java)
        for (phase in StepPhase.entries) manager.cancel(prefix + id, phase.ordinal)
        StepPopup.hide(id)
        StepRingService.instance?.stopStep(id)
    }

    fun deliver(context: Context, event: StepEvent, phase: StepPhase) {
        if (phase != StepPhase.FINAL) {
            notify(context, event, phase)
            return
        }
        if (event.hard && DevicePlan(context).notificationsEnabled()) {
            val intent = Intent(context, StepRingService::class.java).putExtra("stepId", event.id)
            val ringing = runCatching {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
                else context.startService(intent)
            }.isSuccess
            if (ringing) return
        }
        notify(context, event, phase)
        StepPopup.show(context, event, ringing = false)
    }

    private fun notify(context: Context, event: StepEvent, phase: StepPhase) {
        if (!DevicePlan(context).notificationsEnabled()) return
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.notify(prefix + event.id, phase.ordinal, notification(context, event, phase))
    }

    fun notification(context: Context, event: StepEvent, phase: StepPhase, ringing: Boolean = false): Notification {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(pingChannel, "Scheduled step reminders", NotificationManager.IMPORTANCE_HIGH)
            )
            manager.createNotificationChannel(
                NotificationChannel(ringChannel, "Hard step alarms", NotificationManager.IMPORTANCE_HIGH).apply {
                    setSound(null, null)
                    enableVibration(false)
                }
            )
        }
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(context, if (ringing) ringChannel else pingChannel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH)
        }
        val title = when (phase) {
            StepPhase.BEFORE -> "Starts in 10 minutes"
            StepPhase.AFTER -> "Ready to start your step?"
            StepPhase.FINAL -> if (event.hard) "Hard reminder" else "A late start still counts"
        }
        val body = if (!event.hard && phase == StepPhase.FINAL) {
            "A late start still moves you forward. " + event.title
        } else event.title
        val open = when {
            event.hard && phase == StepPhase.FINAL -> "hardQuote"
            phase == StepPhase.FINAL -> "promptStep"
            else -> "viewStep"
        }
        builder.setSmallIcon(R.drawable.ic_focus_status)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setCategory(if (event.hard && phase == StepPhase.FINAL) Notification.CATEGORY_ALARM else Notification.CATEGORY_REMINDER)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(activity(context, event.id, open))
            .setOngoing(ringing)
            .setAutoCancel(!ringing)
            .setOnlyAlertOnce(ringing)
            .addAction(Notification.Action.Builder(null, "Start step", activity(context, event.id, "startStep")).build())
        if (phase == StepPhase.FINAL) {
            val label = if (event.hard) "Dismiss" else "Later"
            builder.addAction(Notification.Action.Builder(null, label, activity(context, event.id, open)).build())
        }
        return builder.build()
    }

    fun activity(context: Context, id: String, action: String): PendingIntent =
        PendingIntent.getActivity(context, 0, stepIntent(context, id, action),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    fun stepIntent(context: Context, id: String, action: String) =
        Intent(context, MainActivity::class.java).apply {
            data = Uri.Builder().scheme("focous").authority("step-action").appendPath(id).appendPath(action).build()
            putExtra(DevicePlan.actionExtra, "$action:$id")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }

    fun acceptAction(context: Context, action: String?) {
        val id = action?.substringAfter(':', "") ?: return
        if (id.isBlank()) return
        when (action.substringBefore(':')) {
            "startStep", "hardQuote", "promptStep" -> clear(context, id)
            "focusStep" -> {
                StepPopup.hideRecovery(id)
                Notes.clearFocusNudge(context)
            }
        }
    }
}
