package com.focous.focous

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.app.KeyguardManager
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import java.net.URI
import java.util.Locale

class WebsiteBlocker : AccessibilityService() {
    private val handler = Handler(Looper.getMainLooper())
    private val windows by lazy { getSystemService(WindowManager::class.java) }
    private val keyguard by lazy { getSystemService(KeyguardManager::class.java) }
    private val preferences by lazy { getSharedPreferences(DevicePlan.storageName, MODE_PRIVATE) }
    private var domains = emptySet<String>()
    private var browsers = setOf(chrome)
    private var shield: View? = null
    private var blockedDomain: String? = null
    private val refresh = Runnable { checkAddress() }
    private val changes = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        if (key == "plan") readRules()
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        preferences.registerOnSharedPreferenceChangeListener(changes)
        readRules()
    }

    private fun readRules() {
        val plan = DevicePlan(this).data()
        val list = plan.optJSONArray("blockedWebsites")
        domains = if (plan.optBoolean("websiteProtection") && list != null) {
            (0 until minOf(50, list.length())).mapNotNull { domain(list.optString(it)) }.toSet()
        } else emptySet()
        val enabled = if (domains.isNotEmpty() && plan.optBoolean("extraBrowsers"))
            setOf(chrome, "com.chrome.beta", "com.brave.browser", "com.microsoft.emmx")
        else setOf(chrome)
        if (enabled != browsers) {
            browsers = enabled
            serviceInfo = serviceInfo.apply { packageNames = enabled.toTypedArray() }
        }
        handler.removeCallbacks(refresh)
        if (domains.isEmpty()) hide() else handler.post(refresh)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (domains.isEmpty()) return
        handler.removeCallbacks(refresh)
        handler.postDelayed(refresh, 120)
    }

    private fun checkAddress() {
        if (domains.isEmpty() || keyguard.isKeyguardLocked) { hide(); return }
        val root = rootInActiveWindow
        val browser = root?.packageName?.toString()
        if (root == null || browser == null || browser !in browsers) { hide(); return }
        val address = root.findAccessibilityNodeInfosByViewId("$browser:id/url_bar")
            .firstOrNull { it.isVisibleToUser && !it.isFocused }
            ?.text?.toString()
        val host = address?.let(::domain)
        val match = domains.firstOrNull { host == it || host?.endsWith(".$it") == true }
        if (match == null) {
            hide()
        } else {
            show(match, browser)
            // Clear the overlay even when the next app isn't in the browser list.
            handler.postDelayed(refresh, 350)
        }
    }

    private fun show(domain: String, browser: String) {
        if (blockedDomain == domain && shield != null) {
            ShieldTime.visible(this, browser, "website")
            return
        }
        hide()
        val padding = (24 * resources.displayMetrics.density).toInt()
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(padding, padding, padding, padding)
            setBackgroundColor(Color.rgb(16, 19, 16))
            addView(TextView(this@WebsiteBlocker).apply {
                setText(R.string.website_blocked)
                textSize = 30f
                setTextColor(Color.WHITE)
                gravity = Gravity.CENTER
            })
            addView(TextView(this@WebsiteBlocker).apply {
                text = domain
                textSize = 18f
                gravity = Gravity.CENTER
                setTextColor(Color.rgb(213, 246, 117))
                setPadding(0, padding / 2, 0, padding)
            })
            addView(Button(this@WebsiteBlocker).apply {
                setText(R.string.website_go_home)
                setOnClickListener { performGlobalAction(GLOBAL_ACTION_HOME) }
            })
        }
        val layout = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.OPAQUE,
        )
        runCatching { windows.addView(content, layout) }.onSuccess {
            shield = content
            blockedDomain = domain
            ShieldTime.visible(this, browser, "website")
        }
    }

    private fun hide() {
        if (shield != null) ShieldTime.hidden("website")
        shield?.let { runCatching { windows.removeViewImmediate(it) } }
        shield = null
        blockedDomain = null
    }

    override fun onInterrupt() { hide() }

    override fun onDestroy() {
        preferences.unregisterOnSharedPreferenceChangeListener(changes)
        handler.removeCallbacksAndMessages(null)
        hide()
        super.onDestroy()
    }

    companion object {
        private const val chrome = "com.android.chrome"

        fun enabled(context: Context): Boolean =
            context.getSystemService(AccessibilityManager::class.java)
                .getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
                .any { it.resolveInfo.serviceInfo.name == WebsiteBlocker::class.java.name }

        private fun domain(address: String): String? {
            val text = address.trim()
            val uri = runCatching { URI(if ("://" in text) text else "https://$text") }.getOrNull() ?: return null
            if (uri.scheme !in setOf("http", "https") || uri.userInfo != null) return null
            return uri.host?.removeSuffix(".")?.lowercase(Locale.ROOT)
        }
    }
}
