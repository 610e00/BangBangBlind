
package com.example.facerecognition.database

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

/**
 * FamiliarDatabaseHelper
 *
 * SQLite 熟人資料庫管理。
 *
 * 負責：
 * 1. 建立 familiar_faces.db
 * 2. 建立熟人資料表
 * 3. 管理資料庫版本
 * 4. 儲存每筆特徵資料的共同人物 groupId
 * 5. 保留舊版本資料庫中的熟人資料
 */
class FamiliarDatabaseHelper(
    context: Context,
    databaseName: String = DATABASE_NAME
) : SQLiteOpenHelper(
    context.applicationContext,
    databaseName,
    null,
    DATABASE_VERSION
) {

    companion object {

        const val DATABASE_NAME = "familiar_faces.db"

        // 第二版：新增 group_id
        const val DATABASE_VERSION = 2

        const val TABLE_FAMILIAR_PEOPLE = "familiar_people"

        const val COLUMN_PERSON_ID = "person_id"
        const val COLUMN_GROUP_ID = "group_id"
        const val COLUMN_NAME = "name"
        const val COLUMN_RELATIONSHIP = "relationship"
        const val COLUMN_EMBEDDING = "embedding"
        const val COLUMN_CREATED_AT = "created_at"
        const val COLUMN_UPDATED_AT = "updated_at"
    }

    /**
     * 第一次建立資料庫時呼叫。
     */
    override fun onCreate(db: SQLiteDatabase) {

        val createTableSql = """
            CREATE TABLE $TABLE_FAMILIAR_PEOPLE (
                $COLUMN_PERSON_ID TEXT PRIMARY KEY NOT NULL,
                $COLUMN_GROUP_ID TEXT NOT NULL,
                $COLUMN_NAME TEXT NOT NULL,
                $COLUMN_RELATIONSHIP TEXT NOT NULL,
                $COLUMN_EMBEDDING BLOB NOT NULL,
                $COLUMN_CREATED_AT INTEGER NOT NULL,
                $COLUMN_UPDATED_AT INTEGER NOT NULL
            )
        """.trimIndent()

        db.execSQL(createTableSql)
    }

    /**
     * 資料庫版本升級。
     *
     * 第一版升級至第二版：
     * 1. 新增 group_id 欄位。
     * 2. 將舊資料的 group_id 設為 person_id。
     *
     * 不刪除原有資料。
     */
    override fun onUpgrade(
        db: SQLiteDatabase,
        oldVersion: Int,
        newVersion: Int
    ) {

        if (oldVersion < 2 && newVersion >= 2) {

            db.execSQL(
                """
                ALTER TABLE $TABLE_FAMILIAR_PEOPLE
                ADD COLUMN $COLUMN_GROUP_ID TEXT NOT NULL DEFAULT ''
                """.trimIndent()
            )

            // 整合者調整：舊資料中「姓名＋稱呼相同」的照片視為同一人，
            // 共用同一個 groupId（取其中最小的 personId），
            // 與升級前 UI 的合併方式一致，避免一位熟人被拆成多筆。
            db.execSQL(
                """
                UPDATE $TABLE_FAMILIAR_PEOPLE
                SET $COLUMN_GROUP_ID = (
                    SELECT MIN(t2.$COLUMN_PERSON_ID)
                    FROM $TABLE_FAMILIAR_PEOPLE t2
                    WHERE t2.$COLUMN_NAME = $TABLE_FAMILIAR_PEOPLE.$COLUMN_NAME
                      AND t2.$COLUMN_RELATIONSHIP = $TABLE_FAMILIAR_PEOPLE.$COLUMN_RELATIONSHIP
                )
                WHERE $COLUMN_GROUP_ID IS NULL
                   OR TRIM($COLUMN_GROUP_ID) = ''
                """.trimIndent()
            )
        }

        if (newVersion > DATABASE_VERSION) {
            throw IllegalStateException(
                "不支援的資料庫版本：$oldVersion → $newVersion"
            )
        }
    }
}
