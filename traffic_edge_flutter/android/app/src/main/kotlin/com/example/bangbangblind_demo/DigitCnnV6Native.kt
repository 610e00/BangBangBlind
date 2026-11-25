package com.example.bangbangblind_demo

import android.content.Context
import com.google.ai.edge.litert.Accelerator
import com.google.ai.edge.litert.CompiledModel
import java.io.File

class DigitCnnV6Native(private val context: Context) {

    companion object {
        const val WIDTH = 48
        const val HEIGHT = 96
        const val INPUT_SIZE = 1 * 3 * HEIGHT * WIDTH
    }

    private val assetPath =
        "flutter_assets/assets/models/digit_cnn_v6_48x96_fp32.tflite"

    fun predict(inputData: FloatArray): FloatArray {
        require(inputData.size == INPUT_SIZE) {
            "CNN v6 requires $INPUT_SIZE floats, got ${inputData.size}"
        }

        require(inputData.all { it.isFinite() }) {
            "CNN v6 input contains NaN or Infinity"
        }

        val modelFile = File(
            context.cacheDir,
            "digit_cnn_v6_48x96_fp32.tflite"
        )

        context.assets.open(assetPath).use { input ->
            modelFile.outputStream().use { output ->
                input.copyTo(output)
            }
        }

        val model = CompiledModel.create(
            modelFile.absolutePath,
            CompiledModel.Options(Accelerator.CPU)
        )

        try {
            val inputs = model.createInputBuffers()
            val outputs = model.createOutputBuffers()

            try {
                // NCHW: [1, 3, 96, 48]
                inputs[0].writeFloat(inputData)
                model.run(inputs, outputs)

                val logits = outputs[0].readFloat()

                check(logits.size == 10) {
                    "CNN v6 expected 10 logits, got ${logits.size}"
                }

                check(logits.all { it.isFinite() }) {
                    "CNN v6 output contains NaN or Infinity"
                }

                return logits
            } finally {
                inputs.forEach { it.close() }
                outputs.forEach { it.close() }
            }
        } finally {
            model.close()
        }
    }

    fun testZeroInput(): FloatArray {
        return predict(FloatArray(INPUT_SIZE))
    }
}
