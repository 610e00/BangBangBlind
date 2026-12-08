import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import 'obstacle_config.dart';
import 'obstacle_decision.dart';

// 對外回呼簽章不改。
typedef ObstacleSpeechRequest = Future<void> Function(
  String text,
  int priority,
);

typedef ObstacleToneRequest = Future<void> Function(
  ObstacleToneEvent event,
);

// 全部保留，整合端可能用 switch。
enum ObstacleToneKind {
  frontDouble,
  leftDouble,
  rightDouble,
  frontFast,
  leftFast,
  rightFast,
  stop,
}

class ObstacleToneEvent {
  const ObstacleToneEvent({
    required this.kind,
    required this.priority,
    this.wavBytes,
  });

  final ObstacleToneKind kind;
  final int priority;
  final Uint8List? wavBytes;
}

class _SpeechJob {
  const _SpeechJob(
    this.key,
    this.text,
    this.priority,
    this.createdAt,
  );

  final String key;
  final String text;
  final int priority;
  final Duration createdAt;
}

class ObstacleAlert {
  ObstacleAlert({
    this.onSpeechRequested,
    this.onToneRequested,
  });

  final ObstacleSpeechRequest? onSpeechRequested;
  final ObstacleToneRequest? onToneRequested;

  // 【整合者補回】快響間隔：外接鏡頭 600ms、手機鏡頭 450ms（由 controller 切換）
  Duration fastInterval = ObstacleConfig.fastBeepEvery;

  // 【整合者補回】最近一次提示音失敗原因（除錯用）
  static String lastToneError = '';

  final Stopwatch _clock = Stopwatch()..start();

  final Set<int> _dingedIds = {};
  final Set<int> _spokenIds = {};

  // 已播報過「前有障礙物」的群組成員。
  final List<Set<int>> _spokenGroups = [];

  final List<_SpeechJob> _speechQueue = [];

  final Map<ObstacleToneKind, Uint8List> _sounds = {};

  Duration? _lastSpeechAt;
  Duration? _lastFastAt;
  Duration? _lastToneAt;
  Duration? _toneBusySince;

  int? _lastFastId;
  ObstacleToneKind? _lastFastKind;

  Timer? _speechTimer;

  bool _speechBusy = false;
  bool _toneBusy = false;
  bool _toneActive = false;

  int _toneEpoch = 0;
  int _toneToken = 0;

  AudioPlayer? _player;

  Future<void> initialize() async {
    if (onToneRequested == null && _player == null) {
      final p = AudioPlayer();

      await p.setPlayerMode(PlayerMode.mediaPlayer); // 整合者保留：原 lowLatency 太小聲
      await p.setReleaseMode(ReleaseMode.stop);
      await p.setVolume(1.0); // 整合者保留：原 0.55 太小聲

      _player = p;
    }

    if (onSpeechRequested == null) {
      debugPrint('避障：未連接共用 TTS，語音僅輸出 Log');
    }
  }

  
  void forgetTracks(Set<int> ids) {
    if (ids.isEmpty) return;

    _dingedIds.removeAll(ids);
    _spokenIds.removeAll(ids);

    for (final group in _spokenGroups) {
      group.removeAll(ids);
    }
    _spokenGroups.removeWhere((g) => g.isEmpty);

    _speechQueue.removeWhere(
      (job) => _jobIds(job.key).any(ids.contains),
    );

    if (_lastFastId != null && ids.contains(_lastFastId)) {
      _lastFastId = null;
      _lastFastKind = null;
      _lastFastAt = null;
    }
  }

  // 舊呼叫端相容；請改由 Decision 的 CLEARED / retired 呼叫 forgetTracks()。
  void retainTracks(Set<int> ids) {}

  Future<void> handle(ObstacleDecisionResult result) async {
    final now = _clock.elapsed;

    if (result.warningType == ObstacleWarningType.none) {
      _speechQueue.clear();
      _speechTimer?.cancel();
      _speechTimer = null;

      // 剛送出短音（例如第一階段那一聲）時，先不截斷。
      if (_lastToneAt != null &&
          now - _lastToneAt! < ObstacleConfig.toneProtect) {
        return;
      }

      await _stopTone();
      return;
    }

    final id = result.trackId;

    if (id == null || result.obstacle == null) {
      return;
    }

    final isFront =
        result.warningType == ObstacleWarningType.frontDanger ||
            result.warningType == ObstacleWarningType.frontWarning;

    final urgent =
        result.warningType == ObstacleWarningType.frontDanger ||
            result.warningType == ObstacleWarningType.sideCritical;

    final ObstacleToneKind tone;

    if (isFront) {
      tone = ObstacleToneKind.frontFast;
    } else if (result.direction == ObstacleDirection.left ||
        result.direction == ObstacleDirection.leftCenter) {
      tone = ObstacleToneKind.leftFast;
    } else {
      tone = ObstacleToneKind.rightFast;
    }

    // ========== HOLD ==========
    // 不播語音。已經緊急者，TTC 失效或短暫漏框時，
    // 最多延續 holdUrgentBeepMax 的密集短音；
    // 超過後靜音，但 Decision 仍保留風險狀態（不代表安全）。
    if (result.isHold) {
      final age = result.holdAge;

      final reasonAllowed =
          result.reason == 'brief_missing' ||
              result.reason == 'ttc_unreliable_hold';

      if (urgent &&
          reasonAllowed &&
          age != null &&
          age <= ObstacleConfig.holdUrgentBeepMax) {
        _fastBeep(id, tone, now);
      }

      return;
    }

    // ========== 第二階段／側邊短音 ==========
    if (urgent) {
      if (_fastBeep(id, tone, now)) {
        _dingedIds.add(id);
      }
    }

    // ========== 中央第一階段 ==========
    else if (isFront) {
      if (!_dingedIds.contains(id)) {
        // 成功交給播放器排程才標記已提醒。
        if (_requestTone(
          ObstacleToneEvent(
            kind: ObstacleToneKind.frontFast,
            priority: 3,
            wavBytes: _wav(ObstacleToneKind.frontFast),
          ),
        )) {
          _dingedIds.add(id);
        }
      }

      _lastFastId = null;
      _lastFastKind = null;
      _lastFastAt = null;
    }

    // 左右側絕不播放 TTS。
    if (!isFront) return;

    // ========== 群組語音 ==========
    if (result.genericSpeech && result.groupKey != null) {
      final ids = _parseIds(result.groupKey!);

      // 群組事件取代成員各自的個別語音。
      _speechQueue.removeWhere(
        (job) =>
            job.key.startsWith('t:') &&
            _jobIds(job.key).any(ids.contains),
      );

      final announced = _spokenGroups
          .where((g) => g.intersection(ids).isNotEmpty)
          .toList();

      if (announced.isEmpty) {
        // 取代佇列中重疊的舊群組語音。
        _speechQueue.removeWhere(
          (job) =>
              job.key.startsWith('g:') &&
              _jobIds(job.key).any(ids.contains),
        );

        _enqueue(
          _SpeechJob(
            'g:${result.groupKey}',
            '前障礙物',
            2,
            now,
          ),
        );
      } else {
        // 成員增加：納入既有群組，不重播。
        for (final g in announced) {
          g.addAll(ids);
        }
        _spokenIds.addAll(ids);
      }
    } else if (!_spokenIds.contains(id)) {
      _enqueue(
        _SpeechJob(
          't:$id',
          _speechText(result.obstacle!.stableObjectType),
          urgent ? 2 : 3,
          now,
        ),
      );
    }
  }

  Set<int> _parseIds(String key) {
    final ids = <int>{};

    for (final part in key.split('|')) {
      final value = int.tryParse(part);
      if (value != null) ids.add(value);
    }

    return ids;
  }

  // 'g:1|2' 或 't:3' → 成員 ID。
  Set<int> _jobIds(String jobKey) {
    if (jobKey.length < 3) return <int>{};
    return _parseIds(jobKey.substring(2));
  }

  void _enqueue(_SpeechJob job) {
    if (!_speechQueue.any((other) => other.key == job.key)) {
      _speechQueue.add(job);
    }

    _pumpSpeech();
  }

  void _pumpSpeech() {
    if (_speechBusy || _speechQueue.isEmpty) {
      return;
    }

    _speechTimer?.cancel();
    _speechTimer = null;

    final now = _clock.elapsed;

    if (_lastSpeechAt != null &&
        now - _lastSpeechAt! < ObstacleConfig.speechGap) {
      final remaining =
          ObstacleConfig.speechGap - (now - _lastSpeechAt!);

      _speechTimer = Timer(remaining, _pumpSpeech);
      return;
    }

    // 過期事件不再播放。
    _speechQueue.removeWhere(
      (job) =>
          now - job.createdAt > ObstacleConfig.speechQueueMaxAge,
    );

    if (_speechQueue.isEmpty) return;

    // 數字小者優先；同優先序，先建立者先播。
    _speechQueue.sort((a, b) {
      final p = a.priority.compareTo(b.priority);
      return p != 0 ? p : a.createdAt.compareTo(b.createdAt);
    });

    final job = _speechQueue.removeAt(0);

    _speechBusy = true;
    _lastSpeechAt = now;

    if (job.key.startsWith('g:')) {
      final ids = _jobIds(job.key);
      _spokenGroups.add(ids);
      _spokenIds.addAll(ids);
    } else if (job.key.startsWith('t:')) {
      _spokenIds.addAll(_jobIds(job.key));
    }

    unawaited(
      _sendSpeech(job.text, job.priority).whenComplete(() {
        _speechBusy = false;
        _pumpSpeech();
      }),
    );
  }

  bool _fastBeep(
    int id,
    ObstacleToneKind tone,
    Duration now,
  ) {
    final different = id != _lastFastId || tone != _lastFastKind;

    if (different) {
      _lastFastId = id;
      _lastFastKind = tone;
      _lastFastAt = null;
    }

    if (_lastFastAt != null &&
        now - _lastFastAt! < fastInterval) {
      return false;
    }

    if (_requestTone(
      ObstacleToneEvent(
        kind: tone,
        priority: 2,
        wavBytes: _wav(tone),
      ),
    )) {
      _lastFastAt = now;
      return true;
    }

    return false;
  }

  // 回傳 true 代表已交給播放流程。
  // 播放中時回傳 false，呼叫端不得標記為「已提醒」。
  bool _requestTone(ObstacleToneEvent event) {
    final now = _clock.elapsed;

    if (_toneBusy) {
      final since = _toneBusySince;

      if (since == null ||
          now - since < ObstacleConfig.toneBusyTimeout) {
        return false;
      }
    }

    _toneBusy = true;
    _toneBusySince = now;
    _toneActive = true;
    _lastToneAt = now;

    final epoch = _toneEpoch;
    final token = ++_toneToken;

    unawaited(
      _playTone(event, epoch).whenComplete(() {
        if (token == _toneToken) {
          _toneBusy = false;
          _toneBusySince = null;
        }
      }),
    );

    return true;
  }

  Future<void> _playTone(
    ObstacleToneEvent event,
    int epoch,
  ) async {
    try {
      if (epoch != _toneEpoch) return;

      if (onToneRequested != null) {
        await onToneRequested!(event);
      } else if (_player != null && event.wavBytes != null) {
        await _player!.stop();

        if (epoch != _toneEpoch) return;

        await _player!.play(
          BytesSource(
            event.wavBytes!,
            mimeType: 'audio/wav',
          ),
        );
      }
    } catch (e) {
      lastToneError = '$e';
      debugPrint('避障短音失敗：$e');
    }
  }

  Future<void> _stopTone() async {
    if (!_toneActive) return;

    _toneActive = false;
    _toneEpoch++;

    _lastFastId = null;
    _lastFastKind = null;
    _lastFastAt = null;

    try {
      if (onToneRequested != null) {
        await onToneRequested!(
          const ObstacleToneEvent(
            kind: ObstacleToneKind.stop,
            priority: 2,
          ),
        );
      } else {
        await _player?.stop();
      }
    } catch (e) {
      debugPrint('停止短音失敗：$e');
    }
  }

  Future<void> _sendSpeech(
    String message,
    int priority,
  ) async {
    try {
      if (onSpeechRequested != null) {
        await onSpeechRequested!(message, priority);
      } else {
        debugPrint('TTS 預計播報（優先 $priority）：$message');
      }
    } catch (e) {
      debugPrint('TTS 失敗：$e');
    }
  }

  Future<void> announceCameraFailure() async {
    await _sendSpeech(
      '攝影機連線異常，避障功能暫時無法使用。',
      2,
    );
  }

  String _speechText(String? type) {
    // 類別不穩定
    switch (type == null
        ? null
        : ObstacleConfig.normalizeKind(type)) {
      case 'pole':
        return '前桿子';
      case 'transformer box':
        return '前變電箱';
      case 'ground billboard':
        return '前廣告牌';
      case 'rear overhang':
        return '前貨車車尾';
      default:
        return '前障礙物';
    }
  }

  Uint8List _wav(ObstacleToneKind kind) {
    return _sounds.putIfAbsent(kind, () => _stereoWav(kind));
  }

  // ========== 產生雙聲道 WAV ==========
  Uint8List _stereoWav(ObstacleToneKind kind) {
    const sampleRate = 22050;
    const channels = 2;

    const dingDuration = 0.13;
    const secondDingStart = 0.25;

    final isDouble = kind == ObstacleToneKind.frontDouble ||
        kind == ObstacleToneKind.leftDouble ||
        kind == ObstacleToneKind.rightDouble;

    final front = kind == ObstacleToneKind.frontDouble ||
        kind == ObstacleToneKind.frontFast;

    final left = front ||
        kind == ObstacleToneKind.leftDouble ||
        kind == ObstacleToneKind.leftFast;

    final right = front ||
        kind == ObstacleToneKind.rightDouble ||
        kind == ObstacleToneKind.rightFast;

    final duration =
        isDouble ? secondDingStart + dingDuration : dingDuration;

    final count = (sampleRate * duration).round();
    final dataSize = count * channels * 2;

    final wav = ByteData(44 + dataSize);

    void write(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        wav.setUint8(offset + i, value.codeUnitAt(i));
      }
    }

    write(0, 'RIFF');
    wav.setUint32(4, 36 + dataSize, Endian.little);
    write(8, 'WAVE');
    write(12, 'fmt ');
    wav.setUint32(16, 16, Endian.little);
    wav.setUint16(20, 1, Endian.little);
    wav.setUint16(22, 2, Endian.little);
    wav.setUint32(24, sampleRate, Endian.little);
    wav.setUint32(28, sampleRate * 4, Endian.little);
    wav.setUint16(32, 4, Endian.little);
    wav.setUint16(34, 16, Endian.little);
    write(36, 'data');
    wav.setUint32(40, dataSize, Endian.little);

    for (var i = 0; i < count; i++) {
      final t = i / sampleRate;

      final local =
          isDouble && t >= secondDingStart ? t - secondDingStart : t;

      var signal = 0.0;

      if (local >= 0 && local < dingDuration) {
        final fadeIn = (local / 0.008).clamp(0.0, 1.0).toDouble();

        final fadeOut =
            ((dingDuration - local) / 0.015)
                .clamp(0.0, 1.0)
                .toDouble();

        signal = (0.85 * math.sin(2 * math.pi * 620 * local) +
                0.15 * math.sin(2 * math.pi * 930 * local)) *
            fadeIn *
            fadeOut *
            math.exp(-19 * local) *
            0.45; // 整合者保留：提示音振幅 0.25 → 0.45（原本太小聲）
      }

      final value = (signal * 32767).round();

      wav.setInt16(44 + 4 * i, left ? value : 0, Endian.little);
      wav.setInt16(46 + 4 * i, right ? value : 0, Endian.little);
    }

    return wav.buffer.asUint8List();
  }

  Future<void> reset() async {
    _speechTimer?.cancel();
    _speechTimer = null;

    _speechQueue.clear();
    _dingedIds.clear();
    _spokenIds.clear();
    _spokenGroups.clear();

    _lastSpeechAt = null;
    _lastToneAt = null;
    _toneBusy = false;
    _toneBusySince = null;

    await _stopTone();
  }

  Future<void> stop() async {
    await reset();

    final p = _player;
    _player = null;

    await p?.dispose();
  }
}
