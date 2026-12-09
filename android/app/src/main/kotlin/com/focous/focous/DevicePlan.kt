package com.focous.focous

import android.app.AppOpsManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Process
import android.provider.Settings
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

internal data class FocusStep(val id: String, val title: String, val started: Boolean)

internal class DevicePlan(private val context: Context) {
    private val prefs = context.getSharedPreferences("focous_plan", Context.MODE_PRIVATE)

    fun encoded(): String? = prefs.getString("plan", null)

    fun data(): JSONObject = encoded()?.let { runCatching { JSONObject(it) }.getOrNull() }
        ?: JSONObject()

    fun save(encoded: String) {
        JSONObject(encoded)
        check(prefs.edit().putString("plan", encoded).commit()) { "Plan storage failed." }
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

    fun focusStep(plan: JSONObject, now: Calendar = Calendar.getInstance()): FocusStep? {
        val steps = unfinished(plan)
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

    fun nextFocusTime(plan: JSONObject, now: Calendar): Long? {
        if (focusStep(plan, now) != null) return null
        val format = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).apply { timeZone = now.timeZone }
        return unfinished(plan).mapNotNull { step ->
            val minute = step.optInt("startMinute", 0).coerceIn(0, 1439)
            val time = String.format(Locale.US, "%02d:%02d", minute / 60, minute % 60)
            val date = runCatching { format.parse("${step.optString("day")} $time") }.getOrNull()
            date?.time?.takeIf { it > now.timeInMillis }
        }.minOrNull()
    }

    private fun unfinished(plan: JSONObject): List<JSONObject> = entries(plan.optJSONArray("steps"))
        .filter { !it.optBoolean("done") && it.optString("id").isNotBlank() &&
            it.optString("title").isNotBlank() && it.optString("day").isNotBlank() }

    fun pending(plan: JSONObject): Int {
        val today = todayKey()
        return entries(plan.optJSONArray("steps")).count {
            !it.optBoolean("done") && it.optString("day").let { day -> day.isNotBlank() && day <= today }
        }
    }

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

    fun canMonitor(plan: JSONObject, rules: ProtectionRules, now: Long = System.currentTimeMillis()): Boolean {
        val deadline = plan.optLong("pauseAtMillis")
        return plan.optBoolean("protect") && (deadline <= 0 || now < deadline) && usageEnabled() &&
            ((rules.hasHard && overlayEnabled()) || (rules.hasReminder && notificationsEnabled()))
    }

    fun updateMonitor() {
        val config = data()
        val service = Intent(context, FocusMonitor::class.java)
        if (!canMonitor(config, rules(config))) {
            context.stopService(service)
        } else if (!FocusMonitor.running) {
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(service)
            else context.startService(service)
        }
    }

    fun wallpaperEnabled(plan: JSONObject) = plan.optInt("wallpaperFrequency") > 0

    companion object {
        const val actionExtra = "focous.action"
        private val protectedPackages = setOf(
            "android", "com.android.systemui", "com.android.settings", "com.android.phone",
            "com.android.dialer", "com.google.android.dialer", "com.android.emergency",
            "com.google.android.apps.safetyhub", "com.android.server.telecom", "com.google.android.gms"
        )

        fun entries(array: JSONArray?): List<JSONObject> =
            if (array == null) emptyList() else (0 until array.length()).mapNotNull(array::optJSONObject)

        fun todayKey(now: Calendar = Calendar.getInstance()): String =
            SimpleDateFormat("yyyy-MM-dd", Locale.US).apply { timeZone = now.timeZone }.format(now.time)
    }
}

