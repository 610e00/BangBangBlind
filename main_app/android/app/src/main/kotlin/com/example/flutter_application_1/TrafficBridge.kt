package com.example.flutter_application_1

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

/**
 * 行人號誌（倒數秒數）離線辨識的原生端。
 * 兩個 channel：
 *  - bangbangblind/countdown_segmenter：把倒數框裁成一個一個數字（OpenCV）
 *  - bangbangblind/digit_cnn：辨識單一數字（LiteRT，FP16 模型）
 * 來源：組員 feature/android-offline-traffic-demo（只搬需要的兩段，不改演算法）。
 */
object TrafficBridge {
    private const val MAX_BYTES = 10 * 1024 * 1024
    private val main = Handler(Looper.getMainLooper())

    fun register(engine: FlutterEngine, context: Context) {
        val appContext = context.applicationContext

        MethodChannel(engine.dartExecutor.binaryMessenger, "bangbangblind/countdown_segmenter")
            .setMethodCallHandler { call, result ->
                if (call.method != "segmentCountdownNoOverlap") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val bytes = call.arguments as? ByteArray
                if (bytes == null || bytes.isEmpty() || bytes.size > MAX_BYTES) {
                    result.error("INVALID_IMAGE", "需要有效且不超過 10 MB 的 ROI 圖片", null)
                    return@setMethodCallHandler
                }
                thread(name = "traffic-segmenter") {
                    try {
                        val seg = CountdownNoOverlapTest().segment(bytes)
                        val response = mapOf(
                            "digit_count" to seg.digitCount,
                            "strategy" to seg.strategy,
                            "boxes_xyxy" to seg.boxesXyxy,
                            "foreground_aspect_ratio" to seg.foregroundAspectRatio,
                            "crops_png" to seg.cropsPng
                        )
                        main.post { result.success(response) }
                    } catch (e: Throwable) {
                        main.post { result.error("NO_OVERLAP_ERROR", e.message ?: e.toString(), null) }
                    }
                }
            }

        MethodChannel(engine.dartExecutor.binaryMessenger, "bangbangblind/digit_cnn")
            .setMethodCallHandler { call, result ->
                if (call.method != "predictDigitOpenCvFp16") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val bytes = call.arguments as? ByteArray
                if (bytes == null || bytes.isEmpty() || bytes.size > MAX_BYTES) {
                    result.error("INVALID_IMAGE", "需要有效且不超過 10 MB 的數字圖片", null)
                    return@setMethodCallHandler
                }
                thread(name = "traffic-digit-cnn") {
                    try {
                        val tensor = DigitD5OpenCv().preprocess(bytes)
                        val logits = DigitCnnFp16Native(appContext).predict(tensor)
                        main.post { result.success(logits.toList()) }
                    } catch (e: Throwable) {
                        main.post { result.error("CNN_FP16_ERROR", e.message ?: e.toString(), null) }
                    }
                }
            }
    }
}
