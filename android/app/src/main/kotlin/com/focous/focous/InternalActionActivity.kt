package com.focous.focous

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import org.json.JSONArray

// Only our own explicit launches and immutable notification/widget PendingIntents
// can enter this activity. The public launcher never consumes command extras.
class InternalActionActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            if (savedInstanceState != null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
            val action = intent.getStringExtra(DevicePlan.actionExtra) ?: return
            if (!valid(action)) return
            enqueue(this, action)
            StepAlarms.acceptAction(this, action)
            startActivity(Intent(this, MainActivity::class.java).addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            ))
        } finally {
            finish()
        }
    }

    private fun valid(command: String): Boolean {
        if (command in setOf("focus", "today", "week", "start")) return true
        val id = command.substringAfter(':', "")
        if (id.isBlank() || ':' in id) return false
        val kind = command.substringBefore(':')
        if (kind !in setOf("startStep", "quickStep", "focusStep", "viewStep", "hardQuote", "promptStep")) return false
        return DevicePlan.activeSteps(DevicePlan(this).data()).any {
            it.optString("id") == id && !it.optBoolean("done")
        } || StepAlarms.event(this, id) != null
    }

    companion object {
        private const val inbox = "pendingActions"
        private fun queue(context: Context) = context.getSharedPreferences(DevicePlan.storageName, MODE_PRIVATE)

        // All writers and readers run on the main thread. Keep successive taps
        // across a cold launch or a 10-second motivational prompt.
        fun enqueue(context: Context, action: String) {
            val prefs = queue(context)
            val actions = JSONArray(prefs.getString(inbox, null) ?: "[]")
            actions.put(action)
            prefs.edit().putString(inbox, actions.toString()).apply()
        }

        fun take(context: Context): String? {
            val prefs = queue(context)
            val actions = JSONArray(prefs.getString(inbox, null) ?: "[]")
            val first = actions.remove(0) as? String ?: return null
            prefs.edit().putString(inbox, actions.toString()).apply()
            return first
        }
    }
}
