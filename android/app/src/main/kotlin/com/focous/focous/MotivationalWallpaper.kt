package com.focous.focous

import android.app.WallpaperManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.text.StaticLayout
import android.text.TextPaint
import org.json.JSONObject
import java.util.Calendar

internal object MotivationalWallpaper {
    private val quotes = listOf(
        "There is no tomorrow.", "Give the goal five minutes.", "Keep the promise you made.",
        "Do the next hard thing.", "Make today count.", "Take the next step.",
        "You set the target. Move.", "Give this day a direction."
    )

    @Synchronized
    fun apply(context: Context, automatic: Boolean = false) {
        val prefs = DevicePlan(context)
        val plan = prefs.data()
        if (automatic && !prefs.wallpaperEnabled(plan)) return
        val now = Calendar.getInstance()
        val manager = WallpaperManager.getInstance(context)
        check(manager.isWallpaperSupported && manager.isSetWallpaperAllowed) {
            "Wallpaper changes are unavailable on this device."
        }
        val target = when (plan.optString("wallpaperTarget")) {
            "home" -> WallpaperManager.FLAG_SYSTEM
            "both" -> WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK
            else -> WallpaperManager.FLAG_LOCK
        }
        val image = render(plan, prefs.focusStep(plan, now), now)
        try {
            manager.setBitmap(image, null, false, target)
        } finally {
            image.recycle()
        }
    }

    private fun render(plan: JSONObject, step: FocusStep?, now: Calendar): Bitmap {
        val frequency = plan.optInt("wallpaperFrequency")
        val twice = frequency == 2
        val hour = now.get(Calendar.HOUR_OF_DAY)
        val quoteDay = now.clone() as Calendar
        if (frequency > 0 && hour < 8) quoteDay.add(Calendar.DAY_OF_YEAR, -1)
        val variation = if (twice && (hour >= 20 || hour < 8)) 1 else 0
        val day = (quoteDay.get(Calendar.DAY_OF_YEAR) + quoteDay.get(Calendar.YEAR)) *
            (if (twice) 2 else 1)
        val quote = quotes[(day + variation) % quotes.size]
        val (background, accent) = when (plan.optString("wallpaperTheme")) {
            "ember" -> Color.rgb(40, 24, 20) to Color.rgb(255, 163, 110)
            "ice" -> Color.rgb(22, 31, 44) to Color.rgb(174, 215, 255)
            else -> Color.rgb(23, 26, 20) to Color.rgb(213, 246, 117)
        }
        val bitmap = Bitmap.createBitmap(1080, 2400, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(background)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = accent }
        canvas.drawRect(108f, 895f, 245f, 909f, paint)
        fun add(text: String, top: Float, size: Float, color: Int, bold: Boolean): Int {
            val ink = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = size
                this.color = color
                typeface = Typeface.create("sans-serif", if (bold) Typeface.BOLD else Typeface.NORMAL)
            }
            val layout = StaticLayout.Builder.obtain(text, 0, text.length, ink, 850)
                .setLineSpacing(0f, 1.07f).setIncludePad(false).build()
            canvas.save()
            canvas.translate(108f, top)
            layout.draw(canvas)
            canvas.restore()
            return layout.height
        }
        add("FOCOUS", 951f, 33f, accent, true)
        val quoteBottom = add(quote, 1040f, 96f, Color.WHITE, true) + 1040f
        val caption = step?.title ?: plan.optString("goal")
        if (caption.isNotBlank()) {
            add(if (step == null) "YOUR TARGET" else "YOUR NEXT STEP", quoteBottom + 87f, 30f, accent, true)
            add(caption, quoteBottom + 147f, 51f, Color.WHITE, false)
        }
        return bitmap
    }
}

