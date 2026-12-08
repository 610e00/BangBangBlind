import 'dart:developer' as developer;

import 'package:flutter_tts/flutter_tts.dart';

/// 全 App 共用的語音播報管理（整合負責人新增，2026-10-03）。
///
/// 對應文件「音效管理模組」與 `API_SPEC.md` 的「音效優先級」規則：
/// ```
/// 等級1 最高：紅燈警告           → 立即中斷所有聲音
/// 等級2：distance_cm 小於 100   → 急促警示音＋震動（避障模組，尚未整合進本 App）
/// 等級3：distance_cm 100到200  → 語音說出方向和障礙物（避障模組，尚未整合進本 App）
/// 等級4：distance_cm 大於 200   → 短音效就好（避障模組，尚未整合進本 App）
/// 等級5 最低：人臉辨識、導航語音
///
/// 規則：
/// - 高等級出現時直接中斷低等級
/// - 使用者說話時所有輸出暫停
/// ```
///
/// ⚠️ 目前實際會呼叫這支服務的只有：
/// - 導航模組（等級5，navigation_screen.dart）
/// - 紅綠燈模組（traffic_light_screen.dart）——紅燈/不可通行判定為等級1、
///   可以安全通行判定為等級3。這兩個等級的對應是整合負責人依規則文字
///   「紅燈警告→等級1」自行判斷的，規格文件沒有明寫「可通行」算哪一級，
///   之後如果跟負責紅綠燈模組的組員對過規格，覺得應該改等級，再調整即可。
/// - 避障模組、人臉辨識模組目前都還沒有實際接進這個 App（避障模組連前端畫面
///   都還沒做；人臉辨識後端目前是假資料，見整合手冊第八節），所以等級2、3、4
///   暫時不會有人真的觸發，只是把規則先寫好，等那兩個模組接進來時直接呼叫
///   `AudioPriorityService().speak(...)` 就會自動套用正確的中斷規則。
///
/// 「使用者說話時所有輸出暫停」這條規則目前無法真正生效：
/// 本 App 目前的語音指令輸入（文件裡的「語音指令模組」）還沒有實作
/// （目的地輸入目前是文字框，見 navigation_screen.dart 的註解），
/// 也就是沒有任何地方知道「使用者正在說話」。下面的
/// [pauseForUserSpeech]/[resumeAfterUserSpeech] 先把介面寫好，
/// 之後接上語音辨識（STT）模組時，只要在「開始聽使用者說話」時呼叫
/// [pauseForUserSpeech]、「聽完」時呼叫 [resumeAfterUserSpeech] 即可，
/// 這支服務內部的中斷/播報邏輯都不用再改。
class AudioPriorityService {
  AudioPriorityService._internal() {
    _tts.setCompletionHandler(_onPlaybackFinished);
    _tts.setCancelHandler(_onPlaybackFinished);
    _tts.setErrorHandler((dynamic errorEvent) {
      // 2026-10-03：目前瀏覽器 console 只會印出一個看不出內容的
      // 「[object SpeechSynthesisErrorEvent]」，是瀏覽器原生事件物件，
      // Dart 這邊拿不到裡面的詳細錯誤原因（例如是找不到中文語音、
      // 還是瀏覽器不允許自動播放）。
      // 排查方式：在瀏覽器視窗按 F12 打開「開發人員工具」→ Console 分頁，
      // 重新觸發一次導航，找到瀏覽器自己印出的 SpeechSynthesisErrorEvent，
      // 點開它、看裡面的 error 欄位（例如 "not-allowed"、
      // "language-unavailable"、"synthesis-failed" 等等），
      // 把那個欄位的值告訴我，才能確定真正原因。
      developer.log(
        'TTS 播報失敗：$errorEvent（請打開瀏覽器 F12 開發人員工具的 Console '
        '分頁查看詳細錯誤內容）',
        name: 'AudioPriorityService',
      );
      _onPlaybackFinished();
    });
    _tts.setLanguage('zh-TW');
  }

  static final AudioPriorityService _instance =
      AudioPriorityService._internal();

  factory AudioPriorityService() => _instance;

  final FlutterTts _tts = FlutterTts();

  /// 目前正在播報的優先級，null 代表目前沒有在播報任何東西。
  /// 數字越小代表越優先（跟 API_SPEC.md 的「等級1 最高」用同一套數字方向）。
  int? _currentPriority;

  bool _isPausedForUserSpeech = false;

  /// 播報一段文字。
  ///
  /// [priority] 請直接套用 API_SPEC.md 的等級數字（1 最高、5 最低）。
  ///
  /// 規則（對應「高等級出現時直接中斷低等級」）：
  /// - 目前沒有在播報任何東西 → 直接播報
  /// - 目前播報的優先級「比較不急」（數字比較大）→ 中斷它，改播這次的內容
  /// - 目前播報的優先級「一樣急或更急」（數字相同或更小）→ 這次的內容直接捨棄，
  ///   不排隊、不等待。例如導航語音（等級5）本來就會每隔幾秒重新播報下一句，
  ///   捨棄這一次不會漏掉資訊；但如果拿去播報等級1的紅燈警告，就絕對不能捨棄，
  ///   只是等級1已經是最高等級，正常情況下不會有「更急的」把它捨棄掉。
  Future<void> speak(String text, {required int priority}) async {
    if (text.isEmpty) return;

    // 使用者正在說話時，所有輸出都暫停（規則原文：「使用者說話時所有輸出暫停」）
    if (_isPausedForUserSpeech) {
      developer.log('捨棄播報（使用者說話中）：$text', name: 'AudioPriorityService');
      return;
    }

    if (_currentPriority != null && priority > _currentPriority!) {
      // 目前在播報更急的內容，這次的訊息直接捨棄
      developer.log(
        '捨棄播報（目前優先級$_currentPriority 比 $priority 急）：$text',
        name: 'AudioPriorityService',
      );
      return;
    }

    if (_currentPriority != null && priority <= _currentPriority!) {
      // 新內容優先級一樣急或更急，中斷目前播報的內容
      await _tts.stop();
    }

    _currentPriority = priority;
    await _tts.speak(text);
  }

  /// 套用使用者設定的語速與音量（整合負責人新增，2026-10-28）。
  /// 設定頁調整後立刻生效；App 啟動時也會由 UserSettings.load() 呼叫一次。
  Future<void> applyVoiceSettings({
    required double rate,
    required double volume,
  }) async {
    try {
      await _tts.setSpeechRate(rate);
      await _tts.setVolume(volume);
    } catch (e) {
      developer.log('套用語速/音量失敗：$e', name: 'AudioPriorityService');
    }
  }

  /// v24：開始新的導航前呼叫，清掉可能卡住的狀態（例如某次播報沒有收到「播完」通知，
  /// 讓後來比較不急的導航語音一直被當成「比目前播報的不急」而被捨棄）。
  void resetState() {
    _isPausedForUserSpeech = false;
    _currentPriority = null;
  }

  void _onPlaybackFinished() {
    _currentPriority = null;
  }

  /// 立即停止播報，並清空目前的優先級狀態。
  Future<void> stop() async {
    await _tts.stop();
    _currentPriority = null;
  }

  /// 之後接上語音指令（STT）模組時，開始聽使用者說話時呼叫這個。
  /// 目前沒有任何地方會呼叫（語音指令模組還沒實作）。
  void pauseForUserSpeech() {
    _isPausedForUserSpeech = true;
    _tts.stop();
    _currentPriority = null;
  }

  /// 之後接上語音指令（STT）模組時，聽完使用者說話後呼叫這個，恢復正常播報。
  /// 目前沒有任何地方會呼叫（語音指令模組還沒實作）。
  void resumeAfterUserSpeech() {
    _isPausedForUserSpeech = false;
  }
}
