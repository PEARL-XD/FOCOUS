package com.focous.focous

import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import java.util.Calendar

internal data class UsageSample(
    val foreground: String?,
    val visit: Long,
    val milliseconds: Map<String, Long>,
    val visitMilliseconds: Long = 0L,
)

internal class UsageTimeline(context: Context) {
    private val appContext = context.applicationContext
    private val manager = context.getSystemService(UsageStatsManager::class.java)
    private var tracked = emptySet<String>()
    private var dayStart = 0L
    private var cursor = 0L
    private val ledger = UsageLedger { app, start, end -> ShieldTime.uncovered(appContext, app, start, end) }

    fun sample(selected: Set<String>, now: Long = System.currentTimeMillis()): UsageSample {
        val today = midnight(now)
        if (selected != tracked || today.timeInMillis != dayStart || now < cursor) {
            val start = today.timeInMillis
            today.add(Calendar.DAY_OF_YEAR, -1)
            reset(selected, start, today.timeInMillis)
        }

        if (now > cursor) {
            val events = readEvents(cursor, now) ?: return UsageSample(null, 0L, emptyMap())
            val event = UsageEvents.Event()
            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                consume(event)
            }
            cursor = now
        }

        return ledger.sample(now)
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
            "seconds" to ledger.sample(end.timeInMillis).milliseconds.mapValues { it.value / 1000L }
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
        ledger.reset(tracked, windowStart)
    }

    private fun consume(event: UsageEvents.Event) {
        when (event.eventType) {
            UsageEvents.Event.ACTIVITY_RESUMED ->
                ledger.resume(event.packageName, event.className, event.timeStamp)
            UsageEvents.Event.ACTIVITY_PAUSED, UsageEvents.Event.ACTIVITY_STOPPED ->
                ledger.pause(event.packageName, event.className, event.timeStamp)
            UsageEvents.Event.SCREEN_NON_INTERACTIVE,
            UsageEvents.Event.KEYGUARD_SHOWN,
            UsageEvents.Event.DEVICE_SHUTDOWN,
            UsageEvents.Event.DEVICE_STARTUP -> ledger.screenOff(event.timeStamp)
        }
    }
}
