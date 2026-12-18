package com.focous.focous

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private val plan by lazy { DevicePlan(this) }
    private val timeline by lazy { UsageTimeline(this) }
    private var channel: MethodChannel? = null
    private var wantedNotifications = false
    private var hadExactAlarms: Boolean? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val device = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.focous/device")
        channel = device
        device
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "load" -> {
                        plan.retrySync()
                        result.success(plan.encoded())
                    }
                    "save" -> runCatching {
                        val requested = call.arguments as String
                        val encoded = DailyFocusWidget.mergeCompletions(this, requested)
                        plan.save(encoded)
                        encoded.takeIf { it != requested }
                    }.fold({ result.success(it) }, { result.error("save", it.message, null) })
                    "acknowledgeWidget" -> runCatching {
                        DailyFocusWidget.acknowledge(this, call.arguments as String)
                    }.fold({ result.success(null) }, { result.error("widget", it.message, null) })
                    "status" -> background(result) {
                        val usage = plan.usageEnabled()
                        val overlay = plan.overlayEnabled()
                        val reminders = Notes.focusRemindersEnabled(this)
                        val config = plan.data()
                        val configured = plan.rules(config)
                        val coverage = if (FocusMonitor.running) {
                            plan.coverage(config, configured, usage = usage, overlay = overlay, reminders = reminders)
                        } else ProtectionCoverage.OFF
                        val seconds = if (usage && configured.apps.isNotEmpty()) {
                            timeline.sample(configured.apps.keys).milliseconds.mapValues { it.value / 1000 }
                        } else emptyMap()
                        mapOf(
                            "usageAccess" to usage,
                            "deviceSyncPending" to plan.syncPending,
                            "overlay" to overlay,
                            "notifications" to plan.notificationsEnabled(),
                            "focusReminders" to reminders,
                            "timerAlerts" to Notes.timerAlertsEnabled(this),
                            "weeklyAlerts" to Notes.channelEnabled(this, Notes.weeklyChannel),
                            "usageAlerts" to Notes.channelEnabled(this, Notes.monitorChannel),
                            "stepPings" to Notes.channelEnabled(this, StepAlarms.pingChannel),
                            "alarmControls" to StepAlarms.controlsEnabled(this),
                            "websiteAccess" to WebsiteBlocker.enabled(this),
                            "quietAvailable" to QuietFocus.available,
                            "quietAccess" to QuietFocus.allowed(this),
                            "exactAlarms" to StepAlarms.exact(this),
                            "running" to (coverage == ProtectionCoverage.FULL),
                            "partialProtection" to (coverage == ProtectionCoverage.PARTIAL),
                            "usage" to seconds,
                        )
                    }
                    "recentUsage" -> background(result) {
                        val names = (call.arguments as? List<*>).orEmpty().filterIsInstance<String>()
                            .filter(plan::canLimit).toSet()
                        if (plan.usageEnabled()) UsageTimeline(this).recent(names)
                        else emptyMap<String, Any>()
                    }
                    "protectionStats" -> background(result) { ProtectionStats.snapshot(this) }
                    "apps" -> background(result) { installedApps() }
                    "permission" -> runCatching {
                        openPermission(call.arguments as String)
                    }.fold({ result.success(null) }, { result.error("permission", it.message, null) })
                    "wallpaper" -> background(result) {
                        MotivationalWallpaper.apply(this)
                        null
                    }
                    "takeAction" -> result.success(InternalActionActivity.take(this))
                    else -> result.notImplemented()
                }
            }
    }

    override fun onResume() {
        super.onResume()
        Notes.channels(this)
        StepAlarms.channels(this)
        runCatching { plan.updateMonitor() }
        runCatching { QuietFocus.sync(this, plan.data()) }
        val exact = StepAlarms.exact(this)
        if (exact != hadExactAlarms) {
            hadExactAlarms = exact
            plan.restoreSchedules()
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        channel?.invokeMethod("actionReady", null)
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        worker.execute {
            val outcome = runCatching(work)
            runOnUiThread {
                outcome.fold({ result.success(it) }, { result.error("device", it.message, null) })
            }
        }
    }

    private fun openPermission(permission: String) {
        when (permission) {
            "usage" -> startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
            "websites" -> startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            "quietFocus" -> startActivity(Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS))
            "exactAlarms" -> if (Build.VERSION.SDK_INT >= 31 && !StepAlarms.exact(this)) {
                startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:$packageName")))
            }
            "overlay" -> startActivity(Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")
            ))
            "focusReminders", "timerAlerts", "weeklyAlerts", "usageAlerts", "stepPings", "alarmControls", "notifications" -> {
                if (Build.VERSION.SDK_INT >= 33 &&
                    checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
                    (!wantedNotifications || shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS))
                ) {
                    wantedNotifications = true
                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 63)
                } else if (permission != "notifications" && Build.VERSION.SDK_INT >= 26 &&
                    plan.notificationsEnabled()
                ) {
                    startActivity(Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        .putExtra(Settings.EXTRA_CHANNEL_ID,
                            when (permission) {
                                "timerAlerts" -> Notes.timerChannel
                                "weeklyAlerts" -> Notes.weeklyChannel
                                "usageAlerts" -> Notes.monitorChannel
                                "stepPings" -> StepAlarms.pingChannel
                                "alarmControls" -> StepAlarms.ringChannel
                                else -> Notes.reminderChannel
                            }))
                } else if (Build.VERSION.SDK_INT >= 26) {
                    startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
                } else {
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
                }
            }
        }
    }

    private fun installedApps(): List<Map<String, Any>> {
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return packageManager.queryIntentActivities(launcher, 0)
            .distinctBy { it.activityInfo.packageName }
            .filter { plan.canLimit(it.activityInfo.packageName) }
            .map { entry ->
                val info = entry.activityInfo.applicationInfo
                val item = mutableMapOf<String, Any>(
                    "package" to info.packageName,
                    "name" to packageManager.getApplicationLabel(info).toString()
                )
                runCatching {
                    val drawable = packageManager.getApplicationIcon(info)
                    val image = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888)
                    drawable.setBounds(0, 0, 64, 64)
                    drawable.draw(Canvas(image))
                    item["icon"] = ByteArrayOutputStream().use {
                        image.compress(Bitmap.CompressFormat.PNG, 100, it)
                        it.toByteArray()
                    }
                    image.recycle()
                }
                item
            }
            .sortedBy { (it["name"] as String).lowercase() }
    }
}
