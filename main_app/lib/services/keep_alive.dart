import 'package:flutter/services.dart';

/// 背景執行（v19 新增，整合負責人）：螢幕變黑、切到別的 App 之後，讓 App 繼續活著。
///
/// 用 Android「前景服務」＋ CPU 喚醒鎖（見 KeepAliveService.kt）。
/// 導航開始時 [start]('location', …)，結束時 [stop]('location')；
/// 避障偵測用 'dataSync'。多個功能同時用時，全部都停了才真的關服務。
class BgKeepAlive {
  BgKeepAlive._();

  static const _channel = MethodChannel('bangblind/keepalive');
  static final Map<String, String> _active = {};

  /// 最近一次失敗原因（沒失敗時為 null）；測試時可以顯示在畫面上
  static String? lastError;

  /// 避障運作中保持螢幕不熄滅（鏡頭預覽停掉就偵測不到）
  static Future<void> keepScreenOn(bool on) async {
    try {
      await _channel.invokeMethod('keepScreenOn', {'on': on});
    } catch (_) {}
  }

  /// 完全結束 App（停服務、釋放鏡頭、結束程序）
  static Future<void> exitApp() async {
    try {
      await _channel.invokeMethod('exit');
    } catch (_) {}
  }

  static Future<void> start(String kind, String text) async {
    _active[kind] = text;
    await _push();
  }

  static Future<void> stop(String kind) async {
    if (_active.remove(kind) == null) return;
    if (_active.isEmpty) {
      try {
        await _channel.invokeMethod('stop');
      } catch (e) {
        lastError = e.toString();
      }
    } else {
      await _push();
    }
  }

  static Future<void> _push() async {
    try {
      await _channel.invokeMethod('start', {
        'kinds': _active.keys.join(','),
        'text': _active.values.join('／'),
      });
      lastError = null;
    } on MissingPluginException {
      // 網頁、桌面測試環境沒有原生層，略過
    } catch (e) {
      lastError = e.toString();
    }
  }
}
