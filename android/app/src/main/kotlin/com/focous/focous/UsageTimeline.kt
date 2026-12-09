package com.focous.focous

import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import java.util.Calendar

internal data class UsageSample(val foreground: String?, val visit: Long, val milliseconds: Map<String, Long>)

internal class UsageTimeline(context: Context) {
    private val manager = context.getSystemService(UsageStatsManager::class.java)
    private var tracked = emptySet<String>()
    private var dayStart = 0L
    private var cursor = 0L
    private var foreground: String? = null
    private var lastResumed: String? = null
    private var visit = 0L
    private var activity: String? = null
    private var since = 0L
    private val totals = mutableMapOf<String, Long>()

    fun sample(selected: Set<String>, now: Long = System.currentTimeMillis()): UsageSample {
        val today = midnight(now)
        if (selected != tracked || today.timeInMillis != dayStart || now < cursor) {
            val start = today.timeInMillis
            today.add(Calendar.DAY_OF_YEAR, -1)
            reset(selected, start, today.timeInMillis)
        }

        if (now > cursor) {
            val events = readEvents(cursor, now) ?: return UsageSample(null, visit, emptyMap())
            val event = UsageEvents.Event()
            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                consume(event)
            }
            cursor = now
        }

        return UsageSample(foreground, visit, usageAt(now))
    }

    // Used on a separate timeline so a history read cannot change the live daily counters.
    fun recent(selected: Set<String>, now: Long = System.currentTimeMillis()): Map<String, Any> {
        if (selected.isEmpty()) return emptyMap()
        val end = midnight(now)
        val weekStart = (end.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, -7) }
        val lookback = (weekStart.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, -1) }
        val events = readEvents(lookback.timeInMillis, end.timeInMillis) ?: return emptyMap()
        val first = UsageEvents.Event()
        if (!events.getNextEvent(first)) return emptyMap()

        // Android may retain just a few days of events. Exclude the first partial day
        // and express the average over the remaining window, never over missing days.
        val start = midnight(first.timeStamp).apply { add(Calendar.DAY_OF_YEAR, 1) }
        if (start.before(weekStart)) start.timeInMillis = weekStart.timeInMillis
        if (!start.before(end)) return emptyMap()

        val startMillis = start.timeInMillis
        val dayEnds = mutableListOf<Long>()
        while (start.before(end)) {
            start.add(Calendar.DAY_OF_YEAR, 1)
            dayEnds += start.timeInMillis
        }
        val recorded = BooleanArray(dayEnds.size)
        var day = 0
        reset(selected, startMillis, first.timeStamp)
        consume(first)
        val event = UsageEvents.Event()
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            while (day < dayEnds.size && event.timeStamp >= dayEnds[day]) day++
            if (day < dayEnds.size && event.timeStamp >= startMillis) recorded[day] = true
            consume(event)
        }

        val days = recorded.count { it }
        if (days == 0) return emptyMap()
        return mapOf(
            "days" to days,
            "seconds" to usageAt(end.timeInMillis).mapValues { it.value / 1000L }
        )
    }

    private fun readEvents(from: Long, until: Long): UsageEvents? = try {
        manager.queryEvents(from, until)
    } catch (_: SecurityException) {
        null
    }

    private fun midnight(at: Long): Calendar = Calendar.getInstance().apply {
        timeInMillis = at
        set(Calendar.HOUR_OF_DAY, 0)
        set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }

    private fun reset(selected: Set<String>, windowStart: Long, firstRead: Long) {
        tracked = selected.toSet()
        dayStart = windowStart
        cursor = firstRead
        since = firstRead
        foreground = null
        lastResumed = null
        activity = null
        totals.clear()
    }

    private fun consume(event: UsageEvents.Event) {
        when (event.eventType) {
            UsageEvents.Event.ACTIVITY_RESUMED -> {
                if (event.packageName != lastResumed) {
                    lastResumed = event.packageName
                    visit++
                }
                switchTo(event.packageName, event.className, event.timeStamp)
            }
            UsageEvents.Event.ACTIVITY_PAUSED -> {
                if (event.packageName == foreground && (event.className == activity || activity == null)) {
                    switchTo(null, null, event.timeStamp)
                }
            }
            UsageEvents.Event.SCREEN_NON_INTERACTIVE,
            UsageEvents.Event.KEYGUARD_SHOWN,
            UsageEvents.Event.DEVICE_SHUTDOWN,
            UsageEvents.Event.DEVICE_STARTUP -> {
                lastResumed = null
                switchTo(null, null, event.timeStamp)
            }
        }
    }

    private fun usageAt(at: Long): Map<String, Long> = tracked.associateWith { packageName ->
        (totals[packageName] ?: 0L) + if (foreground == packageName) elapsed(at) else 0L
    }

    private fun switchTo(next: String?, nextActivity: String?, at: Long) {
        val active = foreground
        if (active != null && active in tracked) {
            totals[active] = (totals[active] ?: 0L) + elapsed(at)
        }
        foreground = next
        activity = nextActivity
        since = at
    }

    private fun elapsed(until: Long): Long = (until - maxOf(since, dayStart)).coerceAtLeast(0)
}
