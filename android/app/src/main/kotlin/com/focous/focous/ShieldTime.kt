package com.focous.focous

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import java.util.Calendar

/**
 * Android may leave the underlying activity resumed behind an overlay.
 * Record only the time our full-screen shield was actually attached. Both
 * live timelines and the seven-day usage report subtract the intersection
 * with foreground intervals, never a flat deduction from a daily total.
 */
internal object ShieldTime {
    private data class Span(val app: String, val from: Long, val to: Long)
    private val history = mutableMapOf<String, MutableList<Span>>()
    private var active: Span? = null
    private val owners = mutableSetOf<String>()
    private lateinit var store: SharedPreferences

    private fun load(context: Context) {
        if (::store.isInitialized) return
        store = context.applicationContext.getSharedPreferences("focous_shield_time", Context.MODE_PRIVATE)
        val rows = runCatching { JSONArray(store.getString("ranges", "[]").orEmpty()) }.getOrNull()
        if (rows != null) {
            for (i in 0 until rows.length()) {
                val row = rows.optJSONArray(i) ?: continue
                add(Span(row.optString(0), row.optLong(1), row.optLong(2)))
            }
        }
        // After process death the overlay is gone. Never deduct time beyond
        // the last checkpoint, even if the device was powered off.
        store.getString("app", null)?.let {
            add(Span(it, store.getLong("from", 0), store.getLong("to", 0)))
        }
        persist()
    }

    private fun add(span: Span) {
        if (span.from <= 0 || span.to <= span.from || span.app.isBlank()) return
        history.getOrPut(span.app) { mutableListOf() }.add(span)
    }

    private fun persist() {
        val cutoff = Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, -8) }.timeInMillis
        val rows = JSONArray()
        for (spans in history.values) {
            spans.removeAll { it.to < cutoff }
            for (span in spans) rows.put(JSONArray().put(span.app).put(span.from).put(span.to))
        }
        store.edit().putString("ranges", rows.toString()).remove("app").remove("from").remove("to").apply()
    }

    @Synchronized
    fun visible(context: Context, app: String, source: String = "app") {
        load(context)
        val now = System.currentTimeMillis()
        active?.let { if (it.app != app || now < it.to) finish() }
        owners.add(source)
        val previous = active
        if (previous != null && previous.app == app && now - previous.to in 0L..14_999L) return
        val start = previous?.from ?: now
        active = Span(app, start, now)
        store.edit().putString("app", app).putLong("from", start).putLong("to", now).apply()
    }

    @Synchronized
    fun hidden(source: String = "app") {
        owners.remove(source)
        if (owners.isEmpty()) finish()
    }

    private fun finish() {
        owners.clear()
        val span = active ?: return
        active = null
        add(span.copy(to = System.currentTimeMillis()))
        persist()
    }

    @Synchronized
    fun uncovered(context: Context, app: String, from: Long, until: Long): Long {
        if (until <= from) return 0L
        load(context)
        var visible = until - from
        for (span in history[app].orEmpty()) {
            if (span.to <= from || span.from >= until) continue
            visible -= minOf(until, span.to) - maxOf(from, span.from)
        }
        active?.takeIf { it.app == app && it.from < until }?.let {
            visible -= until - maxOf(from, it.from)
        }
        return visible.coerceAtLeast(0L)
    }
}
