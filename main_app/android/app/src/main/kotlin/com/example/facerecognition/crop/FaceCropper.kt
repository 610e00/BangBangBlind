
package com.example.facerecognition.crop

import android.graphics.Bitmap
import com.example.facerecognition.model.DetectedFace
import kotlin.math.ceil
import kotlin.math.floor

/**
 * FaceCropper
 *
 * 負責裁切人臉區域及標準化尺寸。
 *
 * 組員A：
 * - 根據人臉座標裁切影像
 * - 輸出標準化人臉圖片
 *
 * 組員B：
 * - 接收 croppedFace
 * - 提取特徵向量
 */
class FaceCropper {

    companion object {
        private const val DEFAULT_TARGET_SIZE = 112
    }

    /**
     * 裁切人臉。
     *
     * @return 裁切成功回傳 Bitmap，失敗回傳 null。
     */
    fun cropFace(
        originalBitmap: Bitmap,
        detectedFace: DetectedFace
    ): Bitmap? {

        if (originalBitmap.isRecycled) {
            return null
        }

        return try {

            // 確認人臉座標都是有效數值
            val coordinates = listOf(
                detectedFace.left,
                detectedFace.top,
                detectedFace.right,
                detectedFace.bottom
            )

            if (coordinates.any { !it.isFinite() }) {
                return null
            }

            // 使用 floor / ceil，避免小數座標直接轉 Int
            // 時意外縮小裁切範圍
            val left = floor(detectedFace.left.toDouble())
                .toInt()
                .coerceIn(0, originalBitmap.width)

            val top = floor(detectedFace.top.toDouble())
                .toInt()
                .coerceIn(0, originalBitmap.height)

            val right = ceil(detectedFace.right.toDouble())
                .toInt()
                .coerceIn(0, originalBitmap.width)

            val bottom = ceil(detectedFace.bottom.toDouble())
                .toInt()
                .coerceIn(0, originalBitmap.height)

            val width = right - left
            val height = bottom - top

            if (width <= 0 || height <= 0) {
                return null
            }

            Bitmap.createBitmap(
                originalBitmap,
                left,
                top,
                width,
                height
            )

        } catch (exception: Exception) {

            android.util.Log.e(
                "FaceCropper",
                "人臉裁切失敗",
                exception
            )

            null
        }
    }

    /**
     * 將裁切後的人臉縮放為指定尺寸。
     *
     * 注意：
     * 保留原本直接縮放的方式，
     * 不擅自改變模型輸入影像比例處理。
     */
    fun resizeFace(
        croppedFace: Bitmap,
        targetSize: Int = DEFAULT_TARGET_SIZE
    ): Bitmap {

        require(!croppedFace.isRecycled) {
            "裁切後的人臉 Bitmap 已被釋放"
        }

        require(
            croppedFace.width > 0 &&
                croppedFace.height > 0
        ) {
            "裁切後的人臉圖片尺寸無效"
        }

        require(targetSize > 0) {
            "目標尺寸必須大於 0"
        }

        return Bitmap.createScaledBitmap(
            croppedFace,
            targetSize,
            targetSize,
            true
        )
    }
}
