
package com.example.facerecognition.database

import android.content.ContentValues
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.util.Log

/**
 * FamiliarPersonDao
 *
 * 熟人資料庫存取工具。
 *
 * 功能：
 * 1. 新增熟人
 * 2. 依 personId 查詢熟人
 * 3. 查詢所有熟人
 * 4. 修改熟人姓名與關係
 * 5. 刪除指定熟人
 *
 * 新增：
 * 6. 儲存及讀取共同人物 groupId
 */
class FamiliarPersonDao(
    private val databaseHelper: FamiliarDatabaseHelper
) {

    companion object {
        private const val TAG = "FamiliarPersonDao"

        private val PERSON_COLUMNS = arrayOf(
            FamiliarDatabaseHelper.COLUMN_PERSON_ID,
            FamiliarDatabaseHelper.COLUMN_GROUP_ID,
            FamiliarDatabaseHelper.COLUMN_NAME,
            FamiliarDatabaseHelper.COLUMN_RELATIONSHIP,
            FamiliarDatabaseHelper.COLUMN_EMBEDDING,
            FamiliarDatabaseHelper.COLUMN_CREATED_AT,
            FamiliarDatabaseHelper.COLUMN_UPDATED_AT
        )
    }

    /**
     * 新增熟人資料。
     *
     * true：新增成功
     * false：新增失敗或 personId 已存在
     */
    fun insertPerson(person: FamiliarPerson): Boolean {

        return try {
            val values = ContentValues().apply {
                put(FamiliarDatabaseHelper.COLUMN_PERSON_ID, person.personId)
                put(FamiliarDatabaseHelper.COLUMN_GROUP_ID, person.groupId)
                put(FamiliarDatabaseHelper.COLUMN_NAME, person.name)
                put(FamiliarDatabaseHelper.COLUMN_RELATIONSHIP, person.relationship)

                put(
                    FamiliarDatabaseHelper.COLUMN_EMBEDDING,
                    EmbeddingConverter.toByteArray(person.embedding)
                )

                put(FamiliarDatabaseHelper.COLUMN_CREATED_AT, person.createdAt)
                put(FamiliarDatabaseHelper.COLUMN_UPDATED_AT, person.updatedAt)
            }

            val rowId = databaseHelper.writableDatabase.insertWithOnConflict(
                FamiliarDatabaseHelper.TABLE_FAMILIAR_PEOPLE,
                null,
                values,
                SQLiteDatabase.CONFLICT_IGNORE
            )

            rowId != -1L

        } catch (e: Exception) {
            Log.e(TAG, "新增熟人資料失敗，personId=${person.personId}", e)
            false
        }
    }

    /**
     * 透過 personId 查詢單一熟人。
     *
     * 找不到或讀取失敗時回傳 null。
     */
    fun getPersonById(personId: String): FamiliarPerson? {

        if (personId.isBlank()) {
            Log.w(TAG, "查詢失敗：personId 不可為空白")
            return null
        }

        return try {
            databaseHelper.readableDatabase.query(
                FamiliarDatabaseHelper.TABLE_FAMILIAR_PEOPLE,
                PERSON_COLUMNS,
                "${FamiliarDatabaseHelper.COLUMN_PERSON_ID} = ?",
                arrayOf(personId),
                null,
                null,
                null
            ).use { cursor ->

                if (cursor.moveToFirst()) {
                    cursorToPerson(cursor)
                } else {
                    null
                }
            }

        } catch (e: Exception) {
            Log.e(TAG, "查詢熟人資料失敗，personId=$personId", e)
            null
        }
    }

    /**
     * 查詢所有已註冊熟人。
     *
     * 單筆資料轉換失敗時，記錄錯誤並跳過。
     */
    fun getAllPersons(): List<FamiliarPerson> {

        val persons = mutableListOf<FamiliarPerson>()

        try {
            databaseHelper.readableDatabase.query(
                FamiliarDatabaseHelper.TABLE_FAMILIAR_PEOPLE,
                PERSON_COLUMNS,
                null,
                null,
                null,
                null,
                "${FamiliarDatabaseHelper.COLUMN_CREATED_AT} ASC"
            ).use { cursor ->

                while (cursor.moveToNext()) {

                    val personId = try {
                        cursor.getString(
                            cursor.getColumnIndexOrThrow(
                                FamiliarDatabaseHelper.COLUMN_PERSON_ID
                            )
                        )
                    } catch (e: Exception) {
                        "未知"
                    }

                    try {
                        persons.add(cursorToPerson(cursor))
                    } catch (e: Exception) {
                        Log.e(
                            TAG,
                            "讀取熟人資料失敗，personId=$personId，已跳過此筆資料",
                            e
                        )
                    }
                }
            }

        } catch (e: Exception) {
            Log.e(TAG, "查詢所有熟人資料失敗", e)
        }

        return persons
    }

    /**
     * 將 SQLite Cursor 轉換成 FamiliarPerson。
     */
    private fun cursorToPerson(cursor: Cursor): FamiliarPerson {

        fun columnIndex(columnName: String): Int {
            return cursor.getColumnIndexOrThrow(columnName)
        }

        val embeddingBytes = cursor.getBlob(
            columnIndex(FamiliarDatabaseHelper.COLUMN_EMBEDDING)
        )

        return FamiliarPerson(
            personId = cursor.getString(
                columnIndex(FamiliarDatabaseHelper.COLUMN_PERSON_ID)
            ),
            groupId = cursor.getString(
                columnIndex(FamiliarDatabaseHelper.COLUMN_GROUP_ID)
            ),
            name = cursor.getString(
                columnIndex(FamiliarDatabaseHelper.COLUMN_NAME)
            ),
            relationship = cursor.getString(
                columnIndex(FamiliarDatabaseHelper.COLUMN_RELATIONSHIP)
            ),
            embedding = EmbeddingConverter.fromByteArray(embeddingBytes),
            createdAt = cursor.getLong(
                columnIndex(FamiliarDatabaseHelper.COLUMN_CREATED_AT)
            ),
            updatedAt = cursor.getLong(
                columnIndex(FamiliarDatabaseHelper.COLUMN_UPDATED_AT)
            )
        )
    }

    /**
     * 修改指定熟人的姓名與關係稱呼。
     *
     * 不修改 personId、groupId、embedding、createdAt。
     */
    fun updatePersonInfo(
        personId: String,
        newName: String,
        newRelationship: String
    ): Boolean {

        if (personId.isBlank() || newName.isBlank()) {
            Log.w(TAG, "修改失敗：personId 或姓名不可為空白")
            return false
        }

        return try {
            val values = ContentValues().apply {
                put(FamiliarDatabaseHelper.COLUMN_NAME, newName)
                put(FamiliarDatabaseHelper.COLUMN_RELATIONSHIP, newRelationship)
                put(
                    FamiliarDatabaseHelper.COLUMN_UPDATED_AT,
                    System.currentTimeMillis()
                )
            }

            val affectedRows = databaseHelper.writableDatabase.update(
                FamiliarDatabaseHelper.TABLE_FAMILIAR_PEOPLE,
                values,
                "${FamiliarDatabaseHelper.COLUMN_PERSON_ID} = ?",
                arrayOf(personId)
            )

            affectedRows > 0

        } catch (e: Exception) {
            Log.e(TAG, "修改熟人資料失敗，personId=$personId", e)
            false
        }
    }

    /**
     * 刪除指定熟人資料列。
     *
     * 只刪除指定 personId，不會刪除同 groupId 的其他資料。
     */
    fun deletePerson(personId: String): Boolean {

        if (personId.isBlank()) {
            Log.w(TAG, "刪除失敗：personId 不可為空白")
            return false
        }

        return try {
            val deletedRows = databaseHelper.writableDatabase.delete(
                FamiliarDatabaseHelper.TABLE_FAMILIAR_PEOPLE,
                "${FamiliarDatabaseHelper.COLUMN_PERSON_ID} = ?",
                arrayOf(personId)
            )

            deletedRows > 0

        } catch (e: Exception) {
            Log.e(TAG, "刪除熟人資料失敗，personId=$personId", e)
            false
        }
    }
}
