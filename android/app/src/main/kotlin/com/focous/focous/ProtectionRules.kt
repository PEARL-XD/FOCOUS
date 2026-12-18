package com.focous.focous

import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

internal data class AppRule(
    val packageName: String, val name: String, val minutes: Int, val hard: Boolean,
    val message: String, val nudgeMinutes: Int, val earlyNudge: Boolean, val firm: Boolean,
    val openingPause: Boolean,
) {
    fun prompt(default: String): String = message.ifBlank {
        if (firm) "Put it down. Start what you planned." else default
    }

    fun checkpoint(visitMilliseconds: Long): Int =
        if (nudgeMinutes <= 0) 0 else (visitMilliseconds / (nudgeMinutes * 60_000L)).toInt()

    fun timeCheckMessage(step: FocusStep?, usage: String): String {
        val instruction = when {
            step == null -> "Check what is left on your plan."
            step.started -> "Pick up where you left off · ${step.title}"
            else -> "Give ${step.title} five minutes."
        }
        return listOf(usage, instruction, prompt("")).filter { it.isNotBlank() }.joinToString("\n")
    }
}

internal data class Restriction(val key: String, val title: String, val detail: String, val hard: Boolean) {
    val scheduled: Boolean get() = key.startsWith("schedule:")
}

internal data class BudgetUsage(val name: String, val consumed: Int, val remaining: Int) {
    override fun toString(): String = "$consumed min used · $remaining min left"
}

internal class ProtectionRules(plan: JSONObject, private val now: Calendar, canLimit: (String) -> Boolean) {
    private val defaultHard = plan.optString("mode") == "hard"
    val apps = DevicePlan.entries(plan.optJSONArray("limits")).mapNotNull { item ->
        val id = item.optString("package")
        if (!canLimit(id)) return@mapNotNull null
        val hard = when (item.optString("mode")) {
            "hard" -> true
            "reminder" -> false
            else -> defaultHard
        }
        AppRule(id, item.optString("name").ifBlank { id }, minutes(item), hard,
            item.optString("nudgeText").take(100), item.optInt("nudgeMinutes", 10).coerceIn(0, 30),
            item.optBoolean("earlyNudge", true), item.optBoolean("firmNudge"),
            item.optBoolean("openingPause"))
    }.associateBy { it.packageName }

    private val groups = DevicePlan.entries(plan.optJSONArray("sharedBudgets")).mapNotNull { item ->
        val id = item.optString("id")
        val members = members(item)
        if (id.isBlank() || members.isEmpty()) return@mapNotNull null
        Budget(id, item.optString("name").ifBlank { "Shared budget" }, minutes(item), members)
    }

    private val blocks = DevicePlan.entries(plan.optJSONArray("focusBlocks")).mapNotNull { item ->
        val id = item.optString("id")
        val members = members(item)
        val from = item.optInt("startMinute", -1)
        val until = item.optInt("endMinute", -1)
        val days = item.optJSONArray("days") ?: return@mapNotNull null
        if (id.isBlank() || members.isEmpty() || from !in 0..1439 || until !in 0..1439 || from == until) {
            return@mapNotNull null
        }
        val weekdays = (0 until days.length()).map(days::optInt).filter { it in 1..7 }.toSet()
        if (weekdays.isEmpty()) return@mapNotNull null
        Block(id, item.optString("name").ifBlank { "Focus block" }, from, until, weekdays, members)
    }

    private val quickApps = plan.optJSONObject("quickFocus")?.let {
        if (it.optLong("until") > now.timeInMillis) members(it) else emptySet()
    }.orEmpty()
    private val taskLock = plan.optJSONObject("taskLock")
    private val taskApps = taskLock?.let(::members).orEmpty()
    private val taskStep = taskLock?.optString("stepId")?.takeIf { it.isNotBlank() }?.let { id ->
        DevicePlan.activeSteps(plan).firstOrNull { it.optString("id") == id && !it.optBoolean("done") }
            ?.let { FocusStep(id, it.optString("title"), it.optBoolean("started")) }
    }

    val hasHard = apps.values.any { it.hard || it.openingPause } || blocks.isNotEmpty() || quickApps.isNotEmpty() ||
        (taskStep != null && taskApps.isNotEmpty())
    val hasReminder = apps.values.any { !it.hard }
    private val day = (now.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1
    private val minute = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)

    val scheduledNow: Boolean get() = blocks.any { it.active(day, minute) }

    // Use local calendar dates, including the end of a block that began yesterday.
    fun nextBlockChange(): Long? {
        var next: Long? = null
        fun consider(weekday: Int, minuteOfDay: Int) {
            val clock = (now.clone() as Calendar).apply {
                add(Calendar.DAY_OF_YEAR, (weekday - day + 7) % 7)
                set(Calendar.HOUR_OF_DAY, minuteOfDay / 60)
                set(Calendar.MINUTE, minuteOfDay % 60)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
                if (timeInMillis <= now.timeInMillis) add(Calendar.DAY_OF_YEAR, 7)
            }
            next = minOf(next ?: Long.MAX_VALUE, clock.timeInMillis)
        }
        for (block in blocks) for (weekday in block.days) {
            consider(weekday, block.start)
            consider(if (block.end < block.start) weekday % 7 + 1 else weekday, block.end)
        }
        return next
    }

    fun restriction(app: AppRule, usage: Map<String, Long>): Restriction? {
        if (taskFor(app) != null) return Restriction(
            "schedule:task", "Finish the task first",
            "Mark the selected step done to lift this lock.", hard = true,
        )
        if (app.packageName in quickApps) return Restriction(
            "schedule:quick", "Focus block is active",
            "${app.name} is blocked for this focus session.", hard = true,
        )
        val block = blocks.firstOrNull { app.packageName in it.apps && it.active(day, minute) }
        if (block != null) return Restriction(
            "schedule:${block.id}", "${block.name} is active",
            "${app.name} is blocked during ${block.name}.", hard = true,
        )
        val group = groups.firstOrNull { app.packageName in it.apps }
        if (group != null && group.apps.sumOf { usage[it] ?: 0L } >= group.minutes * 60_000L) {
            return Restriction(
                "group:${group.id}:${group.minutes}", "${group.name} budget reached",
                "Apps in ${group.name} used their shared ${group.minutes} min today.", app.hard,
            )
        }
        if ((usage[app.packageName] ?: 0L) >= app.minutes * 60_000L) {
            return Restriction(
                "app:${app.minutes}", "${app.name} limit reached",
                "You used your ${app.minutes} min on ${app.name}.", app.hard,
            )
        }
        return null
    }

    fun taskFor(app: AppRule): FocusStep? = taskStep.takeIf { app.packageName in taskApps }
    val lockedStep: FocusStep? get() = taskStep.takeIf { taskApps.isNotEmpty() }

    fun atBudget(usage: Map<String, Long>): Boolean =
        apps.values.any { (usage[it.packageName] ?: 0L) >= it.minutes * 60_000L } ||
            groups.any { group -> group.apps.sumOf { usage[it] ?: 0L } >= group.minutes * 60_000L }

    fun usageSummary(app: AppRule, usage: Map<String, Long>, earnedUntil: Long?, now: Long): String {
        val own = summary(app.name, usage[app.packageName] ?: 0L, app.minutes)
        if (earnedUntil != null) {
            val remaining = ((earnedUntil - now).coerceAtLeast(0L) + 59_999L) / 60_000L
            return "$own · $remaining min of earned time left"
        }
        val group = groups.firstOrNull { app.packageName in it.apps } ?: return own.toString()
        val shared = summary(group.name, group.apps.sumOf { usage[it] ?: 0L }, group.minutes)
        return shared.name.let { "$own\n$it: $shared" }
    }

    private fun summary(name: String, used: Long, limit: Int): BudgetUsage {
        val consumed = (used / 60_000L).toInt()
        return BudgetUsage(name, consumed, (limit - consumed).coerceAtLeast(0))
    }

    private fun minutes(item: JSONObject): Int {
        val weekday = item.optInt("minutes", 30)
        val weekend = now.get(Calendar.DAY_OF_WEEK) in setOf(Calendar.SATURDAY, Calendar.SUNDAY)
        return (if (weekend) item.optInt("weekendMinutes", weekday) else weekday).coerceIn(1, 720)
    }

    private fun members(item: JSONObject): Set<String> {
        val array: JSONArray = item.optJSONArray("apps") ?: return emptySet()
        return (0 until array.length()).map(array::optString).filter { it in apps }.toSet()
    }

    private data class Budget(val id: String, val name: String, val minutes: Int, val apps: Set<String>)

    private data class Block(
        val id: String, val name: String, val start: Int, val end: Int, val days: Set<Int>, val apps: Set<String>,
    ) {
        fun active(day: Int, minute: Int): Boolean {
            if (start < end) return day in days && minute in start until end
            val previous = (day + 5) % 7 + 1
            return (day in days && minute >= start) || (previous in days && minute < end)
        }
    }
}
