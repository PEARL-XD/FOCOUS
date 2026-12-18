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
import java.util.Calendar
import java.util.Locale

internal data class StepEvent(val id: String, val title: String, val at: Long, val hard: Boolean)

internal enum class StepPhase(val minutes: Int) {
    BEFORE(-10), AFTER(10), FINAL(15)
}

class StepAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.data?.pathSegments?.getOrNull(0) ?: return
        if (intent.data?.authority == "alarm-dismissed") {
            // On newer Android versions an ongoing notification can be swiped away.
            StepRingService.instance?.dismissIfCurrent(id, intent.getLongExtra("at", -1L))
            return
        }
        val phase = StepPhase.entries.firstOrNull { it.name == intent.data?.lastPathSegment } ?: return
        val event = StepAlarms.event(context, id) ?: return
        if (intent.getLongExtra("at", -1L) != event.at) return
        StepAlarms.deliver(context, event, phase)
        if (phase == StepPhase.FINAL) DevicePlan(context).maintainSchedule {
            StepAlarms.replenish(context, event)
        }
    }
}

internal object StepAlarms {
    private const val queueSize = 90
    const val pingChannel = "step_reminder_v1"
    const val ringChannel = "step_alarm_v1"
    private const val prefix = "focous:step:"

    internal fun event(context: Context, id: String): StepEvent? =
        scheduled(DevicePlan(context).data())[id]

    fun exact(context: Context): Boolean =
        Build.VERSION.SDK_INT < 31 || context.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()

    fun update(context: Context, before: JSONObject, after: JSONObject) {
        val old = scheduled(before)
        val current = scheduled(after)
        val now = System.currentTimeMillis()
        val oldQueue = upcoming(old, now)
        val queue = upcoming(current, now)
        for ((id, event) in old) {
            // Only queued or elapsed reminders can have alarms or delivered notices.
            if ((id in oldQueue || event.at <= now + 10 * 60_000L) &&
                (event != current[id] || (id in oldQueue && id !in queue))) cancel(context, id)
        }
        for ((id, event) in queue) {
            if (event != oldQueue[id]) schedule(context, event)
        }
    }

    fun restore(context: Context, plan: JSONObject) {
        for (event in upcoming(scheduled(plan), System.currentTimeMillis()).values) {
            schedule(context, event)
        }
    }

    fun replenish(context: Context, delivered: StepEvent) {
        val events = scheduled(DevicePlan(context).data())
        val previous = upcoming(events, delivered.at + StepPhase.FINAL.minutes * 60_000L - 1L)
        val current = upcoming(events, System.currentTimeMillis())
        for ((id, event) in current) {
            if (event != previous[id]) schedule(context, event)
        }
    }

    private fun upcoming(events: Map<String, StepEvent>, now: Long): Map<String, StepEvent> =
        events.values.asSequence()
            .filter { it.at + StepPhase.FINAL.minutes * 60_000L > now }
            .sortedWith(compareBy<StepEvent> { it.at }.thenBy { it.id })
            .take(queueSize).associateBy { it.id }

    private fun scheduled(plan: JSONObject): Map<String, StepEvent> {
        val format = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).apply { isLenient = false }
        val result = DevicePlan.activeSteps(plan).mapNotNull { step ->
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
        }.associateByTo(mutableMapOf()) { it.id }
        appendRepeats(plan, result, format)
        return result
    }

    // Past the Flutter calendar window, project only the next queue's worth
    // of alarms. Their IDs match the steps Flutter creates on the next open.
    private fun appendRepeats(plan: JSONObject, result: MutableMap<String, StepEvent>, format: SimpleDateFormat) {
        val rules = DevicePlan.entries(plan.optJSONArray("series")).filter { it.has("alertWeekdays") }
        if (rules.isEmpty()) return
        val key = SimpleDateFormat("yyyy-MM-dd", Locale.US)
        val queue = upcoming(result, System.currentTimeMillis())
        val filledThrough = if (queue.size == queueSize) key.format(java.util.Date(queue.values.last().at)) else null
        val yesterday = Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, -1) }
        for (series in rules) {
            val through = series.optString("through")
            if (filledThrough != null && through >= filledThrough) continue
            val days = series.optJSONArray("alertWeekdays") ?: continue
            val weekdays = (0 until days.length()).map(days::optInt).filter { it in 1..7 }.toSet()
            if (weekdays.isEmpty()) continue
            val step = series.optJSONObject("template") ?: continue
            val minute = step.optInt("startMinute", -1)
            if (minute !in 0..1439) continue
            val until = if (series.isNull("until")) null else series.optString("until")
            val skipped = series.optJSONArray("skipped")
            val skip = if (skipped == null) emptySet() else (0 until skipped.length()).map(skipped::optString).toSet()
            val cursor = Calendar.getInstance()
            cursor.time = runCatching { key.parse(through) }.getOrNull() ?: continue
            cursor.add(Calendar.DAY_OF_YEAR, 1)
            if (cursor.before(yesterday)) cursor.timeInMillis = yesterday.timeInMillis
            val clock = String.format(Locale.US, "%02d:%02d", minute / 60, minute % 60)
            val prefix = step.optString("id") + "-"
            var added = 0
            while (added < queueSize + 2) {
                val weekday = (cursor.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1
                val date = key.format(cursor.time)
                cursor.add(Calendar.DAY_OF_YEAR, 1)
                if (until != null && date > until) break
                if (weekday !in weekdays || date in skip) continue
                val at = runCatching { format.parse("$date $clock")?.time }.getOrNull() ?: continue
                val id = prefix + date
                result[id] = StepEvent(id, step.optString("title"), at, step.optString("reminder") == "hard")
                added++
            }
        }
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
        channels(context)
        if (phase != StepPhase.FINAL) {
            notify(context, event, phase)
            return
        }
        if (event.hard && controlsEnabled(context)) {
            val intent = Intent(context, StepRingService::class.java)
                .putExtra("stepId", event.id).putExtra("at", event.at)
            val ringing = runCatching {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
                else context.startService(intent)
            }.isSuccess
            if (ringing) return
        }
        fallback(context, event)
    }

    fun controlsEnabled(context: Context): Boolean = Notes.channelEnabled(context, ringChannel)

    fun fallback(context: Context, event: StepEvent) {
        notify(context, event, StepPhase.FINAL)
        StepPopup.show(context, event, ringing = false)
    }

    private fun notify(context: Context, event: StepEvent, phase: StepPhase) {
        if (!Notes.channelEnabled(context, pingChannel)) return
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.notify(prefix + event.id, phase.ordinal, notification(context, event, phase))
    }

    fun channels(context: Context) {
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
    }

    fun notification(context: Context, event: StepEvent, phase: StepPhase, ringing: Boolean = false): Notification {
        channels(context)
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
            .addAction(Notification.Action.Builder(null, "Start 5 min", activity(context, event.id, "quickStep")).build())
        if (ringing) {
            val removed = Intent(context, StepAlarmReceiver::class.java).apply {
                data = Uri.Builder().scheme("focous").authority("alarm-dismissed")
                    .appendPath(event.id).appendPath(event.at.toString()).build()
                putExtra("at", event.at)
            }
            builder.setDeleteIntent(PendingIntent.getBroadcast(context, 0, removed, PendingIntent.FLAG_IMMUTABLE))
        }
        val dismiss = phase == StepPhase.FINAL && event.hard
        builder.addAction(Notification.Action.Builder(null, if (dismiss) "Dismiss" else "Later",
            activity(context, event.id, if (dismiss) "hardQuote" else "promptStep")).build())
        return builder.build()
    }

    fun activity(context: Context, id: String, action: String): PendingIntent =
        PendingIntent.getActivity(context, 0, stepIntent(context, id, action),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    fun stepIntent(context: Context, id: String, action: String) =
        Intent(context, InternalActionActivity::class.java).apply {
            data = Uri.Builder().scheme("focous").authority("step-action").appendPath(id).appendPath(action).build()
            putExtra(DevicePlan.actionExtra, "$action:$id")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

    fun acceptAction(context: Context, action: String?) {
        val id = action?.substringAfter(':', "") ?: return
        if (id.isBlank()) return
        when (action.substringBefore(':')) {
            "startStep", "quickStep", "hardQuote", "promptStep" -> clear(context, id)
            "focusStep" -> {
                StepPopup.hideRecovery(id)
                Notes.clearFocusNudge(context)
            }
        }
    }
}
