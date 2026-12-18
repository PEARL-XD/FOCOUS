package com.focous.focous

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import org.json.JSONObject
import java.util.Calendar
import java.util.concurrent.Executors

internal object Notes {
    const val monitorId = 201
    const val monitorChannel = "monitor"
    const val reminderChannel = "focus_nudges"
    const val weeklyChannel = "weekly_check_in"
    const val timerChannel = "focus_timer_finished"
    const val timerNoticeId = 204
    const val restoreNoticeId = 205

    fun channels(context: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(
            monitorChannel, "App limit monitoring", NotificationManager.IMPORTANCE_LOW
        ))
        manager.createNotificationChannel(NotificationChannel(
            reminderChannel, "Focus reminders", NotificationManager.IMPORTANCE_HIGH
        ))
        manager.createNotificationChannel(NotificationChannel(
            weeklyChannel, "Weekly check-in", NotificationManager.IMPORTANCE_DEFAULT
        ))
        manager.createNotificationChannel(NotificationChannel(
            timerChannel, "Focus timer finished", NotificationManager.IMPORTANCE_HIGH
        ).apply { enableVibration(true) })
    }

    fun timerFinished(context: Context, title: String) {
        if (!DevicePlan(context).notificationsEnabled()) return
        channels(context)
        val text = "Check in on $title. Mark it done or keep going."
        val notice = builder(context, timerChannel)
            .setContentTitle("Focus timer finished")
            .setContentText(text).setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(open(context, "today", timerNoticeId))
            .setAutoCancel(true)
        if (Build.VERSION.SDK_INT < 26) {
            @Suppress("DEPRECATION")
            notice.setDefaults(Notification.DEFAULT_SOUND or Notification.DEFAULT_VIBRATE)
        }
        context.getSystemService(NotificationManager::class.java).notify(timerNoticeId, notice.build())
    }

    fun restoreNeeded(context: Context) {
        if (!DevicePlan(context).notificationsEnabled()) return
        channels(context)
        val notice = builder(context, monitorChannel)
            .setContentTitle("Protection needs attention")
            .setContentText("Open FOCOUS to resume your app limits.")
            .setContentIntent(open(context, "focus", restoreNoticeId)).setAutoCancel(true)
        context.getSystemService(NotificationManager::class.java).notify(restoreNoticeId, notice.build())
    }

    fun monitor(context: Context, appName: String? = null, usage: String? = null): Notification {
        channels(context)
        val detail = usage ?: "Watching the app limits you chose."
        return builder(context, monitorChannel).setContentTitle(appName ?: "FOCOUS protection")
            .setContentText(detail).setStyle(Notification.BigTextStyle().bigText(detail))
            .setOngoing(true).setOnlyAlertOnce(true)
            .setContentIntent(open(context, "focus", 201)).build()
    }

    fun focusRemindersEnabled(context: Context): Boolean = channelEnabled(context, reminderChannel)
    fun timerAlertsEnabled(context: Context): Boolean = channelEnabled(context, timerChannel)

    fun channelEnabled(context: Context, channel: String): Boolean {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT < 26) return true
        val current = manager.getNotificationChannel(channel) ?: return false
        if (Build.VERSION.SDK_INT >= 28 && current.group != null &&
            manager.getNotificationChannelGroup(current.group)?.isBlocked == true) return false
        return current.importance != NotificationManager.IMPORTANCE_NONE
    }

    fun nudge(
        context: Context, step: FocusStep?, goal: String, restriction: Restriction?,
        usage: String? = null, continuousMinutes: Int? = null, rule: AppRule,
    ): Boolean {
        channels(context)
        if (!focusRemindersEnabled(context)) return false
        val manager = context.getSystemService(NotificationManager::class.java)
        val prompt = when {
            step == null -> "Choose a five-minute step for $goal."
            step.started -> "${step.title}\nTry just 5 more minutes."
            else -> "${step.title}\nGive it five minutes."
        }
        val suggestion = rule.prompt(DevicePlan(context).data().optString("motivationPrompt"))
        // The ongoing notification owns the live counters. A separate, static
        // opening nudge must not keep showing an obsolete remaining balance.
        val snapshot = when {
            usage == null -> null
            continuousMinutes != null || restriction != null -> "At this check · $usage"
            !channelEnabled(context, monitorChannel) -> "On opening · $usage"
            else -> null
        }
        val message = listOfNotNull(snapshot, prompt, suggestion.takeIf { it.isNotBlank() }).joinToString("\n")
        val action = step?.let { StepAlarms.activity(context, it.id, "focusStep") }
            ?: open(context, "start", 210)
        val notice = builder(context, reminderChannel)
            .setContentTitle(when {
                restriction != null -> restriction.title
                continuousMinutes != null -> "$continuousMinutes minutes in this app"
                step?.started == true -> "Pick up where you left off"
                else -> "Working on $goal?"
            })
            .setContentText(message).setStyle(Notification.BigTextStyle().bigText(message))
            .setContentIntent(action).setAutoCancel(true)
        if (step != null) {
            val label = if (step.started) "Try 5 more minutes" else "Start 5 minutes"
            notice.addAction(Notification.Action.Builder(null, label, action).build())
        }
        manager.notify(202, notice.build())
        return true
    }

    fun clearFocusNudge(context: Context) {
        context.getSystemService(NotificationManager::class.java).cancel(202)
    }

    fun checkIn(context: Context, pending: Int) {
        val message = when (pending) {
            0 -> "Review what worked and plan your next step."
            1 -> "One step is open. Finish it, make it smaller, or move it."
            else -> "$pending steps are open. Pick one to move forward."
        }
        channels(context)
        val notice = builder(context, weeklyChannel)
            .setContentTitle("Weekly check-in").setContentText(message)
            .setStyle(Notification.BigTextStyle().bigText(message))
            .setContentIntent(open(context, "week", 211)).setAutoCancel(true).build()
        context.getSystemService(NotificationManager::class.java).notify(203, notice)
    }

    private fun builder(context: Context, channel: String): Notification.Builder {
        val note = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, channel)
            else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
        return note.setSmallIcon(R.drawable.ic_focus_status)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
    }

    private fun open(context: Context, action: String, request: Int): PendingIntent {
        val intent = Intent(context, InternalActionActivity::class.java).putExtra(DevicePlan.actionExtra, action)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return PendingIntent.getActivity(context, request, intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }
}

class FocousAlarm : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val prefs = DevicePlan(context)
        val plan = prefs.data()
        when (intent.action) {
            timer -> {
                val session = plan.optJSONObject("session") ?: return
                val end = session.optLong("endMillis")
                val id = session.optString("stepId")
                if (id != intent.getStringExtra("stepId") || end != intent.getLongExtra("end", -1L) ||
                    session.optLong("startMillis") != intent.getLongExtra("start", -1L)) return
                if (end > System.currentTimeMillis()) {
                    prefs.maintainSchedule { scheduleTimer(context, plan) }
                    return
                }
                val step = DevicePlan.entries(plan.optJSONArray("steps"))
                    .firstOrNull { it.optString("id") == id && !it.optBoolean("done") } ?: return
                prefs.maintainSchedule { QuietFocus.sync(context, plan) }
                Notes.timerFinished(context, step.optString("title", "your step"))
            }
            QuietFocus.expiryAction -> prefs.maintainSchedule { QuietFocus.sync(context, plan) }
            weekly -> {
                if (plan.optBoolean("checkIn") && prefs.notificationsEnabled()) {
                    Notes.checkIn(context, prefs.pending(plan))
                }
                prefs.maintainSchedule { scheduleWeekly(context, plan) }
            }
            wallpaper -> {
                runCatching { DailyFocusWidget.refresh(context, plan) }
                prefs.maintainSchedule { scheduleWallpaper(context, plan) }
                refreshWallpaper(context, plan)
            }
            else -> {
                if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
                    runCatching { prefs.updateMonitor() }.onFailure {
                        Log.w("FocusMonitor", "Android deferred protection after restart", it)
                        Notes.restoreNeeded(context)
                    }
                }
                prefs.restoreSchedules(includeCalendar = true)
                prefs.maintainSchedule { DailyFocusWidget.refresh(context, plan) }
                prefs.maintainSchedule { QuietFocus.sync(context, plan) }
                if (intent.action != AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED) {
                    refreshWallpaper(context, plan)
                }
            }
        }
    }

    private fun refreshWallpaper(context: Context, plan: JSONObject) {
        val app = context.applicationContext
        if (!DevicePlan(app).wallpaperEnabled(plan)) return
        val pending = goAsync()
        wallpaperWorker.execute {
            try {
                MotivationalWallpaper.apply(app, automatic = true)
            } catch (error: Exception) {
                Log.w("FocousWallpaper", "Could not refresh the wallpaper", error)
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        private val wallpaperWorker = Executors.newSingleThreadExecutor()
        private const val weekly = "com.focous.focous.WEEKLY_CHECK_IN"
        private const val wallpaper = "com.focous.focous.DAILY_WALLPAPER"
        private const val timer = "com.focous.focous.FOCUS_TIMER_END"

        internal fun scheduleTimer(context: Context, plan: JSONObject) {
            val manager = context.getSystemService(AlarmManager::class.java)
            val session = plan.optJSONObject("session")
            val end = session?.optLong("endMillis") ?: 0L
            // A delayed alarm may still be in Android's queue when the app resumes.
            if (session != null && end <= System.currentTimeMillis()) return
            val operation = PendingIntent.getBroadcast(context, 105,
                Intent(context, FocousAlarm::class.java).setAction(timer)
                    .putExtra("stepId", session?.optString("stepId"))
                    .putExtra("start", session?.optLong("startMillis") ?: 0L)
                    .putExtra("end", end),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            if (session == null) {
                manager.cancel(operation)
                return
            }
            if (StepAlarms.exact(context)) {
                try {
                    manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, end, operation)
                    return
                } catch (_: SecurityException) { /* Exact access changed during scheduling. */ }
            }
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, end, operation)
        }

        internal fun updateChanged(context: Context, before: JSONObject, after: JSONObject, retry: Boolean) {
            val oldSession = before.optJSONObject("session")
            val newSession = after.optJSONObject("session")
            if (retry || oldSession?.optLong("startMillis") != newSession?.optLong("startMillis") ||
                oldSession?.optLong("endMillis") != newSession?.optLong("endMillis") ||
                oldSession?.optString("stepId") != newSession?.optString("stepId")) {
                context.getSystemService(NotificationManager::class.java).cancel(Notes.timerNoticeId)
                scheduleTimer(context, after)
            }
            if (retry || listOf("checkIn", "checkInDay", "checkInHour", "checkInMinute", "secondCheckIn")
                    .any { before.opt(it)?.toString() != after.opt(it)?.toString() }) scheduleWeekly(context, after)
            val prefs = DevicePlan(context)
            val now = Calendar.getInstance()
            val previousStep = prefs.focusStep(before, now)
            val nextStep = prefs.focusStep(after, now)
            if (previousStep?.id != nextStep?.id || previousStep?.title != nextStep?.title) {
                Notes.clearFocusNudge(context)
            }

            val settingsChanged = retry || listOf("wallpaperFrequency", "wallpaperTarget", "wallpaperTheme",
                "wallpaperQuotes", "firstQuoteMinute", "secondQuoteMinute")
                .any { before.opt(it)?.toString() != after.opt(it)?.toString() }
            val captionChanged = previousStep?.title != nextStep?.title ||
                (nextStep == null && before.optString("goal") != after.optString("goal"))
            if (prefs.wallpaperEnabled(after) && (settingsChanged || captionChanged)) {
                context.sendBroadcast(Intent(context, FocousAlarm::class.java).setAction(wallpaper))
            } else if (settingsChanged ||
                prefs.nextFocusTime(before, now) != prefs.nextFocusTime(after, now)
            ) {
                scheduleWallpaper(context, after, now)
            }
        }

        internal fun scheduleWeekly(context: Context, plan: JSONObject) {
            fun next(day: Int, hour: Int, minute: Int) = Calendar.getInstance().apply {
                val wanted = day.coerceIn(1, 7) % 7 + 1
                add(Calendar.DAY_OF_YEAR, (wanted - get(Calendar.DAY_OF_WEEK) + 7) % 7)
                setTime(hour, minute)
                if (timeInMillis <= System.currentTimeMillis()) add(Calendar.DAY_OF_YEAR, 7)
            }
            val enabled = plan.optBoolean("checkIn")
            val first = if (enabled) next(plan.optInt("checkInDay", 7), plan.optInt("checkInHour", 19),
                plan.optInt("checkInMinute")) else null
            val second = if (enabled) plan.optJSONObject("secondCheckIn")?.let {
                next(it.optInt("day", 3), it.optInt("hour", 19), it.optInt("minute"))
            } else null
            schedule(context, weekly, 101, first)
            schedule(context, weekly, 103, second?.takeIf { it.timeInMillis != first?.timeInMillis })
        }

        internal fun scheduleWallpaper(context: Context, plan: JSONObject, now: Calendar = Calendar.getInstance()) {
            val first = plan.optInt("firstQuoteMinute", 480).coerceIn(0, 1439)
            val second = plan.optInt("secondQuoteMinute", 1200).coerceIn(0, 1439)
            val times = when (plan.optInt("wallpaperFrequency")) {
                1 -> listOf(first)
                2 -> listOf(first, second)
                else -> emptyList()
            }
            val quoteTime = times.minOfOrNull { minute ->
                (now.clone() as Calendar).apply {
                    setTime(minute / 60, minute % 60)
                    if (timeInMillis <= now.timeInMillis) add(Calendar.DAY_OF_YEAR, 1)
                }.timeInMillis
            }
            val taskPause = plan.optLong("pauseAtMillis").takeIf {
                plan.optBoolean("protect") && plan.optJSONObject("taskLock") != null && it > now.timeInMillis
            }
            val nextStepTime = quoteTime?.let { DevicePlan(context).nextFocusTime(plan, now) }
            val date = listOfNotNull(quoteTime, nextStepTime, taskPause).minOrNull()?.let {
                (now.clone() as Calendar).apply { timeInMillis = it }
            }
            schedule(context, wallpaper, 102, date)
        }

        private fun Calendar.setTime(hour: Int, minute: Int) {
            set(Calendar.HOUR_OF_DAY, hour.coerceIn(0, 23))
            set(Calendar.MINUTE, minute.coerceIn(0, 59))
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }

        private fun schedule(context: Context, action: String, request: Int, date: Calendar?) {
            val alarm = context.getSystemService(AlarmManager::class.java)
            val operation = PendingIntent.getBroadcast(context, request,
                Intent(context, FocousAlarm::class.java).setAction(action),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            if (date == null) alarm.cancel(operation)
            else alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, date.timeInMillis, operation)
        }
    }
}

