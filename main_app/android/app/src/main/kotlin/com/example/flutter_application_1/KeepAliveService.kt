package com.example.flutter_application_1

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat

/**
 * v19 新增（整合負責人）：前景服務，讓 App 在「螢幕變黑／切到別的 App」之後
 * 仍然被系統保留、繼續跑（導航播報、避障偵測）。
 *
 * 做的事：
 *  1. 顯示一則常駐通知（Android 規定前景服務一定要有）。
 *  2. 持有 CPU 喚醒鎖（PARTIAL_WAKE_LOCK）：螢幕關了 CPU 也不睡著。
 * 沒做的事：它不會自己做導航或偵測，只是「不讓系統把 App 收掉」。
 *
 * kinds 參數：逗號分隔，可含 location（導航，需要定位權限）、dataSync（避障偵測）。
 */
class KeepAliveService : Service() {

    companion object {
        const val CHANNEL_ID = "bangblind_keepalive"
        const val NOTI_ID = 4101
        const val EXTRA_TEXT = "text"
        const val EXTRA_KINDS = "kinds"
    }

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: "背景執行中"
        val kinds = (intent?.getStringExtra(EXTRA_KINDS) ?: "location").split(",")

        createChannel()
        val launch = packageManager.getLaunchIntentForPackage(packageName)
        val pending = PendingIntent.getActivity(
            this, 0, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val notification: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("AI之眼幫幫盲")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentIntent(pending)
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()

        if (Build.VERSION.SDK_INT >= 29) {
            var type = 0
            if (kinds.contains("location")) type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
            if (kinds.contains("dataSync")) type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            if (kinds.contains("camera")) type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
            if (type == 0) type = ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            startForeground(NOTI_ID, notification, type)
        } else {
            startForeground(NOTI_ID, notification)
        }

        if (wakeLock == null) {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "bangblind:keepalive").apply {
                setReferenceCounted(false)
                acquire(4 * 60 * 60 * 1000L) // 最多 4 小時，避免忘了關
            }
        }
        return START_NOT_STICKY
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (nm.getNotificationChannel(CHANNEL_ID) == null) {
                nm.createNotificationChannel(
                    NotificationChannel(CHANNEL_ID, "背景執行", NotificationManager.IMPORTANCE_LOW)
                )
            }
        }
    }

    // 使用者從「最近使用」把 App 滑掉時：整個關掉（含鏡頭、USB 外接鏡頭、通知），
    // 避免殘留的程序繼續占著鏡頭，下次開 App 時外接鏡頭認不到、手機鏡頭也拍不了照。
    override fun onTaskRemoved(rootIntent: Intent?) {
        try {
            stopForeground(true)
        } catch (_: Exception) {
        }
        stopSelf()
        android.os.Process.killProcess(android.os.Process.myPid())
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        }
        wakeLock = null
        super.onDestroy()
    }
}
