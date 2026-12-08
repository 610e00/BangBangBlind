package com.example.flutter_application_1

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 紀錄檔資料夾:回報「App 專屬外部資料夾」/files/logs 的路徑(由系統幫忙建立)。
 * Android 11 以後,Dart 直接用 /storage/emulated/0/Android/data/... 路徑建立資料夾常常失敗,
 * 紀錄檔就掉到抓不到的暫存區;改由原生端取得路徑後,電腦可用 adb pull 抓出來。
 */
object LogDirBridge {
    fun register(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, "bangblind/files")
            .setMethodCallHandler { call, result ->
                if (call.method != "logDir") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    val base = app.getExternalFilesDir(null)
                    if (base == null) {
                        result.success(null)
                    } else {
                        val dir = java.io.File(base, "logs")
                        dir.mkdirs()
                        result.success(dir.absolutePath)
                    }
                } catch (e: Throwable) {
                    result.success(null)
                }
            }
    }
}
