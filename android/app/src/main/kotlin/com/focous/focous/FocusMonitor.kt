package com.focous.focous

import android.app.KeyguardManager
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONObject
import java.util.Calendar

class FocusMonitor : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private val prefs by lazy { DevicePlan(this) }
    private val timeline by lazy { UsageTimeline(this) }
    private val windows by lazy { getSystemService(WindowManager::class.java) }
    private val power by lazy { getSystemService(PowerManager::class.java) }
    private val keyguard by lazy { getSystemService(KeyguardManager::class.java) }
    private var overlay: View? = null
    private data class ShieldState(
        val packageName: String, val restriction: Restriction, val step: FocusStep?, val goal: String,
        val unfinished: Boolean, val bonus: Boolean, val message: String,
        val openingVisit: Long? = null,
    )
    private data class OpeningAllowance(val packageName: String, val visit: Long, val expiresAt: Long)

    private var shieldedState: ShieldState? = null
    private var openingAllowance: OpeningAllowance? = null
    private var lastVisit: Long? = null
    private var lastBlockedVisit: Long? = null
    private var lastStep: Pair<String, String>? = null
    private var day = ""
    private val sentLimit = mutableSetOf<String>()
    private val openingNudge = mutableMapOf<String, Long>()
    private var visitCheckpoint = 0
    private var usageNotice: Pair<String, String>? = null
    // A rolling schedule may contain hundreds of future steps. Parse it once per save.
    private var lastPlanText: String? = null
    private var cachedPlan = JSONObject()

    private val poll = object : Runnable {
        override fun run() {
            val encoded = prefs.encoded()
            if (encoded != lastPlanText) {
                lastPlanText = encoded
                cachedPlan = encoded?.let { runCatching { JSONObject(it) }.getOrNull() } ?: JSONObject()
            }
            val config = cachedPlan
            val clock = Calendar.getInstance()
            val now = clock.timeInMillis
            QuietFocus.reconcileIfDue(this@FocusMonitor, config, now)
            val rules = prefs.rules(config, clock)
            val overlayAllowed = prefs.overlayEnabled()
            val coverage = prefs.coverage(config, rules, now, overlay = overlayAllowed)
            if (coverage == ProtectionCoverage.OFF) {
                removeShield()
                stopSelf()
                return
            }
            val partial = coverage == ProtectionCoverage.PARTIAL
            if (!power.isInteractive || keyguard.isKeyguardLocked) {
                removeShield()
                StepPopup.hideRecovery()
                lastVisit = null
                lastBlockedVisit = null
                openingAllowance = null
                visitCheckpoint = 0
                updateMonitorNotice(null, partial)
                handler.postDelayed(this, 4000)
                return
            }

            val today = DevicePlan.todayKey(clock)
            if (today != day) {
                day = today
                sentLimit.clear()
                openingNudge.clear()
            }
            val sample = timeline.sample(rules.apps.keys, now)
            val entered = sample.foreground != null && sample.visit != lastVisit
            if (entered) {
                lastVisit = sample.visit
                visitCheckpoint = 0
                StepPopup.hideRecovery()
            }
            val elapsed = SystemClock.elapsedRealtime()
            openingAllowance = openingAllowance?.takeIf {
                (sample.foreground == null || it.packageName == sample.foreground) &&
                    it.visit == sample.visit && it.expiresAt > elapsed
            }
            val next = prefs.focusStep(config, clock, rules)
            val nextKey = next?.let { it.id to it.title }
            val stepChanged = nextKey != lastStep
            if (stepChanged) {
                lastStep = nextKey
                sentLimit.clear()
                openingNudge.clear()
                Notes.clearFocusNudge(this@FocusMonitor)
                StepPopup.hideRecovery()
            }
            val rule = rules.apps[sample.foreground]
            var blockedApp: String? = null
            if (rule == null) {
                updateMonitorNotice(null, partial)
                removeShield()
                StepPopup.hideRecovery()
            } else {
                val goal = config.optString("goal").ifBlank { "your target" }
                val pending = prefs.pending(config, today) > 0
                val original = rules.restriction(rule, sample.milliseconds)
                val earned = prefs.earnedTime(today)?.takeIf {
                    !pending && it.app == rule.packageName && now < it.until && original?.scheduled != true
                }
                val restriction = if (earned == null) original else null
                val usage = rules.usageSummary(rule, sample.milliseconds, earned?.until, now)
                updateMonitorNotice(rule.name to usage, partial)
                val bonus = restriction?.scheduled == false && prefs.canEarnTime(config, today)
                val shieldShown = restriction?.hard == true && overlayAllowed &&
                    showShield(ShieldState(rule.packageName, restriction, rules.taskFor(rule) ?: next, goal,
                        pending, bonus, rule.message)) {
                        val current = Calendar.getInstance()
                        if (prefs.redeemTime(rule.packageName, DevicePlan.todayKey(current), current.timeInMillis)) {
                            removeShield()
                        }
                    }
                if (shieldShown && lastBlockedVisit != sample.visit) {
                    lastBlockedVisit = sample.visit
                    blockedApp = rule.packageName
                }
                val openingShown = restriction?.hard != true && earned == null && rule.openingPause &&
                    overlayAllowed && openingAllowance == null &&
                    showShield(ShieldState(
                        rule.packageName,
                        Restriction("opening", "Open ${rule.name}?", "Your usual limits still apply.", hard = true),
                        next ?: prefs.upcomingToday(config, today), goal, pending, false, "", openingVisit = sample.visit,
                    )) {
                        openingAllowance = OpeningAllowance(rule.packageName, sample.visit,
                            SystemClock.elapsedRealtime() + openingTimeMs)
                        // Recheck the current rules before removing the shield.
                        handler.removeCallbacks(this)
                        handler.post(this)
                    }
                if (!shieldShown && !openingShown) {
                    removeShield()
                    val checkpoint = rule.checkpoint(sample.visitMilliseconds)
                    if (checkpoint > visitCheckpoint) {
                        visitCheckpoint = checkpoint
                        val minutes = checkpoint * rule.nudgeMinutes
                        Notes.nudge(this@FocusMonitor, next, goal, null, usage, minutes, rule)
                        StepPopup.showUsage(this@FocusMonitor, rule, minutes, usage, next)
                    } else if (earned == null) {
                        maybeNudge(rule, next, goal, entered || stepChanged, restriction, now, usage)
                    }
                }
            }
            ProtectionStats.record(this@FocusMonitor, today, sample.milliseconds,
                rules.atBudget(sample.milliseconds), blockedApp)
            val remaining = openingAllowance?.expiresAt?.minus(SystemClock.elapsedRealtime())
            handler.postDelayed(this, remaining?.coerceIn(1, 1000) ?: 1000)
        }
    }

    private fun maybeNudge(
        rule: AppRule, step: FocusStep?, goal: String, entered: Boolean,
        restriction: Restriction?, now: Long, usage: String,
    ) {
        val resumed = rule.earlyNudge && entered && step?.started == true
        val firstLimit = restriction != null &&
            sentLimit.add("${rule.packageName}:${restriction.key}:${restriction.hard}")
        val last = openingNudge[rule.packageName]
        val normalOpening = rule.earlyNudge && entered && restriction == null &&
            (last == null || now - last >= 20 * 60_000L)
        if (!resumed && !firstLimit && !normalOpening) return
        if (restriction == null) openingNudge[rule.packageName] = now
        val shown = Notes.nudge(this, step, goal, restriction, usage, rule = rule)
        if (!shown && resumed && (restriction?.hard ?: rule.hard)) {
            StepPopup.showRecovery(this, step)
        }
    }

    private fun updateMonitorNotice(summary: Pair<String, String>?, partial: Boolean) {
        val notice = if (partial) {
            val usage = summary?.let { "${it.first} · ${it.second}\n" }.orEmpty()
            "FOCOUS · Partial protection" to "${usage}Open Focus to restore missing permissions."
        } else summary
        if (usageNotice == notice) return
        usageNotice = notice
        getSystemService(NotificationManager::class.java).notify(
            Notes.monitorId, Notes.monitor(this, notice?.first, notice?.second),
        )
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        usageNotice = null
        val notification = Notes.monitor(this)
        try {
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(Notes.monitorId, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(Notes.monitorId, notification)
            }
        } catch (error: RuntimeException) {
            // Some devices defer startup until the user opens the app after boot.
            android.util.Log.w("FocusMonitor", "Protection could not start", error)
            runCatching { Notes.restoreNeeded(this) }
            stopSelf(startId)
            return START_NOT_STICKY
        }
        running = true
        runCatching { QuietFocus.sync(this, prefs.data()) }
        getSystemService(NotificationManager::class.java).cancel(Notes.restoreNoticeId)
        handler.removeCallbacks(poll)
        handler.post(poll)
        return START_STICKY
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        removeShield()
        StepPopup.hideRecovery()
        Notes.clearFocusNudge(this)
        running = false
        super.onDestroy()
    }

    private fun showShield(state: ShieldState, useApp: () -> Unit): Boolean {
        if (state == shieldedState && overlay != null) {
            ShieldTime.visible(this, state.packageName)
            return true
        }
        val (_, restriction, step, goal, unfinished, bonus, message, openingVisit) = state
        val opening = openingVisit != null
        StepPopup.hideRecovery()
        removeShield()

        val backdrop = Color.rgb(16, 19, 16)
        val accent = Color.rgb(213, 246, 117)
        val secondary = Color.rgb(173, 184, 169)
        val frame = ScrollView(this).apply {
            setBackgroundColor(backdrop)
            isFillViewport = true
            isFocusableInTouchMode = true
            contentDescription = if (opening) "FOCOUS opening pause" else "FOCOUS Hard Mode"
        }
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(25), dp(50), dp(25), dp(38))
        }
        frame.addView(content)
        fun text(value: String, size: Float, color: Int, bold: Boolean, top: Int = 0) {
            content.addView(TextView(this).apply {
                this.text = value
                textSize = size
                setTextColor(color)
                setTypeface(Typeface.DEFAULT, if (bold) Typeface.BOLD else Typeface.NORMAL)
                setPadding(0, dp(top), 0, dp(6))
            })
        }
        text(if (opening) "FOCOUS  /  OPENING PAUSE" else "FOCOUS  /  HARD MODE", 13f, accent, true)
        val headline = if (restriction.key.startsWith("app:")) "Time’s up." else restriction.title
        text(headline, 36f, Color.WHITE, true, 12)
        text(restriction.detail, 18f, secondary, false, 8)
        if (!opening && !restriction.scheduled && unfinished) {
            text("Your work is still unfinished, and you’re back here. Close this and put five minutes into $goal.",
                18f, Color.WHITE, true, 8)
        } else if (!opening && !restriction.scheduled && !bonus && message.isBlank()) {
            text("You set a limit. Keep that promise to yourself.", 18f, Color.WHITE, true, 8)
        }
        if (bonus) text("Today’s work is done. You earned one five-minute break.", 18f, secondary, false, 8)
        if (!bonus && message.isNotBlank()) text(message, 18f, accent, true, 8)
        if (step != null) {
            text(if (step.started) "PICK UP WHERE YOU LEFT OFF" else "YOUR NEXT STEP", 12f, accent, true, 24)
            text(step.title, 24f, Color.WHITE, true)
            if (!opening && step.started) text("Try just 5 more minutes.", 16f, secondary, false, 6)
        }

        fun button(label: String, primary: Boolean, click: () -> Unit) {
            content.addView(Button(this).apply {
                text = label
                isAllCaps = false
                setTextColor(if (primary) backdrop else Color.WHITE)
                background = GradientDrawable().apply {
                    cornerRadius = dp(12).toFloat()
                    setColor(if (primary) accent else Color.rgb(34, 41, 35))
                }
                setOnClickListener { click() }
            }, LinearLayout.LayoutParams(-1, dp(51)).apply { topMargin = dp(12) })
        }
        val startLabel = when {
            step == null -> "Choose a next step"
            opening -> "Start my next step"
            step.started -> "Try 5 more minutes"
            else -> "Start 5 minutes"
        }
        if (bonus) {
            button("Use my 5 minutes", true, useApp)
        } else if (step != null || unfinished || opening) {
            button(startLabel, true) {
                if (step == null) open("start") else open("focusStep", step.id)
            }
        }
        if (opening) {
            button("Use the app for 2 minutes", false, useApp)
        } else {
            button("Manage limit in FOCOUS", false) { open("focus") }
            button("Go home", false) {
                runCatching { startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
            }
        }

        val overlayType = if (Build.VERSION.SDK_INT >= 26) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else {
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE
            }
        val parameters = WindowManager.LayoutParams(
            -1, -1, overlayType, WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN, PixelFormat.OPAQUE
        ).apply { gravity = Gravity.TOP or Gravity.START }
        return runCatching {
            windows.addView(frame, parameters)
            overlay = frame
            shieldedState = state
            ShieldTime.visible(this, state.packageName)
        }.isSuccess
    }

    private fun open(action: String, stepId: String? = null) {
        val intent = if (stepId != null) StepAlarms.stepIntent(this, stepId, action)
            else Intent(this, InternalActionActivity::class.java).putExtra(DevicePlan.actionExtra, action)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        runCatching { startActivity(intent) }
    }

    private fun removeShield() {
        overlay?.let { runCatching { windows.removeView(it) } }
        ShieldTime.hidden()
        overlay = null
        shieldedState = null
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    companion object {
        private const val openingTimeMs = 120_000L

        @Volatile var running = false
            private set
    }
}
