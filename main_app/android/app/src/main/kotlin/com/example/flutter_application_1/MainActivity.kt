package com.example.flutter_application_1

import android.content.Context
import android.content.Intent
import android.hardware.usb.UsbManager
import androidx.core.content.ContextCompat
import android.media.AudioManager
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.KeyEvent
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 整合負責人修改：
 *  - 2026-10-28：註冊「人臉辨識」Platform Channel
 *  - 2026-10-29（v12）：長按「音量上鍵」約 1 秒 → 通知 Flutter 開始語音指令。
 *    這是給開 TalkBack 時用的（TalkBack 會接管觸控，螢幕長按收不到）。
 *    短按音量上鍵仍然照常調大音量。
 */
class MainActivity : FlutterActivity() {
    private var faceBridge: FaceBridge? = null
    private var voiceChannel: MethodChannel? = null
    private var volFired = false

    // 耳機「語音助理」手勢送來的 VOICE_COMMAND／ASSIST：當成耳機按鍵（代碼 231）轉給 Flutter
    private fun handleAssistIntent(i: Intent?) {
        val a = i?.action ?: return
        if (a == Intent.ACTION_VOICE_COMMAND || a == Intent.ACTION_ASSIST) {
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                voiceChannel?.invokeMethod("headsetButton", 231)
            }, 700)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleAssistIntent(intent)
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        handleAssistIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        TrafficBridge.register(flutterEngine, this) // 行人號誌離線辨識(階段1)
        LogDirBridge.register(flutterEngine, this) // 紀錄檔資料夾
        val bridge = FaceBridge(this)
        faceBridge = bridge
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FaceBridge.CHANNEL)
            .setMethodCallHandler(bridge)
        // v20：偵測有沒有接 USB 外接鏡頭（USB 影像裝置 class = 14）
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bangblind/usb")
            .setMethodCallHandler { call, result ->
                if (call.method == "hasUsbCamera") {
                    try {
                        val um = getSystemService(Context.USB_SERVICE) as UsbManager
                        var found = false
                        for (d in um.deviceList.values) {
                            if (d.deviceClass == 14 || d.deviceClass == 239) found = true
                            for (i in 0 until d.interfaceCount) {
                                if (d.getInterface(i).interfaceClass == 14) found = true
                            }
                        }
                        result.success(found)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                } else if (call.method == "usbInfo") {
                    try {
                        val um = getSystemService(Context.USB_SERVICE) as UsbManager
                        val sb = StringBuilder()
                        for (d in um.deviceList.values) {
                            val ifs = (0 until d.interfaceCount).map { d.getInterface(it).interfaceClass }
                            sb.append("${d.productName ?: d.deviceName} class=${d.deviceClass} ifs=$ifs perm=${um.hasPermission(d)}; ")
                        }
                        result.success(if (sb.isEmpty()) "無 USB 裝置" else sb.toString())
                    } catch (e: Exception) {
                        result.success("usbInfo 失敗：$e")
                    }
                } else {
                    result.notImplemented()
                }
            }
        // v19：背景執行（前景服務）
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bangblind/keepalive")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        try {
                            if (Build.VERSION.SDK_INT >= 33 &&
                                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                                != PackageManager.PERMISSION_GRANTED
                            ) {
                                // 不等結果：沒允許時服務照跑，只是通知列看不到
                                requestPermissions(
                                    arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7002
                                )
                            }
                            val i = Intent(this, KeepAliveService::class.java)
                            i.putExtra(KeepAliveService.EXTRA_TEXT, call.argument<String>("text") ?: "背景執行中")
                            i.putExtra(KeepAliveService.EXTRA_KINDS, call.argument<String>("kinds") ?: "location")
                            ContextCompat.startForegroundService(this, i)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("keepalive_error", e.toString(), null)
                        }
                    }
                    "keepScreenOn" -> {
                        val on = call.argument<Boolean>("on") == true
                        runOnUiThread {
                            if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(true)
                    }
                    "exit" -> {
                        // 完全結束：停背景服務、關畫面、結束程序（鏡頭與 USB 外接鏡頭一起釋放）
                        try { stopService(Intent(this, KeepAliveService::class.java)) } catch (_: Exception) {}
                        result.success(true)
                        finishAndRemoveTask()
                        android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                            android.os.Process.killProcess(android.os.Process.myPid())
                        }, 400)
                    }
                    "stop" -> {
                        try {
                            stopService(Intent(this, KeepAliveService::class.java))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("keepalive_error", e.toString(), null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        voiceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bangblind/voice")
        // v13：Flutter 端叫手機馬達震（避開系統「觸控回饋」設定）
        voiceChannel?.setMethodCallHandler { call, result ->
            if (call.method == "requestMic") {
                requestMic(result)
            } else if (call.method == "vibrate") {
                val list = call.argument<List<Int>>("pattern") ?: listOf(0, 200)
                vibrate(list.map { it.toLong() }.toLongArray())
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        setupHeadsetButton()
    }

    // ───── 藍牙耳機按鍵（2026-11-03）─────
    // 建立一個「媒體工作階段」並設成播放中，Android 就會把耳機的播放／暫停等按鍵交給本 App。
    // 按鍵代碼傳給 Flutter（headsetButton），由 Flutter 決定要不要開始語音。
    // 注意：耳機的「語音助理」手勢是交給系統預設助理，一般 App 收不到；這裡收的是播放／暫停（點一下）等按鍵。
    private var mediaSession: MediaSession? = null
    private var lastHeadsetAt = 0L

    private fun setupHeadsetButton() {
        try {
            val ms = MediaSession(this, "bangblind-headset")
            @Suppress("DEPRECATION")
            ms.setFlags(
                MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or
                    MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS
            )
            ms.setCallback(object : MediaSession.Callback() {
                override fun onMediaButtonEvent(mediaButtonIntent: Intent): Boolean {
                    @Suppress("DEPRECATION")
                    val ev = mediaButtonIntent.getParcelableExtra<KeyEvent>(Intent.EXTRA_KEY_EVENT)
                    if (ev != null && ev.action == KeyEvent.ACTION_DOWN && ev.repeatCount == 0) {
                        val now = System.currentTimeMillis()
                        if (now - lastHeadsetAt > 800) {
                            lastHeadsetAt = now
                            runOnUiThread {
                                voiceChannel?.invokeMethod("headsetButton", ev.keyCode)
                            }
                        }
                    }
                    return true
                }
            })
            ms.setPlaybackState(
                PlaybackState.Builder()
                    .setActions(
                        PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                            PlaybackState.ACTION_PLAY_PAUSE
                    )
                    .setState(PlaybackState.STATE_PLAYING, 0L, 1f)
                    .build()
            )
            ms.isActive = true
            mediaSession = ms
        } catch (e: Exception) {
            // 失敗就沒有耳機按鍵功能，不影響其他功能
        }
    }

    private var micResult: MethodChannel.Result? = null

    /** v15：確認／要求麥克風權限，結果（true/false）回傳給 Flutter */
    private fun requestMic(result: MethodChannel.Result) {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        micResult?.success(false)
        micResult = result
        requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 7001)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 7001) {
            micResult?.success(
                grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            )
            micResult = null
        }
    }

    private fun vibrate(pattern: LongArray) {
        val v: Vibrator? = if (Build.VERSION.SDK_INT >= 31) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        }
        v?.vibrate(VibrationEffect.createWaveform(pattern, -1))
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode == KeyEvent.KEYCODE_VOLUME_UP) {
            if (event.repeatCount == 0) volFired = false
            // 按住超過 1 秒才觸發，只觸發一次
            if (!volFired && event.repeatCount > 0 &&
                event.eventTime - event.downTime >= 1000
            ) {
                volFired = true
                voiceChannel?.invokeMethod("volumeLongPress", null)
            }
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode == KeyEvent.KEYCODE_VOLUME_UP) {
            if (!volFired) {
                // 只是短按：照常調大音量
                val am = getSystemService(AUDIO_SERVICE) as AudioManager
                am.adjustSuggestedStreamVolume(
                    AudioManager.ADJUST_RAISE,
                    AudioManager.USE_DEFAULT_STREAM_TYPE,
                    AudioManager.FLAG_SHOW_UI
                )
            }
            volFired = false
            return true
        }
        return super.onKeyUp(keyCode, event)
    }

    override fun onDestroy() {
        try {
            mediaSession?.isActive = false
            mediaSession?.release()
        } catch (_: Exception) {}
        mediaSession = null
        faceBridge?.close()
        faceBridge = null
        super.onDestroy()
    }
}
