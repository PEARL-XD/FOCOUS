package com.focous.focous

import android.app.AppOpsManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.os.Process
import android.provider.Settings
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

internal data class FocusStep(val id: String, val title: String, val started: Boolean)
internal data class EarnedTime(val app: String, val until: Long)
internal enum class ProtectionCoverage { OFF, PARTIAL, FULL }

internal class DevicePlan(private val context: Context) {
    private val prefs = context.getSharedPreferences(storageName, Context.MODE_PRIVATE)

    fun encoded(): String? = prefs.getString("plan", null)

    fun data(): JSONObject = encoded()?.let { runCatching { JSONObject(it) }.getOrNull() }
        ?: JSONObject()

    val syncPending: Boolean get() = prefs.contains(syncKey)

    // Commit the plan with a retry marker. Service failures after this point
    // must never tell Flutter to roll back a durable plan.
    fun save(encoded: String, transaction: SharedPreferences.Editor? = null) {
        val edit = transaction ?: prefs.edit()
        val current = JSONObject(encoded)
        val previous = data()
        val retry = syncPending
        if (!retry) edit.putString(syncKey, previous.toString())
        check(edit.putString("plan", encoded).commit()) { "Plan storage failed." }
        reconcile(previous, current, retry)
    }

    fun retrySync() {
        if (!syncPending) return
        val current = data()
        reconcile(current, current, true)
    }

    fun maintainSchedule(work: () -> Unit) {
        try {
            work()
        } catch (error: Exception) {
            if (!syncPending) prefs.edit().putString(syncKey, encoded() ?: "{}").apply()
            Log.w("DevicePlan", "Schedule restoration needs retry", error)
        }
    }

    fun restoreSchedules(includeCalendar: Boolean = false) {
        val current = data()
        maintainSchedule { StepAlarms.restore(context, current) }
        maintainSchedule { FocousAlarm.scheduleTimer(context, current) }
        if (includeCalendar) {
            maintainSchedule { FocousAlarm.scheduleWeekly(context, current) }
            maintainSchedule { FocousAlarm.scheduleWallpaper(context, current) }
        }
    }

    private fun reconcile(previous: JSONObject, current: JSONObject, retry: Boolean) {
        var failed = false
        fun attempt(name: String, work: () -> Unit) {
            try {
                work()
            } catch (error: Exception) {
                failed = true
                Log.w("DevicePlan", "Saved plan, retrying $name on next sync", error)
            }
        }
        if (retry) attempt("old reminders") {
            val baseline = JSONObject(prefs.getString(syncKey, null) ?: "{}")
            StepAlarms.update(context, baseline, current)
        }
        attempt("scheduled reminders") {
            if (previous !== current) StepAlarms.update(context, previous, current)
            if (retry) StepAlarms.restore(context, current)
        }
        attempt("timer and calendar") { FocousAlarm.updateChanged(context, previous, current, retry) }
        attempt("widget") { DailyFocusWidget.refresh(context, current) }
        attempt("app protection") { updateMonitor() }
        attempt("quiet focus") {
            if (retry) QuietFocus.sync(context, current)
            else QuietFocus.updateIfChanged(context, previous, current)
        }
        if (!failed) prefs.edit().remove(syncKey).apply()
    }

    fun rules(plan: JSONObject, now: Calendar = Calendar.getInstance()) =
        ProtectionRules(plan, now, ::canLimit)

    fun canLimit(id: String): Boolean =
        id.isNotBlank() && id != context.packageName && id !in protectedPackages &&
            id !in launchers && !id.contains("permissioncontroller") && !id.contains("packageinstaller")

    private val launchers: Set<String> by lazy {
        context.packageManager.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), 0)
            .map { it.activityInfo.packageName }
            .toSet()
    }

    fun focusStep(plan: JSONObject, now: Calendar = Calendar.getInstance(), currentRules: ProtectionRules? = null): FocusStep? {
        val pause = plan.optLong("pauseAtMillis")
        if (plan.optBoolean("protect") && (pause <= 0 || pause > now.timeInMillis) && plan.optJSONObject("taskLock") != null) {
            (currentRules ?: rules(plan, now)).lockedStep?.let { return it }
        }
        return selectStep(plan, now, unfinished(plan)) ?: selectStep(plan, now, unfinished(plan, true))
    }

    private fun selectStep(plan: JSONObject, now: Calendar, steps: List<JSONObject>): FocusStep? {
        val today = todayKey(now)
        val minute = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)
        val due = steps.filter { step ->
            val day = step.optString("day")
            day < today || (day == today && step.optInt("startMinute", -1) <= minute)
        }
        val recoveryId = plan.optString("recoveryStepId")
        val sessionId = plan.optJSONObject("session")?.optString("stepId")
        val started = steps.filter { it.optBoolean("started") }
        val selected = due.firstOrNull { it.optString("id") == recoveryId }
            ?: started.firstOrNull { it.optString("id") == sessionId }
            ?: started.maxByOrNull { it.optLong("startedAtMillis", -1) }
            ?: due.minWithOrNull(compareBy<JSONObject> { it.optString("day") }.thenBy { it.optInt("startMinute", -1) })
            ?: return null
        return FocusStep(selected.optString("id"), selected.optString("title"), selected.optBoolean("started"))
    }

    // The widget and Opening Pause can offer an early start without making the
    // step due for ordinary reminders.
    fun upcomingToday(plan: JSONObject, today: String): FocusStep? {
        fun earliest(other: Boolean) = unfinished(plan, other).filter { it.optString("day") == today }
            .minByOrNull { it.optInt("startMinute", -1) }
            ?.let { FocusStep(it.optString("id"), it.optString("title"), it.optBoolean("started")) }
        return earliest(false) ?: earliest(true)
    }

    fun nextFocusTime(plan: JSONObject, now: Calendar): Long? {
        if (focusStep(plan, now) != null) {
            return plan.optLong("pauseAtMillis").takeIf {
                plan.optBoolean("protect") && plan.optJSONObject("taskLock") != null && it > now.timeInMillis
            }
        }
        val format = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).apply { timeZone = now.timeZone }
        return (unfinished(plan) + unfinished(plan, true)).mapNotNull { step ->
            val minute = step.optInt("startMinute", 0).coerceIn(0, 1439)
            val time = String.format(Locale.US, "%02d:%02d", minute / 60, minute % 60)
            val date = runCatching { format.parse("${step.optString("day")} $time") }.getOrNull()
            date?.time?.takeIf { it > now.timeInMillis }
        }.minOrNull()
    }

    private fun unfinished(plan: JSONObject, other: Boolean = false): List<JSONObject> =
        entries(plan.optJSONArray(if (other) "otherGoalSteps" else "steps"))
        .filter { !it.optBoolean("done") && it.optString("id").isNotBlank() &&
            it.optString("title").isNotBlank() && it.optString("day").isNotBlank() }

    fun pending(plan: JSONObject, today: String = todayKey()): Int {
        return activeSteps(plan).count {
            !it.optBoolean("done") && it.optString("day").let { day -> day.isNotBlank() && day <= today }
        }
    }

    fun canEarnTime(plan: JSONObject, today: String): Boolean =
        prefs.getString("earnedDay", null) != today && pending(plan, today) == 0 &&
            activeSteps(plan).any {
                it.optString("day") == today && it.optBoolean("done")
            }

    fun earnedTime(today: String): EarnedTime? =
        if (prefs.getString("earnedDay", null) == today) {
            prefs.getString("earnedApp", null)?.let { EarnedTime(it, prefs.getLong("earnedUntil", 0L)) }
        } else null

    fun redeemTime(app: String, today: String, now: Long): Boolean =
        canEarnTime(data(), today) && prefs.edit()
            .putString("earnedDay", today)
            .putString("earnedApp", app)
            .putLong("earnedUntil", now + 5 * 60_000L)
            .commit()

    fun usageEnabled(): Boolean {
        val ops = context.getSystemService(AppOpsManager::class.java)
        val mode = if (Build.VERSION.SDK_INT >= 29) {
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
        } else {
            @Suppress("DEPRECATION")
            ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    fun overlayEnabled(): Boolean = Settings.canDrawOverlays(context)

    fun notificationsEnabled(): Boolean = context.getSystemService(NotificationManager::class.java)
        .areNotificationsEnabled()

    fun coverage(
        plan: JSONObject, rules: ProtectionRules, now: Long = System.currentTimeMillis(),
        usage: Boolean = usageEnabled(), overlay: Boolean = overlayEnabled(),
        reminders: Boolean = rules.hasReminder && Notes.focusRemindersEnabled(context),
    ): ProtectionCoverage {
        val deadline = plan.optLong("pauseAtMillis")
        if (!plan.optBoolean("protect") || (deadline > 0 && now >= deadline) || !usage) {
            return ProtectionCoverage.OFF
        }
        // Keep working rules in force when access for the other mode is revoked.
        if (!(rules.hasHard && overlay) && !(rules.hasReminder && reminders)) return ProtectionCoverage.OFF
        if ((rules.hasHard && !overlay) || (rules.hasReminder && !reminders)) return ProtectionCoverage.PARTIAL
        return ProtectionCoverage.FULL
    }

    fun updateMonitor() {
        val config = data()
        val service = Intent(context, FocusMonitor::class.java)
        if (coverage(config, rules(config)) == ProtectionCoverage.OFF) {
            context.stopService(service)
        } else if (!FocusMonitor.running) {
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(service)
            else context.startService(service)
        }
    }

    fun wallpaperEnabled(plan: JSONObject) = plan.optInt("wallpaperFrequency") > 0

    companion object {
        const val storageName = "focous_plan"
        private const val syncKey = "pendingPlanSync"
        const val actionExtra = "focous.action"
        private val protectedPackages = setOf(
            "android", "com.android.systemui", "com.android.settings", "com.android.phone",
            "com.android.dialer", "com.google.android.dialer", "com.android.emergency",
            "com.google.android.apps.safetyhub", "com.android.server.telecom", "com.google.android.gms"
        )

        fun entries(array: JSONArray?): List<JSONObject> =
            if (array == null) emptyList() else (0 until array.length()).mapNotNull(array::optJSONObject)

        fun activeSteps(plan: JSONObject): List<JSONObject> =
            entries(plan.optJSONArray("steps")) + entries(plan.optJSONArray("otherGoalSteps"))

        fun todayKey(now: Calendar = Calendar.getInstance()): String =
            SimpleDateFormat("yyyy-MM-dd", Locale.US).apply { timeZone = now.timeZone }.format(now.time)
    }
}

