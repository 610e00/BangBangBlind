import 'dart:async';

import 'package:flutter/foundation.dart';

import '../obstacle/obstacle_runner.dart';
import '../services/audio_priority_service.dart';
import '../services/detection_log.dart';
import '../services/frame_source.dart';
import 'edge_countdown_tracker.dart';
import 'traffic_engine.dart';
import 'traffic_phrases.dart';

/// 畫面上顯示用的狀態
enum TrafficUiState { preparing, checking, red, green, multiple, none, unavailable, stopped }

/// 「可以過馬路嗎」的一次完整流程:自動開鏡頭 → 連續拍照辨識(全在手機上) → 依規則播報。
/// 這支類別只負責判斷與播報;不是通行保證,播報內容只描述「看到什麼」。
class TrafficSession extends ChangeNotifier {
  // ───── 可調參數 ─────
  static const Duration frameGap = Duration(milliseconds: 300); // 每張辨識完到下一張的間隔
  static const int redConfirmFrames = 2; // 紅燈一般要連續幾張
  static const double redImmediateConf = 0.60; // 紅燈信心高於此值,一張就播報
  static const int greenConfirmFrames = 2; // 綠燈要連續幾張才算確認
  static const int greenWaitForSecondsFrames = 4; // 綠燈確認後,最多再等到第幾張看能不能讀到穩定秒數
  static const double minDigitConf = 0.60; // 秒數讀數的最低信心,低於不採用
  /// 秒數讀數的上限:超過視為誤讀、完全不採用(實測紀錄:真實倒數 25→15,卻讀到 84、88、81、64 這類誤讀,
  /// 連續兩次 84 被當成真的而播報「綠燈剩83秒」)。台灣行人綠燈倒數很少超過 60 秒;若有更長的路口再調高這個數字。
  static const int maxPlausibleSeconds = 60;
  static const int noneAnnounceFrames = 6; // 連續幾張都沒看到號誌才說「沒有確認到號誌」
  static const int errorAnnounceFrames = 3; // 連續幾張出錯才說「暫時無法使用」
  static const int multipleConfirmFrames = 2;
  /// 綠燈已播報後,每隔幾秒再報一次剩餘秒數;0 = 不重複播報(預設關閉,想開就改成 6 之類的數字)
  static const int repeatSecondsEvery = 0;

  static final DetectionLog _log = DetectionLog.of('traffic_run', [
    '燈號',
    '紅信心',
    '綠信心',
    '秒數讀數',
    'CNN最低信心',
    '追蹤',
    '播報',
    '耗時ms',
    '錯誤',
  ]);

  final AudioPriorityService _audio = AudioPriorityService();
  final EdgeCountdownTracker _tracker = EdgeCountdownTracker();
  final Stopwatch _clock = Stopwatch()..start();

  FrameSource? _source;
  bool _running = false;
  bool _disposed = false;
  int _gen = 0; // 第幾次啟動;重新開始時舊的迴圈看到編號不同就自己結束(避免兩個迴圈同時跑)
  Future<void>? _loopFuture;
  bool _released = false; // 鏡頭、模型、避障恢復只做一次
  bool _didSuspend = false; // 是不是這個流程暫停了避障(只有自己暫停的才由自己恢復)

  TrafficUiState state = TrafficUiState.preparing;
  String statusText = '準備中…';
  String detailText = '';

  // 狀態機
  int _redStreak = 0;
  int _greenStreak = 0;
  int _multiStreak = 0;
  int _noneStreak = 0;
  int _errorStreak = 0;
  bool _redAnnounced = false;
  bool _greenAnnounced = false;
  bool _multiAnnounced = false;
  bool _noneAnnounced = false;
  bool _unavailableAnnounced = false;
  int _lastSecondsSpeechMs = -1000000;
  // 綠燈期間最近一次可用的單次讀數(換算成「讀數當下」的時間)
  int? _lastReadSeconds;
  int? _lastReadAtMs;

  Future<void> start() async {
    if (_running) return;
    _running = true;
    _released = false;
    final gen = ++_gen;
    ObstacleRunner.instance.suspend();
    _didSuspend = true; // 確認號誌期間暫停避障,避免搶 CPU 與兩邊同時說話
    _setState(TrafficUiState.preparing, '準備中…');
    try {
      await TrafficEngine.instance.load();
      final src = await FrameSource.auto();
      await src.start();
      if (!_running || _disposed || gen != _gen) {
        await src.stop();
        return;
      }
      _source = src;
    } catch (e) {
      debugPrint('號誌啟動失敗:$e');
      _log.add(['', '', '', '', '', '', '啟動失敗', '', '$e']);
      _announceUnavailable();
      _running = false;
      await _release();
      return;
    }
    _setState(TrafficUiState.checking, TrafficPhrases.checking);
    _say(TrafficPhrases.checking, priority: 3);
    _loopFuture = _loop(gen);
  }

  Future<void> _loop(int gen) async {
    while (_running && !_disposed && gen == _gen) {
      final src = _source;
      if (src == null) break;
      final capturedAt = _clock.elapsedMilliseconds;
      TrafficFrameResult? r;
      String captureError = '';
      try {
        final jpeg = await src.captureJpeg();
        r = await TrafficEngine.instance.analyze(jpeg);
      } catch (e) {
        captureError = e.toString();
      }
      if (!_running || _disposed || gen != _gen) break;
      _onFrame(r, capturedAt, captureError);
      await Future<void>.delayed(frameGap);
    }
    // 自然結束(不是被 stop 叫停)才自己收尾;被 stop 叫停的由 stop 負責收尾
    if (gen == _gen && !_released) await _release();
  }

  void _onFrame(TrafficFrameResult? r, int capturedAt, String captureError) {
    final now = _clock.elapsedMilliseconds;
    final err = captureError.isNotEmpty ? captureError : (r?.error ?? '');

    // ───── 出錯 ─────
    if (r == null || err.isNotEmpty) {
      _errorStreak++;
      _log.add(['', '', '', '', '', _tracker.state.name, '', r?.totalMs ?? '', err]);
      if (_errorStreak >= errorAnnounceFrames) _announceUnavailable();
      return;
    }
    _errorStreak = 0;
    _unavailableAnnounced = false;

    final read = (r.seconds != null &&
            r.seconds! >= 1 &&
            r.seconds! <= maxPlausibleSeconds &&
            r.minDigitConf != null &&
            r.minDigitConf! >= minDigitConf)
        ? r.seconds
        : null;

    String spoken = '';

    if (r.red && r.green) {
      // ───── 紅綠同時出現:多個號誌 ─────
      _multiStreak++;
      _redStreak = 0;
      _greenStreak = 0;
      _noneStreak = 0;
      if (_multiStreak >= multipleConfirmFrames && !_multiAnnounced) {
        _multiAnnounced = true;
        _redAnnounced = false;
        _greenAnnounced = false;
        _setState(TrafficUiState.multiple, TrafficPhrases.multiple);
        _say(TrafficPhrases.multiple, priority: 3);
        spoken = TrafficPhrases.multiple;
      }
    } else if (r.red) {
      // ───── 紅燈(包含綠轉紅):最高優先,立刻說 ─────
      _redStreak++;
      _greenStreak = 0;
      _multiStreak = 0;
      _noneStreak = 0;
      _tracker.reset();
      _lastReadSeconds = null;
      final immediate = r.redConf >= redImmediateConf;
      if ((immediate || _redStreak >= redConfirmFrames) && !_redAnnounced) {
        _redAnnounced = true;
        _greenAnnounced = false;
        _multiAnnounced = false;
        _setState(TrafficUiState.red, TrafficPhrases.red);
        _say(TrafficPhrases.red, priority: 1);
        spoken = TrafficPhrases.red;
      }
    } else if (r.green) {
      // ───── 綠燈候選 ─────
      _greenStreak++;
      _redStreak = 0;
      _multiStreak = 0;
      _noneStreak = 0;
      if (_redAnnounced) {
        _redAnnounced = false; // 紅轉綠:允許重新播報綠燈
      }
      _multiAnnounced = false;
      if (read != null) {
        _lastReadSeconds = read;
        _lastReadAtMs = capturedAt;
        _tracker.observe(seconds: read, capturedAtMs: capturedAt, nowMs: now);
      }
      if (!_greenAnnounced && _greenStreak >= greenConfirmFrames) {
        final tracking = _tracker.state == EdgeTrackingState.tracking;
        if (tracking) {
          final s = _tracker.predictedAt(now);
          if (s != null && s > 0) {
            spoken = _announceGreenSeconds(s, now);
          }
        } else if (_greenStreak >= greenWaitForSecondsFrames) {
          // 等了幾張還沒有穩定秒數:有一次讀數就報「約」,否則報無秒數
          final single = _singleReadNow(now);
          if (single != null) {
            _greenAnnounced = true;
            _setState(TrafficUiState.green, TrafficPhrases.greenApprox(single));
            _say(TrafficPhrases.greenApprox(single), priority: 3);
            spoken = TrafficPhrases.greenApprox(single);
          } else {
            _greenAnnounced = true;
            _setState(TrafficUiState.green, TrafficPhrases.greenNoSeconds);
            _say(TrafficPhrases.greenNoSeconds, priority: 3);
            spoken = TrafficPhrases.greenNoSeconds;
          }
        }
      } else if (_greenAnnounced &&
          repeatSecondsEvery > 0 &&
          _tracker.state == EdgeTrackingState.tracking &&
          now - _lastSecondsSpeechMs >= repeatSecondsEvery * 1000) {
        final s = _tracker.predictedAt(now);
        if (s != null && s > 0) spoken = _announceGreenSeconds(s, now);
      }
    } else {
      // ───── 這張沒看到號誌 ─────
      _noneStreak++;
      _redStreak = 0;
      _greenStreak = 0;
      _multiStreak = 0;
      if (!_redAnnounced && !_greenAnnounced && !_multiAnnounced) {
        if (_noneStreak >= noneAnnounceFrames && !_noneAnnounced) {
          _noneAnnounced = true;
          _setState(TrafficUiState.none, TrafficPhrases.none);
          _say(TrafficPhrases.none, priority: 3);
          spoken = TrafficPhrases.none;
        }
      }
    }

    _log.add([
      r.lightText,
      r.redConf.toStringAsFixed(2),
      r.greenConf.toStringAsFixed(2),
      read ?? (r.seconds ?? ''),
      r.minDigitConf?.toStringAsFixed(2) ?? '',
      _tracker.state.name,
      spoken,
      r.totalMs,
      '',
    ]);
    notifyListeners();
  }

  /// 只讀到一次秒數時,換算到「現在」還剩幾秒(扣掉讀數後經過的時間)
  int? _singleReadNow(int nowMs) {
    final s = _lastReadSeconds;
    final at = _lastReadAtMs;
    if (s == null || at == null) return null;
    final left = s - ((nowMs - at) ~/ 1000);
    return left > 0 ? left : null;
  }

  String _announceGreenSeconds(int s, int now) {
    _greenAnnounced = true;
    _lastSecondsSpeechMs = now;
    final t = TrafficPhrases.greenWithSeconds(s);
    _setState(TrafficUiState.green, t);
    _say(t, priority: 3);
    return t;
  }

  void _announceUnavailable() {
    _setState(TrafficUiState.unavailable, TrafficPhrases.unavailable);
    if (!_unavailableAnnounced) {
      _unavailableAnnounced = true;
      _say(TrafficPhrases.unavailable, priority: 3);
    }
  }

  void _say(String text, {required int priority}) {
    unawaited(_audio.speak(text, priority: priority));
  }

  void _setState(TrafficUiState s, String text) {
    state = s;
    statusText = text;
    if (!_disposed) notifyListeners();
  }

  Future<void> _release() async {
    if (_released) return;
    _released = true;
    final src = _source;
    _source = null;
    try {
      await src?.stop();
    } catch (_) {}
    await TrafficEngine.instance.dispose();
    if (_didSuspend) {
      _didSuspend = false;
      ObstacleRunner.instance.resume();
    }
    unawaited(_log.flush());
  }

  /// 重新開始確認。已經在跑就只清掉判斷狀態、重新說「正在確認號誌」,
  /// 不關鏡頭也不重載模型(上一版重新開始會把模型關掉又重開,造成「號誌辨識暫時無法使用」)。
  Future<void> restart() async {
    if (_running && _source != null) {
      _redStreak = 0;
      _greenStreak = 0;
      _multiStreak = 0;
      _noneStreak = 0;
      _errorStreak = 0;
      _redAnnounced = false;
      _greenAnnounced = false;
      _multiAnnounced = false;
      _noneAnnounced = false;
      _unavailableAnnounced = false;
      _lastReadSeconds = null;
      _lastReadAtMs = null;
      _tracker.reset();
      _setState(TrafficUiState.checking, TrafficPhrases.checking);
      _say(TrafficPhrases.checking, priority: 3);
      return;
    }
    await stop();
    await start();
  }

  /// 離開畫面或使用者要求停止:先等目前這一輪辨識結束,再關鏡頭與模型
  Future<void> stop() async {
    _running = false;
    _gen++;
    final lf = _loopFuture;
    _loopFuture = null;
    if (lf != null) {
      try {
        await lf.timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
    await _release();
    await _audio.stop();
  }

  @override
  void dispose() {
    _disposed = true;
    _running = false;
    super.dispose();
  }
}
