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
        val minute = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)
        val first = plan.optInt("firstQuoteMinute", 480).coerceIn(0, 1439)
        val second = plan.optInt("secondQuoteMinute", 1200).coerceIn(0, 1439)
        val quoteDay = now.clone() as Calendar
        if (frequency > 0 && minute < first) quoteDay.add(Calendar.DAY_OF_YEAR, -1)
        val variation = if (twice && (minute >= second || minute < first)) 1 else 0
        val day = (quoteDay.get(Calendar.DAY_OF_YEAR) + quoteDay.get(Calendar.YEAR)) *
            (if (twice) 2 else 1)
        val personal = plan.optJSONArray("wallpaperQuotes")?.let { list ->
            (0 until minOf(list.length(), 8)).map { list.optString(it).trim().take(100) }.filter(String::isNotEmpty)
        }.orEmpty()
        val rotation = personal.ifEmpty { quotes }
        val quote = rotation[(day + variation) % rotation.size]
        val (background, accent) = when (plan.optString("wallpaperTheme")) {
            "ember" -> Color.rgb(40, 24, 20) to Color.rgb(255, 163, 110)
            "ice" -> Color.rgb(22, 31, 44) to Color.rgb(174, 215, 255)
            "violet" -> Color.rgb(35, 27, 51) to Color.rgb(221, 196, 255)
            "slate" -> Color.rgb(25, 31, 33) to Color.rgb(180, 230, 214)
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

