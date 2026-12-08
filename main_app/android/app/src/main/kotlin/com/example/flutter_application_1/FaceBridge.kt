package com.example.flutter_application_1

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.example.facerecognition.crop.FaceCropper
import com.example.facerecognition.database.FamiliarDatabaseHelper
import com.example.facerecognition.database.FamiliarPerson
import com.example.facerecognition.database.FamiliarPersonDao
import com.example.facerecognition.database.FamiliarRecognitionRepository
import com.example.facerecognition.model.DetectedFace
import com.example.facerecognition.recognition.FaceRecognitionManager
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.facedetector.FaceDetector
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.File
import kotlin.math.abs
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Flutter ↔ 組員人臉模組 的橋（整合負責人新增，2026-10-28）。
 *
 * 只「呼叫」組員的類別（FaceCropper、FaceRecognitionManager、
 * FamiliarPersonDao、FamiliarRecognitionRepository…），不修改它們。
 * 走的是組員已用真人照片測過的路徑：Bitmap → MediaPipe 偵測 → 裁切 112x112
 * → MobileFaceNet 特徵 → 比對。
 * （組員的 FaceDetectorManager.detectFace(ImageProxy) 目前沒有把影像像素複製進
 *  Bitmap，是空殼，所以這裡不用它，直接用 MediaPipe FaceDetector 偵測 Bitmap。）
 *
 * 不自己說話：只回傳結果，播報由 Flutter 的 AudioPriorityService 負責。
 * 所有耗時動作在背景執行緒做，結果切回主執行緒回傳。
 */
class FaceBridge(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "bangblind/face"
        private const val TAG = "FaceBridge"
        private const val MAX_SIDE = 1280
        private const val MIN_FACE_PX = 80f
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private var detector: FaceDetector? = null
    private var recognitionManager: FaceRecognitionManager? = null
    private var dao: FamiliarPersonDao? = null
    private var repository: FamiliarRecognitionRepository? = null
    private val cropper = FaceCropper()

    /** 第一次使用才載入模型（約 1 秒），避免拖慢 App 開啟。 */
    @Synchronized
    private fun ensureReady() {
        if (detector != null) return
        val app = context.applicationContext
        val options = FaceDetector.FaceDetectorOptions.builder()
            .setBaseOptions(
                BaseOptions.builder()
                    .setModelAssetPath("blaze_face_short_range.tflite")
                    .build()
            )
            .setRunningMode(RunningMode.IMAGE)
            .build()
        detector = FaceDetector.createFromOptions(app, options)
        val manager = FaceRecognitionManager(app) // 門檻預設 0.80（組員測試值）
        recognitionManager = manager
        val personDao = FamiliarPersonDao(FamiliarDatabaseHelper(app))
        dao = personDao
        repository = FamiliarRecognitionRepository(personDao, manager)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        worker.execute {
            try {
                ensureReady()
                val out: Any? = when (call.method) {
                    "recognize" -> recognize(call.argument<ByteArray>("image")!!)
                    "check" -> check(call.argument<ByteArray>("image")!!)
                    "register" -> register(
                        call.argument<String>("name")!!,
                        call.argument<String>("relationship") ?: "",
                        call.argument<String>("groupId"),
                        call.argument<ByteArray>("image")!!
                    )
                    "listPeople" -> dao!!.getAllPersons().map {
                        mapOf(
                            "id" to it.personId,
                            "groupId" to it.groupId,
                            "name" to it.name,
                            "relationship" to it.relationship
                        )
                    }
                    "updatePerson" -> dao!!.updatePersonInfo(
                        call.argument<String>("id")!!,
                        call.argument<String>("name")!!,
                        call.argument<String>("relationship") ?: ""
                    )
                    "deletePerson" -> {
                        val id = call.argument<String>("id")!!
                        val ok = dao!!.deletePerson(id)
                        if (ok) {
                            try { photoFile(id).delete() } catch (_: Exception) {}
                        }
                        ok
                    }
                    "getPhoto" -> {
                        val f = photoFile(call.argument<String>("id")!!)
                        if (f.exists()) f.readBytes() else null
                    }
                    else -> {
                        main.post { result.notImplemented() }
                        return@execute
                    }
                }
                main.post { result.success(out) }
            } catch (e: Exception) {
                Log.e(TAG, "呼叫 ${call.method} 失敗", e)
                main.post { result.error("face_error", e.message, null) }
            }
        }
    }

    // ---------- 辨識 ----------
    private fun recognize(bytes: ByteArray): Map<String, Any?> {
        val bitmap = decode(bytes) ?: return noFace()
        val face = largestFace(bitmap) ?: return noFace()
        val face112 = prepare(bitmap, face) ?: return noFace()

        val r = repository!!.recognize(face.faceId, face112)
        val name = if (r.isRecognized) repository!!.getRecognizedPersonName(r) else null
        return mapOf(
            "faceDetected" to true,
            "recognized" to (r.isRecognized && name != null),
            "personId" to r.personId,
            "groupId" to r.groupId,
            "displayName" to name,
            "confidence" to r.similarity.toDouble()
        )
    }

    private fun noFace() = mapOf(
        "faceDetected" to false,
        "recognized" to false,
        "personId" to null,
        "groupId" to null,
        "displayName" to null,
        "confidence" to null
    )

    // ---------- 新增熟人 ----------
    /**
     * v20：只檢查這張照片能不能用來註冊（不存檔），並回傳「轉向量」給 Flutter 判斷方向對不對。
     *  yaw   ：臉左右轉的程度（鼻子相對兩眼中點、除以兩眼距離）；正面約 0，轉向一邊變正、另一邊變負
     *  pitch ：臉上下的程度（鼻子在「眼睛→嘴巴」之間的位置）；抬頭／低頭會往不同方向變化
     *  faceRatio：臉的寬度占整張照片寬度的比例（判斷太近／太遠）
     * 取不到關鍵點時 yaw、pitch 為 null，Flutter 會略過方向檢查。
     */
    private fun check(bytes: ByteArray): Map<String, Any?> {
        val v = validateForRegister(bytes)
        val info = v.info
        val base = mutableMapOf<String, Any?>(
            "ok" to (v.face112 != null),
            "personId" to null,
            "reason" to v.reason,
            "yaw" to info?.yaw,
            "pitch" to info?.pitch,
            "faceRatio" to info?.ratio
        )
        return base
    }

    private class Checked(val face112: Bitmap?, val reason: String?, val info: FaceInfo?)

    /** 共用檢查：有臉、只有一張臉、臉夠大、能裁切。 */
    private fun validateForRegister(bytes: ByteArray): Checked {
        val bitmap = decode(bytes)
            ?: return Checked(null, "讀不到這張照片，請再拍一次", null)
        val infos = analyze(bitmap)
        if (infos.isEmpty()) return Checked(null, "沒有看到人臉，請對準臉再拍一次", null)
        if (infos.size > 1) return Checked(null, "畫面裡有多個人，請只拍一個人", null)
        val info = infos[0]
        val face = info.face
        if (face.right - face.left < MIN_FACE_PX || face.bottom - face.top < MIN_FACE_PX) {
            return Checked(null, "臉太小，請靠近一點再拍", info)
        }
        val face112 = prepare(bitmap, face)
            ?: return Checked(null, "臉部裁切失敗，請再拍一次", info)
        return Checked(face112, null, info)
    }

    private fun photoFile(id: String): File {
        val dir = File(context.filesDir, "face_photos")
        if (!dir.exists()) dir.mkdirs()
        return File(dir, "$id.jpg")
    }

    private fun register(
        name: String,
        relationship: String,
        groupId: String?,
        bytes: ByteArray
    ): Map<String, Any?> {
        val v = validateForRegister(bytes)
        val face112 = v.face112 ?: return fail(v.reason ?: "新增失敗")

        if (name.isBlank()) {
            return fail("熟人姓名不可為空白")
        }

        val embedding = recognitionManager!!.registerFace(face112)

        // 每張照片仍有自己的獨立資料 ID。
        val personId = UUID.randomUUID().toString()

        // 同一次註冊流程應傳入相同 groupId。
        // 舊版 Flutter 尚未傳入時，暫時建立獨立群組以維持相容性。
        val resolvedGroupId = groupId
            ?.takeIf { it.isNotBlank() }
            ?: UUID.randomUUID().toString()

        val ok = dao!!.insertPerson(
            FamiliarPerson(
                personId = personId,
                groupId = resolvedGroupId,
                name = name,
                relationship = relationship,
                embedding = embedding
            )
        )

        if (ok) {
            try {
                photoFile(personId).writeBytes(bytes)
            } catch (e: Exception) {
                Log.w(TAG, "存照片失敗", e)
            }
        }

        return if (ok) {
            mapOf(
                "ok" to true,
                "personId" to personId,
                "groupId" to resolvedGroupId,
                "reason" to null
            )
        } else {
            fail("儲存失敗")
        }
    }

    private fun fail(reason: String) =
        mapOf(
            "ok" to false,
            "personId" to null,
            "groupId" to null,
            "reason" to reason
        )
    // ---------- 共用 ----------
    private class FaceInfo(
        val face: DetectedFace,
        val yaw: Double?,
        val pitch: Double?,
        val ratio: Double
    )

    private fun analyze(bitmap: Bitmap): List<FaceInfo> {
        val res = detector!!.detect(BitmapImageBuilder(bitmap).build())
        return res.detections().mapIndexed { i, d ->
            val b = d.boundingBox()
            var yaw: Double? = null
            var pitch: Double? = null
            try {
                // BlazeFace 的 6 個關鍵點順序：右眼、左眼、鼻尖、嘴巴中心、右耳、左耳
                val kps = d.keypoints().orElse(null)
                if (kps != null && kps.size >= 4) {
                    val reX = kps[0].x().toDouble()
                    val leX = kps[1].x().toDouble()
                    val noseX = kps[2].x().toDouble()
                    val eyeY = (kps[0].y().toDouble() + kps[1].y().toDouble()) / 2.0
                    val noseY = kps[2].y().toDouble()
                    val mouthY = kps[3].y().toDouble()
                    val eyeDist = abs(reX - leX)
                    if (eyeDist > 1e-4) yaw = (noseX - (reX + leX) / 2.0) / eyeDist
                    val den = mouthY - eyeY
                    if (abs(den) > 1e-4) pitch = (noseY - eyeY) / den
                }
            } catch (e: Exception) {
                Log.w(TAG, "讀關鍵點失敗", e)
            }
            FaceInfo(
                DetectedFace(i, b.left, b.top, b.right, b.bottom),
                yaw,
                pitch,
                (b.right - b.left).toDouble() / bitmap.width
            )
        }
    }

    private fun detect(bitmap: Bitmap): List<DetectedFace> = analyze(bitmap).map { it.face }

    private fun largestFace(bitmap: Bitmap): DetectedFace? =
        detect(bitmap)
            .filter { (it.right - it.left) >= MIN_FACE_PX && (it.bottom - it.top) >= MIN_FACE_PX }
            .maxByOrNull { (it.right - it.left) * (it.bottom - it.top) }

    private fun prepare(bitmap: Bitmap, face: DetectedFace): Bitmap? {
        val cropped = cropper.cropFace(bitmap, face) ?: return null
        return cropper.resizeFace(cropped, 112)
    }

    /** 解碼 JPEG，依 EXIF 轉正，過大就縮小（加快偵測）。 */
    private fun decode(bytes: ByteArray): Bitmap? {
        var bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return null
        val rotation = try {
            when (ExifInterface(ByteArrayInputStream(bytes)).getAttributeInt(
                ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL
            )) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                else -> 0f
            }
        } catch (e: Exception) {
            0f
        }
        val scale = MAX_SIDE.toFloat() / maxOf(bmp.width, bmp.height)
        if (rotation != 0f || scale < 1f) {
            val m = Matrix()
            if (rotation != 0f) m.postRotate(rotation)
            if (scale < 1f) m.postScale(scale, scale)
            bmp = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, m, true)
        }
        // MediaPipe 需要 ARGB_8888
        return if (bmp.config == Bitmap.Config.ARGB_8888) bmp
        else bmp.copy(Bitmap.Config.ARGB_8888, false)
    }

    fun close() {
        worker.shutdown()
        detector?.close()
        recognitionManager?.close()
    }
}
