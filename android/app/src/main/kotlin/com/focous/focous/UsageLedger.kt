package com.focous.focous

/**
 * More than one activity may be resumed. A brief launcher resume/pause
 * must not erase the activity that is still visible underneath. Only charge
 * the most recent activity, and never bill time spent behind a shield.
 */
internal class UsageLedger(
    private val uncovered: (String, Long, Long) -> Long,
) {
    private data class Key(val app: String, val activity: String?)
    private class Visit(val app: String, val number: Long, var used: Long = 0)
    private val resumed = linkedMapOf<Key, Visit>()
    private val totals = mutableMapOf<String, Long>()
    private var selected = emptySet<String>()
    private var dayStart = 0L
    private var since = 0L
    private var sequence = 0L
    private var paused: Visit? = null
    private var pausedAt = 0L
    private val active: Visit? get() = resumed.values.lastOrNull()

    fun reset(apps: Set<String>, from: Long) {
        selected = apps
        dayStart = from
        since = from
        totals.clear()
        resumed.clear()
        paused = null
    }

    private fun elapsed(visit: Visit, until: Long): Long {
        val start = maxOf(since, dayStart)
        return if (until <= start || visit.app !in selected) 0 else uncovered(visit.app, start, until)
    }

    private fun settle(at: Long) {
        val previous = active
        if (previous != null && previous.app in selected) {
            val delta = elapsed(previous, at)
            totals[previous.app] = (totals[previous.app] ?: 0L) + delta
            previous.used += delta
        }
        since = at
    }

    fun resume(app: String, activity: String?, at: Long) {
        settle(at)
        val key = Key(app, activity)
        val visit = active?.takeIf { it.app == app }
            ?: paused?.takeIf { it.app == app && at - pausedAt in 0L..1000L }
            ?: resumed[key]
            ?: Visit(app, ++sequence)
        resumed.remove(key)
        resumed[key] = visit
        paused = null
    }

    fun pause(app: String, activity: String?, at: Long) {
        val key = Key(app, activity)
        if (!resumed.containsKey(key)) return
        settle(at)
        val previous = active
        resumed.remove(key)
        if (previous !== active && previous?.app == app) {
            paused = previous
            pausedAt = at
        }
    }

    fun screenOff(at: Long) {
        settle(at)
        resumed.clear()
        paused = null
    }

    fun sample(at: Long): UsageSample {
        val current = active
        val extra = current?.let { elapsed(it, at) } ?: 0L
        val amounts = selected.associateWith { app ->
            (totals[app] ?: 0L) + (if (app == current?.app) extra else 0L)
        }
        return UsageSample(current?.app, current?.number ?: sequence, amounts, (current?.used ?: 0L) + extra)
    }
}
