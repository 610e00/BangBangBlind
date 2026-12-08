
package com.example.facerecognition.recognition

import android.graphics.Bitmap
import android.graphics.Color

/**
 * FaceImagePreprocessor
 *
 * 組員B：人臉圖片前處理
 *
 * 功能：
 * 1. 接收組員A輸出的 Bitmap
 * 2. 確認圖片尺寸為 112 × 112
 * 3. 將 RGB 像素轉換成 Float32
 * 4. 將像素範圍從 0~255 轉換為 0~1
 * 5. 依照模型規格輸出 NCHW 格式
 */
class FaceImagePreprocessor {

    companion object {
        private const val INPUT_SIZE = 112
        private const val CHANNEL_COUNT = 3
        private const val PIXEL_MAX_VALUE = 255.0f
    }

    /**
     * 將 112 × 112 Bitmap 轉換為 MobileFaceNet 輸入資料。
     *
     * 輸出排列：
     * [Batch][Channel][Height][Width]
     *
     * Channel 0 = Red
     * Channel 1 = Green
     * Channel 2 = Blue
     */
    fun bitmapToFloatArray(
        faceBitmap: Bitmap
    ): Array<Array<Array<FloatArray>>> {

        // 確認 Bitmap 尚未被釋放
        require(!faceBitmap.isRecycled) {
            "輸入 Bitmap 已被釋放"
        }

        // 確認圖片尺寸符合模型要求
        require(
            faceBitmap.width == INPUT_SIZE &&
                faceBitmap.height == INPUT_SIZE
        ) {
            "人臉圖片尺寸必須為 112x112"
        }

        // 一次讀取整張圖片的像素
        val pixels = IntArray(INPUT_SIZE * INPUT_SIZE)

        faceBitmap.getPixels(
            pixels,
            0,
            INPUT_SIZE,
            0,
            0,
            INPUT_SIZE,
            INPUT_SIZE
        )

        // 建立 [1, 3, 112, 112] 的四維 Float 陣列
        val inputArray = Array(1) {
            Array(CHANNEL_COUNT) {
                Array(INPUT_SIZE) {
                    FloatArray(INPUT_SIZE)
                }
            }
        }

        // 將 RGB 轉換為 0~1 的 Float32
        for (y in 0 until INPUT_SIZE) {
            for (x in 0 until INPUT_SIZE) {

                val pixelIndex = y * INPUT_SIZE + x
                val pixel = pixels[pixelIndex]

                val red =
                    Color.red(pixel) / PIXEL_MAX_VALUE

                val green =
                    Color.green(pixel) / PIXEL_MAX_VALUE

                val blue =
                    Color.blue(pixel) / PIXEL_MAX_VALUE

                // 依照 NCHW 格式放入對應通道
                inputArray[0][0][y][x] = red
                inputArray[0][1][y][x] = green
                inputArray[0][2][y][x] = blue
            }
        }

        return inputArray
    }
}
