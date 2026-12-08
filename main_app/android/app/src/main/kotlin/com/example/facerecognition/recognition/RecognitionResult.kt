
package com.example.facerecognition.recognition

/**
 * RecognitionResult
 *
 * 人臉辨識結果資料格式。
 *
 * @property faceId 人臉追蹤編號
 * @property personId 最佳匹配照片的資料識別碼
 * @property groupId 最佳匹配照片所屬的人物群組識別碼
 * @property similarity 人臉特徵向量的 Cosine Similarity
 * @property isRecognized 是否達到設定的辨識門檻
 */
data class RecognitionResult(
    val faceId: Int,
    val personId: String?,
    val groupId: String?,
    val similarity: Float,
    val isRecognized: Boolean
) {
    init {
        require(similarity.isFinite()) {
            "相似度不可為 NaN 或 Infinity"
        }

        require(similarity in -1.0f..1.0f) {
            "相似度必須介於 -1.0 與 1.0 之間"
        }

        require(!isRecognized || !personId.isNullOrBlank()) {
            "辨識成功時必須提供 personId"
        }

        require(groupId.isNullOrBlank() || !personId.isNullOrBlank()) {
            "提供 groupId 時必須同時提供 personId"
        }
    }
}
