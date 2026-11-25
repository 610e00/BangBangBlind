package com.example.bangbangblind_demo

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import kotlin.math.min
import kotlin.math.roundToInt

class DigitV6Preprocessor {

    companion object {
        const val WIDTH = 48
        const val HEIGHT = 96
    }

    fun preprocess(imageBytes: ByteArray): FloatArray {
        require(imageBytes.isNotEmpty()) {
            "Digit image is empty"
        }

        require(imageBytes.size <= 10 * 1024 * 1024) {
            "Digit image exceeds 10 MB"
        }

        val source = BitmapFactory.decodeByteArray(
            imageBytes,
            0,
            imageBytes.size,
            BitmapFactory.Options().apply {
                inPreferredConfig = Bitmap.Config.ARGB_8888
            }
        ) ?: error("Failed to decode digit image")

        val canvasBitmap = Bitmap.createBitmap(
            WIDTH,
            HEIGHT,
            Bitmap.Config.ARGB_8888
        )

        try {
            val scale = min(
                WIDTH.toFloat() / source.width,
                HEIGHT.toFloat() / source.height
            )

            val newWidth = (source.width * scale)
                .roundToInt().coerceIn(1, WIDTH)

            val newHeight = (source.height * scale)
                .roundToInt().coerceIn(1, HEIGHT)

            val left = (WIDTH - newWidth) / 2
            val top = (HEIGHT - newHeight) / 2

            val canvas = Canvas(canvasBitmap)
            canvas.drawColor(Color.BLACK)

            val paint = Paint(Paint.FILTER_BITMAP_FLAG)

            canvas.drawBitmap(
                source,
                Rect(0, 0, source.width, source.height),
                RectF(
                    left.toFloat(),
                    top.toFloat(),
                    (left + newWidth).toFloat(),
                    (top + newHeight).toFloat()
                ),
                paint
            )

            val pixels = IntArray(WIDTH * HEIGHT)
            canvasBitmap.getPixels(
                pixels, 0, WIDTH, 0, 0, WIDTH, HEIGHT
            )

            val plane = WIDTH * HEIGHT
            val tensor = FloatArray(3 * plane)

            for (i in pixels.indices) {
                val pixel = pixels[i]

                tensor[i] =
                    Color.red(pixel) / 255.0f

                tensor[plane + i] =
                    Color.green(pixel) / 255.0f

                tensor[2 * plane + i] =
                    Color.blue(pixel) / 255.0f
            }

            return tensor
        } finally {
            source.recycle()
            canvasBitmap.recycle()
        }
    }
}
