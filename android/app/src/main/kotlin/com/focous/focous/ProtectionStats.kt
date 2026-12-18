package com.focous.focous

import android.content.Context
import android.os.SystemClock
import org.json.JSONObject
import java.util.Calendar

internal object ProtectionStats {
    private const val file = "focous_protection_history"
    private const val historyKey = "daily"
    private var lastDay = ""
    private var lastWrite = 0L
    private var lastBudgetHit = false

    @Synchronized
    fun record(
        context: Context, day: String, usage: Map<String, Long>, hitBudget: Boolean, blockedApp: String?,
    ) {
        if (usage.isEmpty()) return
        val elapsed = SystemClock.elapsedRealtime()
        if (lastDay == day && blockedApp == null && (!hitBudget || lastBudgetHit) &&
            elapsed - lastWrite < 60_000L) return

        val prefs = context.getSharedPreferences(file, Context.MODE_PRIVATE)
        val history = read(context)
        val row = history.optJSONObject(day) ?: JSONObject()
        val apps = row.optJSONObject("usage") ?: JSONObject()
        for ((app, millis) in usage) {
            apps.put(app, maxOf(apps.optLong(app), millis / 1_000L))
        }
        val hit = row.optBoolean("hitBudget") || hitBudget
        row.put("usage", apps)
        row.put("hitBudget", hit)
        if (blockedApp != null) row.put("blocks", row.optInt("blocks") + 1)
        history.put(day, row)
        if (lastDay != day) {
            val cutoff = DevicePlan.todayKey(Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, -60) })
            for (key in history.keys().asSequence().filter { it < cutoff }.toList()) history.remove(key)
        }
        prefs.edit().putString(historyKey, history.toString()).apply()
        lastDay = day
        lastWrite = elapsed
        lastBudgetHit = hit
    }

    @Synchronized
    fun snapshot(context: Context): List<Map<String, Any>> {
        val history = read(context)
        return history.keys().asSequence().sortedDescending().mapNotNull { day ->
            val row = history.optJSONObject(day) ?: return@mapNotNull null
            val usage = row.optJSONObject("usage") ?: return@mapNotNull null
            mapOf(
                "day" to day, "blocks" to row.optInt("blocks"), "budgetObserved" to true,
                "hitBudget" to row.optBoolean("hitBudget"),
                "usageSeconds" to usage.keys().asSequence().sumOf { usage.optLong(it) },
            )
        }.toList()
    }

    private fun read(context: Context): JSONObject {
        val prefs = context.getSharedPreferences(file, Context.MODE_PRIVATE)
        return runCatching { JSONObject(prefs.getString(historyKey, "{}").orEmpty()) }
            .getOrElse { JSONObject() }
    }
}
