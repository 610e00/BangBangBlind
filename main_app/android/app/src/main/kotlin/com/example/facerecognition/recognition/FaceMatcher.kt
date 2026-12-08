
package com.example.facerecognition.recognition

/**
 * 單張已註冊人臉資料。
 *
 * personId：單張照片的唯一識別碼
 * groupId：同一人物多張照片共用的識別碼
 * embedding：128 維人臉特徵向量
 */
data class RegisteredFaceEmbedding(
    val personId: String,
    val groupId: String,
    val embedding: FloatArray
)

/**
 * FaceMatcher
 *
 * 已註冊人物特徵比對模組。
 *
 * 功能：
 * 1. 接收待辨識人臉的 128 維特徵向量
 * 2. 與所有已註冊照片逐一比較
 * 3. 依 groupId 分組
 * 4. 每個群組只保留最高相似度
 * 5. 比較不同群組，找出最佳人物
 * 6. 根據 Similarity Threshold 產生辨識結果
 */
class FaceMatcher(
    private val similarityCalculator: FaceSimilarityCalculator =
        FaceSimilarityCalculator(),

    private val recognitionThreshold: FaceRecognitionThreshold =
        FaceRecognitionThreshold(0.80f)
) {

    companion object {
        private const val EMBEDDING_SIZE = 128
    }

    /**
     * 新版比對方式：支援人物群組。
     */
    fun match(
        faceId: Int,
        queryEmbedding: FloatArray,
        registeredEmbeddings: List<RegisteredFaceEmbedding>
    ): RecognitionResult {

        require(queryEmbedding.size == EMBEDDING_SIZE) {
            "待辨識特徵向量必須為 128 維"
        }

        require(queryEmbedding.all { it.isFinite() }) {
            "待辨識特徵向量包含無效數值"
        }

        if (registeredEmbeddings.isEmpty()) {
            return createUnknownResult(faceId)
        }

        // 每個 groupId 只保留最高相似度的照片。
        val bestByGroup =
            mutableMapOf<String, GroupMatch>()

        for (registered in registeredEmbeddings) {

            require(registered.personId.isNotBlank()) {
                "已註冊人物 ID 不可為空白"
            }

            require(registered.groupId.isNotBlank()) {
                "${registered.personId} 的 groupId 不可為空白"
            }

            require(registered.embedding.size == EMBEDDING_SIZE) {
                "${registered.personId} 的特徵向量不是 128 維"
            }

            require(registered.embedding.all { it.isFinite() }) {
                "${registered.personId} 的特徵向量包含無效數值"
            }

            val similarity =
                similarityCalculator.calculateSimilarity(
                    queryEmbedding,
                    registered.embedding
                )

            val currentBest = bestByGroup[registered.groupId]

            if (currentBest == null ||
                similarity > currentBest.similarity
            ) {
                bestByGroup[registered.groupId] = GroupMatch(
                    personId = registered.personId,
                    groupId = registered.groupId,
                    similarity = similarity
                )
            }
        }

        // 比較各人物群組的最高相似度。
        val bestMatch = bestByGroup.values.maxByOrNull {
            it.similarity
        } ?: return createUnknownResult(faceId)

        val isRecognized =
            recognitionThreshold.isMatch(bestMatch.similarity)

        return RecognitionResult(
            faceId = faceId,
            personId = if (isRecognized) bestMatch.personId else null,
            groupId = if (isRecognized) bestMatch.groupId else null,
            similarity = bestMatch.similarity,
            isRecognized = isRecognized
        )
    }

    /**
     * 舊版 Map 介面相容方法。
     *
     * 舊資料沒有 groupId，因此暫時將 personId
     * 當成獨立群組，避免不同人物被錯誤合併。
     */
    fun match(
        faceId: Int,
        queryEmbedding: FloatArray,
        registeredEmbeddings: Map<String, FloatArray>
    ): RecognitionResult {

        val entries = registeredEmbeddings.map { (personId, embedding) ->
            RegisteredFaceEmbedding(
                personId = personId,
                groupId = personId,
                embedding = embedding
            )
        }

        return match(
            faceId = faceId,
            queryEmbedding = queryEmbedding,
            registeredEmbeddings = entries
        )
    }

    /**
     * 單一人物群組的最佳匹配結果。
     */
    private data class GroupMatch(
        val personId: String,
        val groupId: String,
        val similarity: Float
    )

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
}
