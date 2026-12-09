package com.focous.focous

import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

internal data class AppRule(val packageName: String, val name: String, val minutes: Int, val hard: Boolean)

internal data class Restriction(val key: String, val title: String, val detail: String, val hard: Boolean)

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
        AppRule(id, item.optString("name").ifBlank { id }, minutes(item), hard)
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

    val hasHard = apps.values.any { it.hard } || blocks.isNotEmpty()
    val hasReminder = apps.values.any { !it.hard }
    private val day = (now.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1
    private val minute = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)

    fun restriction(app: AppRule, usage: Map<String, Long>): Restriction? {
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
