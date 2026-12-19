package com.mafix.mafix_ai

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import java.util.WeakHashMap
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** Draws animated characters. If a reference bitmap is supplied, it is used as
 * the character artwork instead of drawing the built-in vector puppet. */
internal object PuppetArtist {

    // Cache mouth detection per uploaded bitmap so FaceDetector is not run
    // repeatedly while rendering every video frame.
    private val mouthPositionCache = WeakHashMap<Bitmap, MouthCoordinates?>()

    private fun detectMouthPosition(bitmap: Bitmap): MouthCoordinates? {
        synchronized(mouthPositionCache) {
            if (mouthPositionCache.containsKey(bitmap)) {
                return mouthPositionCache[bitmap]
            }
        }

        val detected = MouthPositionResolver.detect(bitmap)

        synchronized(mouthPositionCache) {
            mouthPositionCache[bitmap] = detected
        }

        return detected
    }

    private class Look(
        val height: Float,
        val coat: Int,
        val legs: Int,
        val hair: Int,
        val skin: Int,
        val tie: Int? = null,
        val dress: Boolean = false
    )

    private val teacher = Look(520f, Color.rgb(40, 52, 84), Color.rgb(45, 45, 55),
        Color.rgb(110, 75, 45), Color.rgb(240, 196, 164), tie = Color.rgb(30, 30, 40))
    private val smartBoy = Look(390f, Color.rgb(35, 130, 180), Color.rgb(60, 70, 95),
        Color.rgb(25, 20, 18), Color.rgb(160, 105, 72))
    private val man = Look(520f, Color.rgb(55, 120, 90), Color.rgb(50, 50, 60),
        Color.rgb(25, 20, 18), Color.rgb(150, 98, 68))
    private val woman = Look(490f, Color.rgb(165, 60, 110), Color.rgb(95, 40, 70),
        Color.rgb(35, 25, 20), Color.rgb(170, 115, 80), dress = true)
    private val other = Look(505f, Color.rgb(200, 130, 45), Color.rgb(70, 55, 45),
        Color.rgb(40, 30, 25), Color.rgb(135, 88, 60))

    private fun lookFor(role: String, cast: String): Look = when (role) {
    "husband" -> if (cast == "school") teacher else man
    "wife" -> woman
    "char_husband" -> if (cast == "school") smartBoy else man
    else -> other
    }

    /** Position (0 = off screen, 1 = at its mark) and whether legs are moving. */
    fun walk(seconds: Double, duration: Double, index: Int): Pair<Float, Boolean> {
        val walkTime = min(2.5, duration * 0.2)
        if (walkTime <= 0) return 1f to false
        val enter = (seconds - index * walkTime * 0.2) / walkTime
        if (enter < 1.0) return max(0.0, enter).toFloat() to (enter > 0)
        val leave = (duration - seconds) / walkTime
        if (leave < 1.0) return max(0.0, leave).toFloat() to true
        return 1f to false
    }

    fun draw(
        canvas: Canvas,
        role: String,
        cast: String,
        index: Int,
        count: Int,
        seconds: Double,
        duration: Double,
        frameWidth: Int,
        groundY: Float,
        speaking: Boolean,
        mouth: MouthShape,
        bitmap: Bitmap? = null
    ) {
        val look = lookFor(role, cast)
        val (progress, walking) = walk(seconds, duration, index)

        val mark = frameWidth * (index + 1f) / (count + 1f)
        val fromLeft = mark <= frameWidth / 2f
        val outside = if (fromLeft) -150f else frameWidth + 150f
        var x = outside + (mark - outside) * progress

        // Small idle movement keeps the character from looking frozen.
        val cycle = (seconds + index * 3.7) % 11.0
        var strolling = false
        if (!walking && !speaking && cycle < 2.4) {
            x += sin(cycle / 2.4 * Math.PI).toFloat() * if (fromLeft) 40f else -40f
            strolling = true
        }

        val moving = walking || strolling
        val step = if (moving) sin(seconds * 9.0 + index).toFloat() else 0f
        val bob = if (moving) abs(step) * -8f else sin(seconds * 2.0 + index).toFloat() * 2f

        canvas.save()
        canvas.translate(x, groundY + bob)
        val size = look.height / 520f * if (count > 2) 0.82f else 1f
        canvas.scale(size, size)

        val fill = Paint(Paint.ANTI_ALIAS_FLAG)
        fill.color = Color.argb(60, 0, 0, 0)
        canvas.drawOval(RectF(-100f, -9f, 100f, 9f), fill)

        if (bitmap != null && !bitmap.isRecycled && bitmap.width > 0 && bitmap.height > 0) {
            // Fit the uploaded full-body/portrait image into the character space.
            // The bitmap is drawn with its original transparency and aspect ratio.
            val imagePaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            val target = RectF(-155f, -510f, 155f, -12f)
            val sourceRatio = bitmap.width.toFloat() / bitmap.height.toFloat()
            val targetRatio = target.width() / target.height()
            val fitted = if (sourceRatio > targetRatio) {
                val h = target.width() / sourceRatio
                RectF(target.left, target.centerY() - h / 2f, target.right, target.centerY() + h / 2f)
            } else {
                val w = target.height() * sourceRatio
                RectF(target.centerX() - w / 2f, target.top, target.centerX() + w / 2f, target.bottom)
            }
            canvas.drawBitmap(bitmap, null, fitted, imagePaint)

            // Place the animated mouth using the face position detected in the
            // uploaded image. If detection fails, use the previous fallback.
            if (speaking) {
                val mouthPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = Color.rgb(92, 24, 34)
                }

                val detected = detectMouthPosition(bitmap)

                val mouthRect = if (detected != null) {
                    val centerX = fitted.left + fitted.width() * detected.centerX
                    val centerY = fitted.top + fitted.height() * detected.centerY

                    val halfWidth = fitted.width() * detected.width / 2f
                    val halfHeight = fitted.height() * detected.height / 2f

                    when (mouth) {
                        MouthShape.CLOSED -> RectF(
                            centerX - halfWidth,
                            centerY - halfHeight * 0.15f,
                            centerX + halfWidth,
                            centerY + halfHeight * 0.15f
                        )

                        MouthShape.WIDE -> RectF(
                            centerX - halfWidth * 1.15f,
                            centerY - halfHeight * 1.35f,
                            centerX + halfWidth * 1.15f,
                            centerY + halfHeight * 1.35f
                        )

                        else -> RectF(
                            centerX - halfWidth,
                            centerY - halfHeight,
                            centerX + halfWidth,
                            centerY + halfHeight
                        )
                    }
                } else {
                    // Fallback if automatic face detection fails.
                    when (mouth) {
                        MouthShape.CLOSED -> RectF(-12f, -385f, 12f, -381f)
                        MouthShape.WIDE -> RectF(-17f, -397f, 17f, -372f)
                        else -> RectF(-14f, -392f, 14f, -377f)
                    }
                }

                canvas.drawOval(mouthRect, mouthPaint)
            }
        } else {
            drawVectorCharacter(canvas, look, index, seconds, step, speaking, mouth)
        }

        canvas.restore()
    }

    private fun drawVectorCharacter(
        canvas: Canvas,
        look: Look,
        index: Int,
        seconds: Double,
        step: Float,
        speaking: Boolean,
        mouth: MouthShape
    ) {
        val fill = Paint(Paint.ANTI_ALIAS_FLAG)
        val limb = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
        }

        for (side in listOf(-1f, 1f)) {
            canvas.save()
            canvas.translate(side * 28f, -180f)
            canvas.rotate(step * side * 24f)
            limb.color = look.legs
            limb.strokeWidth = 36f
            canvas.drawLine(0f, 0f, 0f, 158f, limb)
            fill.color = Color.rgb(30, 25, 25)
            canvas.drawOval(RectF(-22f, 150f, 30f, 180f), fill)
            canvas.restore()
        }

        fill.color = look.coat
        canvas.drawRoundRect(RectF(-62f, -345f, 62f, -165f), 36f, 36f, fill)
        if (look.dress) canvas.drawRoundRect(RectF(-76f, -220f, 76f, -100f), 30f, 30f, fill)
        if (look.tie != null) {
            fill.color = Color.WHITE
            canvas.drawRect(-22f, -342f, 22f, -255f, fill)
            fill.color = look.tie
            canvas.drawRect(-7f, -342f, 7f, -262f, fill)
        }

        for (side in listOf(-1f, 1f)) {
            val gesture = if (speaking && side > 0f) -75f + sin(seconds * 5.0).toFloat() * 22f
                else side * -10f + step * -side * 22f
            canvas.save()
            canvas.translate(side * 60f, -315f)
            canvas.rotate(gesture)
            limb.color = look.coat
            limb.strokeWidth = 28f
            canvas.drawLine(0f, 0f, 0f, 122f, limb)
            fill.color = look.skin
            canvas.drawCircle(0f, 138f, 17f, fill)
            canvas.restore()
        }

        canvas.save()
        canvas.translate(0f, -345f)
        if (speaking) canvas.rotate(sin(seconds * 3.0).toFloat() * 4f)
        fill.color = look.hair
        if (look.dress) canvas.drawRoundRect(RectF(-90f, -170f, 90f, 5f), 70f, 70f, fill)
        fill.color = look.skin
        canvas.drawRect(-18f, -30f, 18f, 8f, fill)
        canvas.drawOval(RectF(-72f, -165f, 72f, -12f), fill)
        fill.color = look.hair
        canvas.drawArc(RectF(-76f, -175f, 76f, -55f), 180f, 180f, true, fill)

        val blink = (seconds + index * 1.3) % 3.4 < 0.13
        for (eye in listOf(-28f, 28f)) {
            if (blink) {
                fill.color = Color.rgb(50, 35, 30)
                canvas.drawRect(eye - 13f, -96f, eye + 13f, -92f, fill)
            } else {
                fill.color = Color.WHITE
                canvas.drawOval(RectF(eye - 15f, -108f, eye + 15f, -80f), fill)
                fill.color = Color.rgb(35, 25, 20)
                canvas.drawCircle(eye, -93f, 8f, fill)
            }
        }

        fill.color = Color.rgb(90, 30, 40)
        when (mouth) {
            MouthShape.CLOSED -> canvas.drawRoundRect(RectF(-24f, -50f, 24f, -44f), 3f, 3f, fill)
            MouthShape.WIDE -> canvas.drawOval(RectF(-28f, -66f, 28f, -28f), fill)
            else -> canvas.drawOval(RectF(-22f, -58f, 22f, -36f), fill)
        }
        canvas.restore()
    }
}
