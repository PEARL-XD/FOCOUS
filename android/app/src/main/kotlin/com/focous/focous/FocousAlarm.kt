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
    private const val monitorChannel = "monitor"
    private const val reminderChannel = "focus_nudges"
    private const val weeklyChannel = "weekly_check_in"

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
    }

    fun monitor(context: Context): Notification {
        channels(context)
        return builder(context, monitorChannel).setContentTitle("FOCOUS protection")
            .setContentText("Watching the app limits you chose.")
            .setOngoing(true).setOnlyAlertOnce(true)
            .setContentIntent(open(context, "focus", 201)).build()
    }

    fun nudge(context: Context, step: FocusStep?, goal: String, restriction: Restriction?): Boolean {
        if (!DevicePlan(context).notificationsEnabled()) return false
        channels(context)
        val manager = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26 &&
            manager.getNotificationChannel(reminderChannel)?.importance == NotificationManager.IMPORTANCE_NONE
        ) return false
        val message = when {
            step == null -> "Choose a five-minute step for $goal."
            step.started -> "${step.title}\nTry just 5 more minutes."
            else -> "${step.title}\nGive it five minutes."
        }
        val action = step?.let { StepAlarms.activity(context, it.id, "focusStep") }
            ?: open(context, "start", 210)
        val notice = builder(context, reminderChannel)
            .setContentTitle(when {
                restriction != null -> restriction.title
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
        val intent = Intent(context, MainActivity::class.java).putExtra(DevicePlan.actionExtra, action)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(context, request, intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }
}

class FocousAlarm : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val prefs = DevicePlan(context)
        val plan = prefs.data()
        when (intent.action) {
            weekly -> {
                if (plan.optBoolean("checkIn") && prefs.notificationsEnabled()) {
                    Notes.checkIn(context, prefs.pending(plan))
                }
                scheduleWeekly(context, plan)
            }
            wallpaper -> {
                scheduleWallpaper(context, plan)
                refreshWallpaper(context, plan)
            }
            else -> {
                scheduleWeekly(context, plan)
                scheduleWallpaper(context, plan)
                StepAlarms.restore(context, plan)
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

        internal fun updateChanged(context: Context, before: JSONObject, after: JSONObject) {
            StepAlarms.update(context, before, after)
            if (listOf("checkIn", "checkInDay", "checkInHour", "checkInMinute")
                    .any { before.opt(it) != after.opt(it) }) scheduleWeekly(context, after)
            val prefs = DevicePlan(context)
            val now = Calendar.getInstance()
            val previousStep = prefs.focusStep(before, now)
            val nextStep = prefs.focusStep(after, now)
            if (previousStep?.id != nextStep?.id || previousStep?.title != nextStep?.title) {
                Notes.clearFocusNudge(context)
            }

            val settingsChanged = listOf("wallpaperFrequency", "wallpaperTarget", "wallpaperTheme")
                .any { before.opt(it) != after.opt(it) }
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

        private fun scheduleWeekly(context: Context, plan: JSONObject) {
            val date = if (plan.optBoolean("checkIn")) {
                val wanted = plan.optInt("checkInDay", 7).coerceIn(1, 7) % 7 + 1
                Calendar.getInstance().apply {
                    val offset = (wanted - get(Calendar.DAY_OF_WEEK) + 7) % 7
                    add(Calendar.DAY_OF_YEAR, offset)
                    setTime(plan.optInt("checkInHour", 19), plan.optInt("checkInMinute"))
                    if (timeInMillis <= System.currentTimeMillis()) add(Calendar.DAY_OF_YEAR, 7)
                }
            } else null
            schedule(context, weekly, 101, date)
        }

        private fun scheduleWallpaper(context: Context, plan: JSONObject, now: Calendar = Calendar.getInstance()) {
            val hours = when (plan.optInt("wallpaperFrequency")) {
                1 -> listOf(8)
                2 -> listOf(8, 20)
                else -> emptyList()
            }
            val quoteTime = hours.minOfOrNull { hour ->
                (now.clone() as Calendar).apply {
                    setTime(hour, 0)
                    if (timeInMillis <= now.timeInMillis) add(Calendar.DAY_OF_YEAR, 1)
                }.timeInMillis
            }
            val date = quoteTime?.let {
                val nextStepTime = DevicePlan(context).nextFocusTime(plan, now)
                (now.clone() as Calendar).apply { timeInMillis = minOf(it, nextStepTime ?: it) }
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

