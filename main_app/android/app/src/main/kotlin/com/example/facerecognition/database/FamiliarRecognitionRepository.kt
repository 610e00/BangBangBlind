
package com.example.facerecognition.database

import android.graphics.Bitmap
import com.example.facerecognition.recognition.FaceRecognitionManager
import com.example.facerecognition.recognition.RecognitionResult
import com.example.facerecognition.recognition.RegisteredFaceEmbedding

/**
 * 熟人辨識資料整合類別。
 *
 * 負責：
 * 1. 從 SQLite 讀取已註冊熟人
 * 2. 將每張照片的特徵向量提供給辨識引擎
 * 3. 依 groupId 聚合相似度
 * 4. 根據辨識結果查詢人物稱呼
 *
 * 注意：
 * 傳入的 Bitmap 必須是已裁切、縮放完成的
 * 112 × 112 人臉圖片。
 */
class FamiliarRecognitionRepository(
    private val personDao: FamiliarPersonDao,
    private val recognitionManager: FaceRecognitionManager
) {

    /**
     * 讀取全部已註冊熟人的特徵向量。
     *
     * 回傳格式：
     * Map<personId, FloatArray>
     *
     * 保留舊有方法，避免其他呼叫端受到影響。
     */
    fun getRegisteredEmbeddings(): Map<String, FloatArray> {

        return personDao.getAllPersons().associate { person ->
            person.personId to person.embedding.copyOf()
        }
    }

    /**
     * 執行熟人辨識。
     */
    fun recognize(
        faceId: Int,
        faceBitmap: Bitmap
    ): RecognitionResult {

        require(!faceBitmap.isRecycled) {
            "人臉 Bitmap 已被釋放"
        }

        require(
            faceBitmap.width == 112 &&
            faceBitmap.height == 112
        ) {
            "人臉圖片尺寸必須為 112 × 112"
        }

        // 一次讀取全部人物資料。
        val persons = personDao.getAllPersons()

        // 沒有已註冊熟人時，不進行模型推論。
        if (persons.isEmpty()) {
            return createUnknownResult(faceId)
        }

        // 每張照片保留自己的 personId，
        // 同一人物的照片共用 groupId。
        val registeredEmbeddings = persons.map { person ->

            RegisteredFaceEmbedding(
                personId = person.personId,
                groupId = person.groupId,
                embedding = person.embedding.copyOf()
            )
        }

        // 使用新版群組辨識介面。
        // MobileFaceNet 只提取一次待辨識特徵。
        return recognitionManager.recognizeFace(
            faceId = faceId,
            faceBitmap = faceBitmap,
            registeredEmbeddings = registeredEmbeddings
        )
    }

    /**
     * 建立未辨識結果。
     */
    private fun createUnknownResult(faceId: Int): RecognitionResult {

        return RecognitionResult(
            faceId = faceId,
            personId = null,
            groupId = null,
            similarity = 0f,
            isRecognized = false
        )
    }

    /**
     * 根據辨識結果取得熟人稱呼。
     *
     * 辨識失敗或查不到人物時，回傳 null。
     */
    fun getRecognizedPersonName(
        result: RecognitionResult
    ): String? {

        if (!result.isRecognized) {
            return null
        }

        val personId = result.personId ?: return null

        val person = personDao.getPersonById(personId)
            ?: return null

        return person.getDisplayName()
    }
}
