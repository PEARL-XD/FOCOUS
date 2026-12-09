package com.focous.focous

import android.app.KeyguardManager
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
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.util.Calendar

class FocusMonitor : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private val prefs by lazy { DevicePlan(this) }
    private val timeline by lazy { UsageTimeline(this) }
    private val windows by lazy { getSystemService(WindowManager::class.java) }
    private val power by lazy { getSystemService(PowerManager::class.java) }
    private val keyguard by lazy { getSystemService(KeyguardManager::class.java) }
    private var overlay: View? = null
    private var shieldedState: Triple<Restriction, FocusStep?, String>? = null
    private var lastVisit: Long? = null
    private var lastStep: Pair<String, String>? = null
    private var day = ""
    private val sentLimit = mutableSetOf<String>()
    private val openingNudge = mutableMapOf<String, Long>()

    private val poll = object : Runnable {
        override fun run() {
            val config = prefs.data()
            val clock = Calendar.getInstance()
            val now = clock.timeInMillis
            val rules = prefs.rules(config, clock)
            if (!prefs.canMonitor(config, rules, now)) {
                removeShield()
                stopSelf()
                return
            }
            if (!power.isInteractive || keyguard.isKeyguardLocked) {
                removeShield()
                StepPopup.hideRecovery()
                lastVisit = null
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
                StepPopup.hideRecovery()
            }
            val next = prefs.focusStep(config, clock)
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
            if (rule == null) {
                removeShield()
                StepPopup.hideRecovery()
            } else {
                val goal = config.optString("goal").ifBlank { "your target" }
                val restriction = rules.restriction(rule, sample.milliseconds)
                val shieldShown = restriction?.hard == true && prefs.overlayEnabled() &&
                    showShield(restriction, next, goal)
                if (!shieldShown) {
                    removeShield()
                    maybeNudge(rule, next, goal, entered || stepChanged, restriction, now)
                }
            }
            handler.postDelayed(this, 1000)
        }
    }

    private fun maybeNudge(
        rule: AppRule, step: FocusStep?, goal: String, entered: Boolean,
        restriction: Restriction?, now: Long,
    ) {
        val resumed = entered && step?.started == true
        val firstLimit = restriction != null &&
            sentLimit.add("${rule.packageName}:${restriction.key}:${restriction.hard}")
        val last = openingNudge[rule.packageName]
        val normalOpening = entered && restriction == null && (last == null || now - last >= 20 * 60_000L)
        if (!resumed && !firstLimit && !normalOpening) return
        if (restriction == null) openingNudge[rule.packageName] = now
        val shown = Notes.nudge(this, step, goal, restriction)
        if (!shown && resumed && (restriction?.hard ?: rule.hard) && step != null) {
            StepPopup.showRecovery(this, step)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = Notes.monitor(this)
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(Notes.monitorId, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(Notes.monitorId, notification)
        }
        running = true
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

    private fun showShield(restriction: Restriction, step: FocusStep?, goal: String): Boolean {
        val state = Triple(restriction, step, goal)
        if (state == shieldedState && overlay != null) return true
        StepPopup.hideRecovery()
        removeShield()

        val backdrop = Color.rgb(16, 19, 16)
        val accent = Color.rgb(213, 246, 117)
        val secondary = Color.rgb(173, 184, 169)
        val frame = ScrollView(this).apply {
            setBackgroundColor(backdrop)
            isFillViewport = true
            isFocusableInTouchMode = true
            contentDescription = "FOCOUS Hard Mode"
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
        text("FOCOUS  /  HARD MODE", 13f, accent, true)
        val headline = if (restriction.key.startsWith("app:")) "Time’s up." else restriction.title
        text(headline, 36f, Color.WHITE, true, 12)
        text("${restriction.detail} Put the next five into $goal.", 18f, secondary, false, 8)
        if (step != null) {
            text(if (step.started) "PICK UP WHERE YOU LEFT OFF" else "YOUR NEXT STEP", 12f, accent, true, 24)
            text(step.title, 24f, Color.WHITE, true)
            if (step.started) text("Try just 5 more minutes.", 16f, secondary, false, 6)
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
            step.started -> "Try 5 more minutes"
            else -> "Start 5 minutes"
        }
        button(startLabel, true) {
            if (step == null) open("start") else open("focusStep", step.id)
        }
        button("Manage limit in FOCOUS", false) { open("focus") }
        button("Go home", false) {
            runCatching { startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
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
        }.isSuccess
    }

    private fun open(action: String, stepId: String? = null) {
        val intent = if (stepId != null) StepAlarms.stepIntent(this, stepId, action)
            else Intent(this, MainActivity::class.java).putExtra(DevicePlan.actionExtra, action)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        runCatching { startActivity(intent) }
    }

    private fun removeShield() {
        overlay?.let { runCatching { windows.removeView(it) } }
        overlay = null
        shieldedState = null
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    companion object {
        @Volatile var running = false
            private set
    }
}
