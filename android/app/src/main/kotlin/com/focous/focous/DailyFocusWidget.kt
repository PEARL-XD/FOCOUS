package com.focous.focous

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

class DailyFocusWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val views = render(context, DevicePlan(context).data())
        for (id in ids) manager.updateAppWidget(id, views)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action != completeAction) return
        val id = intent.data?.lastPathSegment ?: return
        try {
            val store = DevicePlan(context)
            val previous = store.data()
            val current = JSONObject(previous.toString())
            val now = System.currentTimeMillis()
            if (!markDone(current, id, now)) {
                refresh(context, previous)
                return
            }
            val prefs = context.getSharedPreferences(DevicePlan.storageName, Context.MODE_PRIVATE)
            val events = completions(context).put(id, now)
            val activeIds = DevicePlan.activeSteps(current).map { it.optString("id") }.toSet()
            val expired = events.keys().asSequence().filter {
                it !in activeIds && events.optLong(it) < now - journalLifetime
            }.toList()
            expired.forEach(events::remove)
            // Save the new plan and its unacknowledged change together. A save queued
            // by a backgrounding Flutter view can still merge this completion.
            store.save(current.toString(), prefs.edit().putString(completionKey, events.toString()))
            StepAlarms.clear(context, id)
        } catch (error: Exception) {
            Log.e("DailyFocusWidget", "Could not complete a widget step", error)
            refresh(context)
        }
    }

    companion object {
        private const val completeAction = "com.focous.focous.WIDGET_COMPLETE"
        private const val completionKey = "widgetCompletions"
        private const val journalLifetime = 7 * 24 * 60 * 60 * 1000L

        fun refresh(context: Context, plan: JSONObject = DevicePlan(context).data()) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, DailyFocusWidget::class.java))
            if (ids.isNotEmpty()) manager.updateAppWidget(ids, render(context, plan))
        }

        private fun render(context: Context, plan: JSONObject): RemoteViews {
            val today = DevicePlan.todayKey()
            val steps = DevicePlan.activeSteps(plan)
            val done = steps.count { it.optString("day") == today && it.optBoolean("done") }
            val left = steps.count {
                val day = it.optString("day")
                day.isNotBlank() && day <= today && !it.optBoolean("done")
            }
            val device = DevicePlan(context)
            val next = device.focusStep(plan) ?: device.upcomingToday(plan, today)
            val stepId = next?.id
            val title = next?.title
                ?: if (done > 0 && left == 0) "Today’s work is done" else "Plan your next step"
            val open = PendingIntent.getActivity(context, 0,
                Intent(context, InternalActionActivity::class.java).apply {
                    data = Uri.parse("focous://widget/today")
                    putExtra(DevicePlan.actionExtra, "today")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                }, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            return RemoteViews(context.packageName, R.layout.daily_focus_widget).apply {
                setTextViewText(R.id.widget_step, title)
                setTextViewText(R.id.widget_progress, "$done done · $left left")
                setOnClickPendingIntent(R.id.widget_body, open)
                setViewVisibility(R.id.widget_actions, if (stepId.isNullOrBlank()) View.GONE else View.VISIBLE)
                if (!stepId.isNullOrBlank()) {
                    setOnClickPendingIntent(R.id.widget_start, StepAlarms.activity(context, stepId, "quickStep"))
                    val mark = PendingIntent.getBroadcast(context, 0,
                        Intent(context, DailyFocusWidget::class.java).apply {
                            action = completeAction
                            data = Uri.Builder().scheme("focous").authority("widget-done").appendPath(stepId).build()
                        }, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
                    setOnClickPendingIntent(R.id.widget_done, mark)
                }
            }
        }

        private fun completions(context: Context): JSONObject {
            val prefs = context.getSharedPreferences(DevicePlan.storageName, Context.MODE_PRIVATE)
            return runCatching { JSONObject(prefs.getString(completionKey, "{}") ?: "{}") }.getOrDefault(JSONObject())
        }

        internal fun mergeCompletions(context: Context, encoded: String): String {
            val events = completions(context)
            if (events.length() == 0) return encoded
            val plan = JSONObject(encoded)
            var changed = false
            for (id in events.keys()) if (markDone(plan, id, events.optLong(id))) changed = true
            return if (changed) plan.toString() else encoded
        }

        internal fun acknowledge(context: Context, encoded: String) {
            val events = completions(context)
            if (events.length() == 0) return
            val steps = DevicePlan.activeSteps(JSONObject(encoded))
            val acknowledged = events.keys().asSequence().filter { id ->
                steps.any { it.optString("id") == id && it.optBoolean("done") &&
                    it.optLong("completedAtMillis") >= events.optLong(id) }
            }.toList()
            if (acknowledged.isNotEmpty()) {
                acknowledged.forEach(events::remove)
                context.getSharedPreferences(DevicePlan.storageName, Context.MODE_PRIVATE)
                    .edit().putString(completionKey, events.toString()).apply()
            }
        }

        private fun markDone(plan: JSONObject, id: String, time: Long): Boolean {
            val goal = DevicePlan.entries(plan.optJSONArray("savedGoals")).firstOrNull { goal ->
                !goal.optBoolean("archived") && DevicePlan.entries(goal.optJSONArray("steps"))
                    .any { it.optString("id") == id }
            }
            val step = DevicePlan.entries((goal ?: plan).optJSONArray("steps"))
                .firstOrNull { it.optString("id") == id && !it.optBoolean("done") } ?: return false
            val session = plan.optJSONObject("session")
            if (goal == null && session?.optString("stepId") == id) {
                val started = session.optLong("startMillis", step.optLong("startedAtMillis", -1))
                val end = session.optLong("endMillis")
                val finished = minOf(end, time)
                val history = plan.optJSONArray("focusHistory") ?: JSONArray()
                if (started >= 0 && finished > started && DevicePlan.entries(history).none { it.optLong("started") == started }) {
                    history.put(JSONObject().put("goalId", plan.optString("goalId", "first"))
                        .put("title", step.optString("title")).put("started", started)
                        .put("finished", finished).put("ranFullTime", finished == end))
                    plan.put("focusHistory", history)
                }
                plan.remove("session")
            }
            if (plan.optString("recoveryStepId") == id) plan.remove("recoveryStepId")
            if (plan.optJSONObject("taskLock")?.optString("stepId") == id) plan.remove("taskLock")
            val mirror = DevicePlan.entries(plan.optJSONArray("otherGoalSteps")).firstOrNull { it.optString("id") == id }
            val completedDay = DevicePlan.todayKey(Calendar.getInstance().apply { timeInMillis = time })
            for (item in listOfNotNull(step, mirror)) {
                item.put("done", true).put("started", false).put("completedAtMillis", time)
                    .put("completedDay", completedDay)
                item.remove("startedAtMillis")
            }
            return true
        }
    }
}
