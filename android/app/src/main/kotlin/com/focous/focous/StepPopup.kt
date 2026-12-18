package com.focous.focous

import android.app.KeyguardManager
import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.Gravity
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import java.lang.ref.WeakReference

internal object StepPopup {
    private val handler = Handler(Looper.getMainLooper())
    private var view: WeakReference<LinearLayout>? = null
    private var current: Prompt? = null

    private data class Prompt(
        val id: String,
        val title: String,
        val heading: String,
        val message: String?,
        val primary: Pair<String, String>?,
        val secondary: Pair<String, String?>,
        val ringing: Boolean = false,
        val recovery: Boolean = false,
    )

    fun show(context: Context, event: StepEvent, ringing: Boolean) = show(
        context, Prompt(
            event.id, event.title,
            if (event.hard) "FOCOUS · HARD REMINDER" else "FOCOUS · STEP REMINDER",
            if (event.hard) null else "A late start still moves you forward.",
            "Start step" to "startStep",
            if (event.hard) "Dismiss" to "hardQuote" else "Later" to "promptStep",
            ringing = ringing,
        ),
    )

    fun showRecovery(context: Context, step: FocusStep) = show(
        context, Prompt(
            step.id, step.title, "FOCOUS · PICK UP WHERE YOU LEFT OFF",
            "You already started this step. Try just 5 more minutes.",
            "Try 5 more minutes" to "focusStep",
            "Close" to null,
            recovery = true,
        ),
    )

    fun showUsage(context: Context, app: AppRule, minute: Int, usage: String, step: FocusStep?) {
        val message = app.timeCheckMessage(step, usage)
        show(context, Prompt(
            step?.id ?: "usage", "$minute minutes in ${app.name}", "FOCOUS · TIME CHECK",
            message,
            step?.let { (if (it.started) "Try 5 more minutes" else "Start 5 minutes") to "focusStep" },
            "Close" to null,
            recovery = true,
        ))
    }

    private fun show(context: Context, prompt: Prompt) {
        val app = context.applicationContext
        if (!Settings.canDrawOverlays(app) ||
            !app.getSystemService(PowerManager::class.java).isInteractive ||
            app.getSystemService(KeyguardManager::class.java).isKeyguardLocked
        ) return
        val previous = current
        if (previous == prompt ||
            (previous?.ringing == true && !prompt.ringing) ||
            (previous?.recovery == false && prompt.recovery)
        ) return
        hide(previous?.id)
        val dark = Color.rgb(25, 30, 26)
        val lime = Color.rgb(213, 246, 117)
        val muted = Color.rgb(173, 184, 169)
        fun dp(value: Int): Int = (value * app.resources.displayMetrics.density).toInt()
        val card = LinearLayout(app).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(18), dp(13), dp(18), dp(12))
            background = GradientDrawable().apply {
                cornerRadius = dp(17).toFloat()
                setColor(dark)
                setStroke(dp(1), Color.rgb(135, 155, 83))
            }
            elevation = dp(20).toFloat()
        }
        fun label(text: String, size: Float, color: Int, bold: Boolean) {
            card.addView(TextView(app).apply {
                this.text = text
                textSize = size
                setTextColor(color)
                setPadding(0, dp(4), 0, dp(4))
                if (bold) setTypeface(typeface, Typeface.BOLD)
            })
        }
        label(prompt.heading, 12f, lime, true)
        label(prompt.title, 21f, Color.WHITE, true)
        prompt.message?.let { label(it, 15f, muted, false) }
        // The scheduled prompt has three actions. Keep the full-step action
        // on its own row so larger text still fits on a small phone.
        val actions = LinearLayout(app)
        fun button(text: String, primary: Boolean, run: () -> Unit) {
            val fullWidth = primary && !prompt.recovery
            val row = if (fullWidth) card else actions
            row.addView(Button(app).apply {
                this.text = text
                isAllCaps = false
                minHeight = dp(48)
                setPadding(dp(6), dp(8), dp(6), dp(8))
                setTextColor(if (primary) dark else Color.WHITE)
                background = GradientDrawable().apply {
                    cornerRadius = dp(10).toFloat()
                    setColor(if (primary) lime else Color.rgb(34, 41, 35))
                }
                setOnClickListener { run() }
            }, LinearLayout.LayoutParams(if (fullWidth) -1 else 0, -2, if (fullWidth) 0f else 1f).apply {
                if (!fullWidth && row.childCount == 0) marginEnd = dp(6)
                topMargin = dp(8)
            })
        }
        prompt.primary?.let { button(it.first, true) { open(app, prompt.id, it.second) } }
        if (!prompt.recovery) {
            button("Start 5 min", false) { open(app, prompt.id, "quickStep") }
        }
        button(prompt.secondary.first, false) {
            val action = prompt.secondary.second
            if (action == null) hide(prompt.id) else open(app, prompt.id, action)
        }
        card.addView(actions)
        val type = if (Build.VERSION.SDK_INT >= 26) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else {
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE
            }
        val width = minOf(app.resources.displayMetrics.widthPixels - dp(24), dp(420))
        val parameters = WindowManager.LayoutParams(
            width, -2, type, WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE, PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.CENTER
        }
        val manager = app.getSystemService(WindowManager::class.java)
        runCatching {
            manager.addView(card, parameters)
            val attached = WeakReference(card)
            view = attached
            current = prompt
            if (!prompt.ringing) handler.postDelayed({ if (view === attached) hide(prompt.id) }, 45_000L)
        }
    }

    private fun open(context: Context, id: String, action: String) {
        // Keep the visible overlay until the activity starts so Android can attribute the launch.
        runCatching { context.startActivity(StepAlarms.stepIntent(context, id, action)) }
    }

    fun hideRecovery(id: String? = null) {
        val prompt = current ?: return
        if (prompt.recovery && (id == null || prompt.id == id)) hide(prompt.id)
    }

    fun hide(id: String?) {
        if (id != current?.id) return
        val old = view?.get()
        if (old != null) runCatching { old.context.getSystemService(WindowManager::class.java).removeView(old) }
        view = null
        current = null
    }
}
