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
    private var pendingAction: String? = null
    private var channel: MethodChannel? = null
    private var wantedNotifications = false
    private var hadExactAlarms: Boolean? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pendingAction = intent.getStringExtra(DevicePlan.actionExtra)
        StepAlarms.acceptAction(this, pendingAction)
        val device = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.focous/device")
        channel = device
        device
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "load" -> result.success(plan.encoded())
                    "save" -> runCatching {
                        val previous = plan.data()
                        plan.save(call.arguments as String)
                        val current = plan.data()
                        FocousAlarm.updateChanged(this, previous, current)
                        plan.updateMonitor()
                    }.fold({ result.success(null) }, { result.error("save", it.message, null) })
                    "status" -> background(result) {
                        val usage = plan.usageEnabled()
                        val config = plan.data()
                        val configured = plan.rules(config)
                        val seconds = if (usage && configured.apps.isNotEmpty()) {
                            timeline.sample(configured.apps.keys).milliseconds.mapValues { it.value / 1000 }
                        } else emptyMap()
                        mapOf(
                            "usageAccess" to usage,
                            "overlay" to plan.overlayEnabled(),
                            "notifications" to plan.notificationsEnabled(),
                            "exactAlarms" to StepAlarms.exact(this),
                            "running" to (FocusMonitor.running && plan.canMonitor(config, configured)),
                            "usage" to seconds,
                        )
                    }
                    "recentUsage" -> background(result) {
                        val names = (call.arguments as? List<*>).orEmpty().filterIsInstance<String>()
                            .filter(plan::canLimit).toSet()
                        if (plan.usageEnabled()) UsageTimeline(this).recent(names)
                        else emptyMap<String, Any>()
                    }
                    "apps" -> background(result) { installedApps() }
                    "permission" -> runCatching {
                        openPermission(call.arguments as String)
                    }.fold({ result.success(null) }, { result.error("permission", it.message, null) })
                    "wallpaper" -> background(result) {
                        MotivationalWallpaper.apply(this)
                        null
                    }
                    "takeAction" -> {
                        val action = pendingAction ?: intent.getStringExtra(DevicePlan.actionExtra)
                        pendingAction = null
                        intent.removeExtra(DevicePlan.actionExtra)
                        result.success(action)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onResume() {
        super.onResume()
        Notes.channels(this)
        runCatching { plan.updateMonitor() }
        val exact = StepAlarms.exact(this)
        if (exact != hadExactAlarms) {
            hadExactAlarms = exact
            StepAlarms.restore(this, plan.data())
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        pendingAction = intent.getStringExtra(DevicePlan.actionExtra)
        StepAlarms.acceptAction(this, pendingAction)
        if (pendingAction != null) channel?.invokeMethod("actionReady", null)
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
            "exactAlarms" -> if (Build.VERSION.SDK_INT >= 31 && !StepAlarms.exact(this)) {
                startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:$packageName")))
            }
            "overlay" -> startActivity(Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")
            ))
            "notifications" -> {
                if (Build.VERSION.SDK_INT >= 33 &&
                    checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
                    (!wantedNotifications || shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS))
                ) {
                    wantedNotifications = true
                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 63)
                } else {
                    startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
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
