package com.focous.focous

import android.app.AlarmManager
import android.app.AutomaticZenRule
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.service.notification.Condition
import android.service.notification.ZenPolicy
import org.json.JSONObject
import java.util.Calendar

internal object QuietFocus {
    const val expiryAction = "com.focous.focous.QUIET_FOCUS_END"

    val available: Boolean get() = Build.VERSION.SDK_INT >= 29
    private var nextCheck = Long.MAX_VALUE

    fun allowed(context: Context): Boolean =
        available && context.getSystemService(NotificationManager::class.java).isNotificationPolicyAccessGranted

    fun updateIfChanged(context: Context, before: JSONObject, after: JSONObject) {
        if (listOf("quietFocus", "session", "quickFocus", "protect", "pauseAtMillis", "focusBlocks", "limits")
                .any { before.opt(it)?.toString() != after.opt(it)?.toString() }) {
            sync(context, after)
        }
    }

    // If Android delayed an inexact alarm, the running monitor can catch up.
    fun reconcileIfDue(context: Context, plan: JSONObject, now: Long) {
        if (now >= nextCheck) {
            nextCheck = Long.MAX_VALUE
            runCatching { sync(context, plan) }
        }
    }

    fun sync(context: Context, plan: JSONObject) {
        if (Build.VERSION.SDK_INT < 29 || !allowed(context)) return
        val manager = context.getSystemService(NotificationManager::class.java)
        val condition = Condition.newId(context).appendPath("focus-session").build()
        var id = manager.automaticZenRules.entries.firstOrNull { it.value.conditionId == condition }?.key
        val clock = Calendar.getInstance()
        val now = clock.timeInMillis
        val enabled = plan.optBoolean("quietFocus")
        val pause = plan.optLong("pauseAtMillis").takeIf { it > 0 }
        val protectionActive = enabled && plan.optBoolean("protect") && (pause == null || pause > now)
        val rules = if (protectionActive) DevicePlan(context).rules(plan, clock) else null
        val step = plan.optJSONObject("session")?.optLong("endMillis")?.takeIf { enabled && it > now }
        val quick = plan.optJSONObject("quickFocus")?.optLong("until")?.takeIf { protectionActive && it > now }
        val quiet = step != null || quick != null || rules?.scheduledNow == true
        // Re-evaluate at every boundary. A future start must arm an alarm without
        // silencing notifications yet, and overlapping blocks must stay quiet.
        val deadline = listOfNotNull(step, quick, rules?.nextBlockChange(), pause?.takeIf { protectionActive }).minOrNull()
        nextCheck = deadline ?: Long.MAX_VALUE
        if (quiet && id == null) {
            val policy = ZenPolicy.Builder().allowAlarms(true).allowMedia(true)
                .allowCalls(ZenPolicy.PEOPLE_TYPE_STARRED).allowRepeatCallers(true).build()
            id = manager.addAutomaticZenRule(AutomaticZenRule(
                "FOCOUS focus session", null, ComponentName(context, MainActivity::class.java),
                condition, policy, NotificationManager.INTERRUPTION_FILTER_PRIORITY, true,
            ))
        }
        val alarms = context.getSystemService(AlarmManager::class.java)
        val expiry = PendingIntent.getBroadcast(
            context, 104, Intent(context, FocousAlarm::class.java).setAction(expiryAction),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        when {
            deadline == null -> alarms.cancel(expiry)
            StepAlarms.exact(context) -> {
                try {
                    alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, deadline, expiry)
                } catch (_: SecurityException) {
                    alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, deadline, expiry)
                }
            }
            else -> alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, deadline, expiry)
        }
        if (id != null) {
            manager.setAutomaticZenRuleState(id, Condition(
                condition, "FOCOUS focus session",
                if (quiet) Condition.STATE_TRUE else Condition.STATE_FALSE,
            ))
        }
    }

}
