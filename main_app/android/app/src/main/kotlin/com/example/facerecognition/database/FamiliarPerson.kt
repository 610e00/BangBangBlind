
package com.example.facerecognition.database

/**
 * FamiliarPerson
 *
 * 用來表示資料庫中的一筆熟人臉部特徵資料。
 *
 * @property personId
 * 每筆臉部特徵資料的唯一識別碼。
 *
 * @property groupId
 * 同一位熟人的共同識別碼。
 * 同一位熟人的不同角度照片必須使用相同 groupId。
 *
 * @property name
 * 熟人的姓名。
 *
 * @property relationship
 * 與使用者的關係或稱呼。
 *
 * @property embedding
 * MobileFaceNet 產生的 128 維人臉特徵向量。
 *
 * @property createdAt
 * 建立資料的時間，單位為毫秒。
 *
 * @property updatedAt
 * 最後修改資料的時間，單位為毫秒。
 */
data class FamiliarPerson(
    val personId: String,
    val groupId: String,
    val name: String,
    val relationship: String,
    val embedding: FloatArray,
    val createdAt: Long = System.currentTimeMillis(),
    val updatedAt: Long = System.currentTimeMillis()
) {

    init {
        require(personId.isNotBlank()) {
            "personId 不可為空白"
        }

        require(groupId.isNotBlank()) {
            "groupId 不可為空白"
        }

        require(name.isNotBlank()) {
            "熟人姓名不可為空白"
        }

        require(embedding.size == 128) {
            "人臉特徵向量必須為 128 維"
        }

        require(embedding.all { it.isFinite() }) {
            "人臉特徵向量不可包含 NaN 或 Infinity"
        }
    }

    /**
     * 取得語音播報時使用的稱呼。
     */
    fun getDisplayName(): String {
        return relationship.ifBlank { name }
    }
}
