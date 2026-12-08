import 'dart:async';

import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import 'audio_priority_service.dart';

/// 語音指令關鍵字（暫定預設值，集中放這裡，之後要做成可在「設定」編輯時只改這一處）。
class VoiceKeywords {
  /// 聽到這些字眼才會觸發「語音求助」，避免誤觸
  static const sos = ['求救', '救命', '求助', '救我', '通知', '發送', '傳給', '聯絡', '叫', '告訴'];

  /// 從一句話裡抓出「說了要通知誰」，例如「我要發送給姑姑」→「姑姑」；抓不到回傳 null
  static String? spokenTarget(String text) {
    // v24：「向媽媽求救」「像媽媽求救」（語音常把「向」聽成像／想）「媽媽救我」
    // → 抓出「媽媽」。只取求救字眼前面的 2～4 個字，並去掉「我要／請／向／跟…」這類字。
    final t0 = text.replaceAll(' ', '');
    final m2 = RegExp(r'(.{2,6}?)(?:求救|求助|求援|救命|救我)').firstMatch(t0);
    if (m2 != null) {
      var t2 = m2.group(1)!;
      t2 = t2.replaceAll(RegExp(r'^(?:我要|我想|我|請|幫我|幫忙)+'), '');
      t2 = t2.replaceAll(RegExp(r'^(?:向|像|想|嚮|跟|找|對|給|叫|讓)+'), '');
      t2 = t2.replaceAll(RegExp(r'(?:現在|馬上|趕快|快點|立刻|大聲|緊急)'), '');
      final notName = RegExp(r'需要|幫助|真的|救援|一下|很|有人|大家|任何|誰').hasMatch(t2);
      if (t2.length >= 2 && t2.length <= 4 && !notName) return t2;
    }
    final m = RegExp(r'(?:發送給|傳送給|傳給|發給|通知|告訴|聯絡|叫)(.+)').firstMatch(text.replaceAll(' ', ''));
    if (m == null) return null;
    var t = m.group(1)!;
    t = t.replaceAll(RegExp(r'(一下|吧|好嗎|謝謝|拜託|快點|馬上|現在|他們|我)'), '');
    t = t.replaceAll(RegExp(r'^(給|跟|說)'), '');
    t = t.replaceAll(RegExp(r'(求救|求助|求援)$'), '');
    return t.isEmpty ? null : t;
  }
}

/// 語音輸入（2026-10-29 新增，整合負責人）
///
/// 使用 Android 內建的語音辨識（speech_to_text 套件，Google 辨識引擎，需要網路）。
/// 沒有使用任何中國廠商的服務（比賽規定）。
/// 說話期間會暫停 App 的語音播報，避免 App 自己的聲音被收進去。
class VoiceInputService {
  VoiceInputService._();
  static final VoiceInputService instance = VoiceInputService._();

  static const _nativeChannel = MethodChannel('bangblind/voice');
  final stt.SpeechToText _stt = stt.SpeechToText();
  bool _ready = false;
  String? _localeId;

  Completer<String?>? _completer;
  String _partial = '';
  int _gen = 0; // 每次 listenOnce 加 1，避免上一次排定的「延遲結束」誤結束這一次
  void Function()? _onListening;

  /// 最近一次失敗的原因（speech_to_text 的錯誤碼，例如 error_network），給畫面念出來用
  String? lastError;

  void _onStatus(String status) {
    if (status == 'listening') {
      _onListening?.call();
    } else if (status == 'done' || status == 'notListening') {
      // v17 修正：Android 會在「最終辨識結果」送達「之前」就先回報 notListening／done。
      // v13～v16 在這時就立刻結束並用「部分結果」，短句（例如「我要通知姑姑」）常常還沒有部分結果，
      // 就變成「沒有聽到聲音」。現在改成：再等 1.5 秒讓最終結果進來，仍沒有才用部分結果。
      final gen = _gen;
      Future.delayed(const Duration(milliseconds: 1500), () {
        final c = _completer;
        if (gen == _gen && c != null && !c.isCompleted) {
          c.complete(_partial.isEmpty ? null : _partial);
        }
      });
    }
  }

  void _onError(dynamic e) {
    try {
      lastError = e.errorMsg as String?;
    } catch (_) {
      lastError = e.toString();
    }
    final c = _completer;
    if (c != null && !c.isCompleted) {
      // 有部分結果就用；沒有就結束（原因由 describeLastError 說明）
      c.complete(_partial.isEmpty ? null : _partial);
    }
  }

  /// 把錯誤碼變成一句人聽得懂的話
  String describeLastError() {
    final e = lastError ?? '';
    if (e.contains('network')) return '語音辨識需要網路，請確認手機有連上網路';
    if (e.contains('permission')) {
      return '沒有麥克風權限。請到手機設定，應用程式，AI之眼幫幫盲，權限，開啟麥克風';
    }
    if (e.contains('no_recognizer')) {
      return '手機找不到語音辨識服務，請確認已安裝並啟用 Google 語音辨識';
    }
    if (e.contains('language')) return '手機沒有中文語音辨識，請到 Google 語音服務下載';
    if (e.contains('no_match') || e.contains('speech_timeout') || e.isEmpty) {
      return '沒有聽到聲音，請靠近一點再說一次';
    }
    if (e.contains('busy')) return '語音辨識忙碌中，請稍後再試';
    return '語音辨識失敗，$e';
  }

  /// 初始化並要求麥克風權限。回傳 false = 沒權限或裝置不支援。
  Future<bool> ensureReady() async {
    if (_ready) return true;
    // v15：先由原生端確認／要求麥克風權限（比套件內建的檢查更可靠，也能分辨「沒權限」和「找不到辨識服務」）
    try {
      final granted = await _nativeChannel.invokeMethod<bool>('requestMic');
      if (granted == false) {
        lastError = 'error_permission';
        return false;
      }
    } catch (_) {
      // 原生端沒有這個功能時，交給套件自己處理
    }
    _ready = await _stt.initialize(onError: _onError, onStatus: _onStatus);
    if (_ready) {
      try {
        final locales = await _stt.locales();
        for (final l in locales) {
          final id = l.localeId.replaceAll('-', '_').toLowerCase();
          if (id == 'zh_tw') {
            _localeId = l.localeId;
            break;
          }
        }
      } catch (_) {}
    } else {
      lastError = 'error_no_recognizer';
    }
    return _ready;
  }

  /// 聽一句話，回傳辨識文字；沒聽到或失敗回傳 null（原因看 [describeLastError]）。
  /// [onListening]：麥克風「真的開始收音」的那一刻會呼叫（用來震動提示可以開口）。
  Future<String?> listenOnce({
    Duration listenFor = const Duration(seconds: 10),
    Duration pauseFor = const Duration(milliseconds: 2200),
    void Function()? onListening,
  }) async {
    lastError = null;
    if (!await ensureReady()) return null;

    final audio = AudioPriorityService();
    audio.pauseForUserSpeech();

    _gen++;
    _partial = '';
    _onListening = onListening;
    final completer = Completer<String?>();
    _completer = completer;
    try {
      await _stt.listen(
        onResult: (r) {
          _partial = r.recognizedWords.trim();
          if (r.finalResult && !completer.isCompleted) {
            completer.complete(_partial);
          }
        },
        listenFor: listenFor,
        pauseFor: pauseFor,
        localeId: _localeId,
      );
      final result = await completer.future
          .timeout(listenFor + const Duration(seconds: 3), onTimeout: () => _partial);
      await _stt.stop();
      return (result == null || result.isEmpty) ? null : result;
    } catch (e) {
      lastError = e.toString();
      return null;
    } finally {
      _completer = null;
      _onListening = null;
      audio.resumeAfterUserSpeech();
    }
  }

  Future<void> cancel() async {
    try {
      await _stt.cancel();
    } catch (_) {}
    AudioPriorityService().resumeAfterUserSpeech();
  }

  /// 從一句話判斷使用者選了第幾個候選。
  /// 回傳 1..max；0 = 「都不是」；null = 聽不懂。
  static int? parseChoice(String text, int max) {
    final t = text.replaceAll(' ', '');
    if (t.contains('都不是') || t.contains('不是') || t.contains('重來') || t.contains('取消')) {
      return 0;
    }
    const words = {
      '一': 1, '二': 2, '兩': 2, '三': 3, '四': 4,
      '1': 1, '2': 2, '3': 3, '4': 4,
    };
    // 優先找「第X個」，其次找單獨的數字／國字
    final m = RegExp(r'第([一二兩三四1-4])').firstMatch(t);
    if (m != null) {
      final n = words[m.group(1)!];
      if (n != null && n <= max) return n;
    }
    for (final entry in words.entries) {
      if (t.contains(entry.key) && entry.value <= max) return entry.value;
    }
    return null;
  }
}
