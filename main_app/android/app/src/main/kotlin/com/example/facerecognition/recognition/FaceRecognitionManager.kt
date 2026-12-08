
package com.example.facerecognition.recognition

import android.content.Context
import android.graphics.Bitmap

/**
 * FaceRecognitionManager
 *
 * 人臉辨識統一管理介面。
 *
 * 整合功能：
 * 1. MobileFaceNet 特徵向量提取
 * 2. FaceMatcher 人物群組匹配
 * 3. RecognitionResult 結果輸出
 */
class FaceRecognitionManager(
    context: Context,
    threshold: Float = 0.80f
) : AutoCloseable {

    private val modelManager = MobileFaceNetManager(
        context.applicationContext
    )

    private val faceMatcher = FaceMatcher(
        recognitionThreshold = FaceRecognitionThreshold(threshold)
    )

    private var isClosed = false

    /**
     * 提取一張人臉的 128 維特徵向量。
     */
    private fun extractEmbedding(faceBitmap: Bitmap): FloatArray {

        check(!isClosed) {
            "FaceRecognitionManager 已關閉，不能繼續使用"
        }

        require(!faceBitmap.isRecycled) {
            "輸入 Bitmap 已被釋放"
        }

        require(
            faceBitmap.width == 112 &&
            faceBitmap.height == 112
        ) {
            "人臉圖片必須為 112 × 112"
        }

        val embeddings = modelManager.extractEmbeddings(
            faceBitmap,
            faceBitmap
        )

        check(
            embeddings.size == 2 &&
            embeddings.all { it.size == 128 }
        ) {
            "MobileFaceNet 輸出的特徵向量維度不正確"
        }

        return embeddings[0].copyOf()
    }

    /**
     * 註冊人臉：產生 128 維特徵向量。
     *
     * 不會寫入資料庫。
     */
    fun registerFace(faceBitmap: Bitmap): FloatArray {
        return extractEmbedding(faceBitmap)
    }

    /**
     * 新版辨識介面：支援人物群組。
     *
     * 每次辨識只執行一次 MobileFaceNet 推論。
     */
    fun recognizeFace(
        faceId: Int,
        faceBitmap: Bitmap,
        registeredEmbeddings: List<RegisteredFaceEmbedding>
    ): RecognitionResult {

        val queryEmbedding = extractEmbedding(faceBitmap)

        return faceMatcher.match(
            faceId = faceId,
            queryEmbedding = queryEmbedding,
            registeredEmbeddings = registeredEmbeddings
        )
    }

    /**
     * 舊版 Map 介面相容方法。
     *
     * 暫時保留給尚未更新的舊呼叫端。
     */
    fun recognizeFace(
        faceId: Int,
        faceBitmap: Bitmap,
        registeredEmbeddings: Map<String, FloatArray>
    ): RecognitionResult {

        val queryEmbedding = extractEmbedding(faceBitmap)

        return faceMatcher.match(
            faceId = faceId,
            queryEmbedding = queryEmbedding,
            registeredEmbeddings = registeredEmbeddings
        )
    }

    /**
     * 釋放 TensorFlow Lite 模型資源。
     */
    override fun close() {

        if (!isClosed) {
            isClosed = true
            modelManager.close()
        }
    }
}
