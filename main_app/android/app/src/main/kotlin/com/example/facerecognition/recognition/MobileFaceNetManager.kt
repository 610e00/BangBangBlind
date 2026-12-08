
package com.example.facerecognition.recognition

import android.content.Context
import android.graphics.Bitmap
import android.util.Log
import org.tensorflow.lite.DataType
import org.tensorflow.lite.Interpreter
import java.io.FileInputStream
import java.nio.MappedByteBuffer
import java.nio.channels.FileChannel

/**
 * MobileFaceNetManager
 *
 * 組員B：人臉辨識核心模組
 *
 * 功能：
 * 1. 從 assets 載入 TFLite 模型
 * 2. 建立 TensorFlow Lite Interpreter
 * 3. 驗證模型輸入及輸出規格
 * 4. 執行雙輸入人臉特徵提取
 * 5. 管理模型資源
 */
class MobileFaceNetManager(context: Context) : AutoCloseable {

    companion object {
        private const val TAG = "MobileFaceNet"
        private const val MODEL_FILE = "mobile_facenet.tflite"
        private const val EMBEDDING_SIZE = 128
        private const val INPUT_SIZE = 112
        private const val INPUT_COUNT = 2
        private const val OUTPUT_COUNT = 1
    }

    private val interpreter: Interpreter

    private var isClosed = false

    init {
        val modelBuffer = loadModelFile(
            context.applicationContext,
            MODEL_FILE
        )

        interpreter = Interpreter(modelBuffer)

        try {
            validateModelSpecification()
            logModelSpecification()

            Log.d(TAG, "MobileFaceNet 模型載入及規格驗證成功")
        } catch (e: Exception) {
            interpreter.close()
            throw e
        }
    }

    /**
     * 驗證模型輸入及輸出規格。
     */
    private fun validateModelSpecification() {

        require(interpreter.inputTensorCount == INPUT_COUNT) {
            "模型必須有兩個輸入 Tensor"
        }

        require(interpreter.outputTensorCount == OUTPUT_COUNT) {
            "模型必須有一個輸出 Tensor"
        }

        for (index in 0 until INPUT_COUNT) {
            val tensor = interpreter.getInputTensor(index)

            require(
                tensor.shape().contentEquals(
                    intArrayOf(1, 3, INPUT_SIZE, INPUT_SIZE)
                )
            ) {
                "模型輸入 $index 尺寸不符合預期"
            }

            require(tensor.dataType() == DataType.FLOAT32) {
                "模型輸入 $index 必須為 FLOAT32"
            }
        }

        val outputTensor = interpreter.getOutputTensor(0)

        require(
            outputTensor.shape().contentEquals(
                intArrayOf(INPUT_COUNT, EMBEDDING_SIZE)
            )
        ) {
            "模型輸出尺寸不符合預期"
        }

        require(outputTensor.dataType() == DataType.FLOAT32) {
            "模型輸出必須為 FLOAT32"
        }
    }

    /**
     * 印出模型實際規格。
     */
    private fun logModelSpecification() {

        for (index in 0 until interpreter.inputTensorCount) {
            val tensor = interpreter.getInputTensor(index)

            Log.d(
                TAG,
                "Input $index: ${tensor.name()}, " +
                    "shape=${tensor.shape().contentToString()}, " +
                    "type=${tensor.dataType()}"
            )
        }

        for (index in 0 until interpreter.outputTensorCount) {
            val tensor = interpreter.getOutputTensor(index)

            Log.d(
                TAG,
                "Output $index: ${tensor.name()}, " +
                    "shape=${tensor.shape().contentToString()}, " +
                    "type=${tensor.dataType()}"
            )
        }
    }

    /**
     * 從 assets 讀取 TFLite 模型。
     */
    private fun loadModelFile(
        context: Context,
        fileName: String
    ): MappedByteBuffer {

        context.assets.openFd(fileName).use { descriptor ->

            FileInputStream(descriptor.fileDescriptor).use { inputStream ->

                return inputStream.channel.map(
                    FileChannel.MapMode.READ_ONLY,
                    descriptor.startOffset,
                    descriptor.declaredLength
                )
            }
        }
    }

    /**
     * 使用兩張人臉圖片執行模型推論。
     *
     * 輸入：
     * 兩張 112 × 112 Bitmap
     *
     * 輸出：
     * 兩組 128 維特徵向量
     */
    fun extractEmbeddings(
        firstFace: Bitmap,
        secondFace: Bitmap
    ): Array<FloatArray> {

        check(!isClosed) {
            "MobileFaceNetManager 已關閉"
        }

        validateBitmap(firstFace, "第一張")
        validateBitmap(secondFace, "第二張")

        val preprocessor = FaceImagePreprocessor()

        val firstInput =
            preprocessor.bitmapToFloatArray(firstFace)

        val secondInput =
            preprocessor.bitmapToFloatArray(secondFace)

        val inputs = arrayOf<Any>(
            firstInput,
            secondInput
        )

        val embeddings = Array(INPUT_COUNT) {
            FloatArray(EMBEDDING_SIZE)
        }

        val outputs = mutableMapOf<Int, Any>(
            0 to embeddings
        )

        interpreter.runForMultipleInputsOutputs(
            inputs,
            outputs
        )

        for (index in embeddings.indices) {
            require(embeddings[index].size == EMBEDDING_SIZE) {
                "第 ${index + 1} 組特徵向量維度錯誤"
            }

            require(embeddings[index].all { it.isFinite() }) {
                "第 ${index + 1} 組特徵向量包含無效數值"
            }
        }

        return Array(embeddings.size) {
            embeddings[it].copyOf()
        }
    }

    /**
     * 驗證輸入圖片。
     */
    private fun validateBitmap(
        bitmap: Bitmap,
        label: String
    ) {
        require(!bitmap.isRecycled) {
            "$label 人臉 Bitmap 已被釋放"
        }

        require(
            bitmap.width == INPUT_SIZE &&
                bitmap.height == INPUT_SIZE
        ) {
            "$label 人臉圖片必須為 112 × 112"
        }
    }

    /**
     * 釋放 TensorFlow Lite 模型資源。
     */
    override fun close() {

        if (!isClosed) {
            isClosed = true
            interpreter.close()
            Log.d(TAG, "MobileFaceNet 模型資源已釋放")
        }
    }
}
