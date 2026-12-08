import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import '../models/obstacle_detection_result.dart';
import '../services/obstacle_alert.dart';
import '../services/obstacle_config.dart';
import '../services/obstacle_decision.dart';
import '../services/obstacle_tracker.dart';
import '../services/obstacle_ttc_estimator.dart';

class ObstacleController {
  ObstacleController({
    this.modelPath = 'assets/models/best.tflite',
    ObstacleSpeechRequest? onSpeechRequested,
    ObstacleToneRequest? onToneRequested,

    // 舊版呼叫端若仍傳此參數，不會編譯失敗（型別放寬為 Object?）。
    // 新版不使用它。
    Object? calibratedThresholds,
  }) : _alert = ObstacleAlert(
          onSpeechRequested: onSpeechRequested,
          onToneRequested: onToneRequested,
        );

  final String modelPath;

  final Stopwatch _monotonic = Stopwatch()..start();

  final ObstacleTracker _tracker = ObstacleTracker();
  final ObstacleTtcEstimator _ttc = ObstacleTtcEstimator();
  final ObstacleDecision _decision = ObstacleDecision();
  final ObstacleAlert _alert;

  // 【整合者補回】手機鏡頭／外接鏡頭切換（obstacle_runner 每個影格都會呼叫）
  bool _phoneProfile = false;

  // 【診斷】手機鏡頭每秒實際處理幾張（只在手機鏡頭時印出，不影響判斷）
  int _fpsCount = 0;
  DateTime? _fpsSince;

  void setCameraProfile({required bool phone}) {
    if (phone == _phoneProfile) return;
    _phoneProfile = phone;
    _tracker.profile =
        phone ? TrackingProfile.phone : TrackingProfile.external;
    _decision.minTrackHits = phone ? 2 : ObstacleConfig.minTrackHits;
    // 手機鏡頭畫面較慢（約每秒 2 張）：放寬 TTC 的時間條件；外接鏡頭維持原值
    _ttc.window =
        phone ? const Duration(seconds: 4) : ObstacleConfig.ttcWindow;
    _ttc.minSamples = phone ? 4 : ObstacleConfig.ttcMinSamples;
    _ttc.maxSampleGap = phone
        ? const Duration(milliseconds: 1000)
        : ObstacleConfig.ttcMaxSampleGap;
    _alert.fastInterval = phone
        ? const Duration(milliseconds: 450)
        : ObstacleConfig.fastBeepEvery;
    debugPrint('避障追蹤門檻切換：${phone ? "手機鏡頭" : "外接鏡頭"}');
  }

  YOLO? _yolo;

  bool _isStarted = false;
  bool _isStarting = false;
  bool _isStopping = false;
  bool _isProcessingFrame = false;

  bool _hasReceivedValidFrame = false;
  bool _cameraFailureAnnounced = false;

  bool _firstPredictionLogged = false;
  bool _firstDetectionLogged = false;
  bool _csvHeaderLogged = false;

  DateTime? _startedAt;
  DateTime? _lastValidFrameAt;
  DateTime? _lastLogTime;

  // 保證影格時間嚴格遞增。
  Duration? _lastFrameTime;

  Timer? _cameraWatchdog;
  Completer<void>? _activeInference;

  Map<int, ObstacleTtcEstimate> _lastTtc = {};

  final Map<int, Duration> _firstSeenAt = {};
  final Set<int> _firstValidTtcLogged = {};
  final Set<String> _unknownKindsLogged = {};

  ObstacleDecisionResult _currentDecision =
      ObstacleDecisionResult.none();

  // ========== 對外介面 ==========
  bool get isStarted => _isStarted;

  bool get hasReceivedValidFrame => _hasReceivedValidFrame;

  ObstacleDecisionResult get currentDecision => _currentDecision;

  // ========== 啟動 ==========
  Future<void> start() async {
    if (_isStarted || _isStarting || _isStopping) {
      return;
    }

    _isStarting = true;

    try {
      await _alert.initialize();
      await _loadYoloModel();

      _isStarted = true;
      _startedAt = DateTime.now();
      _lastFrameTime = null;

      _cameraWatchdog?.cancel();

      _cameraWatchdog = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _checkCameraTimeout(),
      );

      debugPrint('避障模型就緒，等待共用 USB 鏡頭 JPEG 畫面');
    } catch (error) {
      debugPrint('避障啟動失敗：$error');

      await _cleanupResources();
      rethrow;
    } finally {
      _isStarting = false;
    }
  }

  // ========== YOLO 模型載入 ==========
  Future<void> _loadYoloModel() async {
    try {
      final gpu = YOLO(
        modelPath: modelPath,
        task: YOLOTask.detect,
        useGpu: true,
      );

      _yolo = gpu;

      if (!await gpu.loadModel()) {
        throw StateError('GPU 模型載入失敗');
      }

      debugPrint('YOLO GPU 載入成功');
      return;
    } catch (error) {
      debugPrint('GPU 失敗，改 CPU：$error');

      final failed = _yolo;
      _yolo = null;

      if (failed != null) {
        try {
          await failed.dispose();
        } catch (e) {
          debugPrint('GPU 清理失敗：$e');
        }
      }
    }

    final cpu = YOLO(
      modelPath: modelPath,
      task: YOLOTask.detect,
      useGpu: false,
    );

    _yolo = cpu;

    if (!await cpu.loadModel()) {
      throw StateError('CPU 模型載入失敗');
    }

    debugPrint('YOLO CPU 載入成功');
  }

  // 影格時間：優先使用鏡頭擷取時間，並保證嚴格遞增。
  Duration _resolveFrameTime(
    Duration receivedElapsed,
    DateTime receivedWall,
    DateTime? capturedAt,
  ) {
    var t = receivedElapsed;

    if (capturedAt != null) {
      final age = receivedWall.difference(capturedAt);
      final adjusted = receivedElapsed - age;

      if (!age.isNegative &&
          age <= ObstacleConfig.maxCaptureAge &&
          !adjusted.isNegative) {
        t = adjusted;
      }
    }

    final last = _lastFrameTime;

    if (last != null && t <= last) {
      t = last + const Duration(milliseconds: 1);
    }

    _lastFrameTime = t;
    return t;
  }

  // ========== 處理鏡頭影格 ==========
  // 舊版三個位置參數保留，僅新增選填 capturedAt。
  Future<List<ObstacleDetectionResult>> processFrame(
    Uint8List jpegBytes,
    int width,
    int height, {
    DateTime? capturedAt,
  }) async {
    final yolo = _yolo;

    if (!_isStarted ||
        _isStopping ||
        _isProcessingFrame ||
        yolo == null) {
      return const [];
    }

    if (width <= 0 ||
        height <= 0 ||
        jpegBytes.length < 4 ||
        jpegBytes[0] != 0xFF ||
        jpegBytes[1] != 0xD8) {
      debugPrint('無效 JPEG，略過推論');
      return const [];
    }

    // 在推論前決定影格時間。
    final frameTime = _resolveFrameTime(
      _monotonic.elapsed,
      DateTime.now(),
      capturedAt,
    );

    _isProcessingFrame = true;

    if (_phoneProfile) {
      final nowFps = DateTime.now();
      _fpsSince ??= nowFps;
      _fpsCount++;
      final ms = nowFps.difference(_fpsSince!).inMilliseconds;
      if (ms >= 2000) {
        debugPrint(
            '避障擷取速度（手機）：${(_fpsCount * 1000 / ms).toStringAsFixed(1)} 張/秒');
        _fpsCount = 0;
        _fpsSince = nowFps;
      }
    }

    final done = Completer<void>();
    _activeInference = done;

    final elapsed = Stopwatch()..start();

    try {
      // ========== 1. YOLO 推論 ==========
      final Map<String, dynamic> prediction = await yolo.predict(
        jpegBytes,
        confidenceThreshold: ObstacleConfig.yoloConfidence,
        iouThreshold: ObstacleConfig.yoloIou,
      );

      elapsed.stop();

      _lastValidFrameAt = DateTime.now();

      if (!_hasReceivedValidFrame) {
        debugPrint('收到有效鏡頭影格 ${width}x$height');
      }

      _hasReceivedValidFrame = true;
      _cameraFailureAnnounced = false;

      if (!_firstPredictionLogged) {
        _firstPredictionLogged = true;

        debugPrint('YOLO 欄位：${prediction.keys.toList()}');

        final raw = prediction['detections'];

        if (raw is List && raw.isNotEmpty) {
          debugPrint('第一筆 detection：${raw.first}');
        }
      }

      // ========== 2. 解析辨識框 ==========
      final detections = _convertPrediction(prediction);

      if (detections.isNotEmpty && !_firstDetectionLogged) {
        _firstDetectionLogged = true;
        debugPrint('成功解析 ${detections.length} 個框');
      }

      // ========== 3. Tracker ==========
      final tracked = _tracker.update(
        detections,
        timestamp: frameTime,
      );

      // ========== 4. TTC Estimator ==========
      final ttcMap = _ttc.update(
        tracked,
        timestamp: frameTime,
      );

      _ttc.retainTracks(_tracker.activeTrackIds);

      _lastTtc = ttcMap;

      // ========== 5. Decision ==========
      final result = _decision.analyze(
        tracked,
        ttcMap,
        timestamp: frameTime,
      );

      _currentDecision = result;

      // 只有 Decision 判定 CLEARED 或 7 秒過期回收，才忘掉語音紀錄。
      // 不使用 Tracker 的回收 ID（2.5 秒），避免提早重播。
      _alert.forgetTracks({
        ..._decision.clearedTrackIds,
        ..._decision.retiredTrackIds,
      });

      // ========== 6. TTC 建立延遲與事件 Log ==========
      for (final d in tracked) {
        final id = d.trackId;
        if (id == null) continue;

        _firstSeenAt.putIfAbsent(id, () => frameTime);

        if (ttcMap[id]?.reliable == true &&
            _firstValidTtcLogged.add(id)) {
          final latency = frameTime - _firstSeenAt[id]!;

          debugPrint(
            'Track #$id 首次可靠 TTC 延遲：'
            '${latency.inMilliseconds}ms',
          );
        }
      }

      final retired = {
        ..._decision.retiredTrackIds,
        ..._tracker.retiredTrackIds,
      };

      for (final id in retired) {
        if (_firstSeenAt.containsKey(id) &&
            !_firstValidTtcLogged.contains(id)) {
          debugPrint(
            '事件：Track #$id 出現過但從未建立可靠 TTC',
          );
        }

        _firstSeenAt.remove(id);
        _firstValidTtcLogged.remove(id);
      }

      // ========== 7. Alert ==========
      if (ObstacleConfig.enableTtcAlerts) {
        await _alert.handle(result);
      } else {
        // 觀察模式只輸出 TTC Log，不播放任何避障警示，
        // 也不使用舊的固定框寬警示。
        await _alert.handle(ObstacleDecisionResult.none());
      }

      // ========== 8. Log ==========
      _logCsv(frameTime, tracked, result);

      _logResults(
        elapsed.elapsedMilliseconds,
        tracked,
        result,
      );

      // 回傳追蹤框，供 UI 繪製。
      return tracked;
    } catch (error) {
      debugPrint('避障影格處理失敗：$error');

      // 這張失敗不能拿舊框當新觀測，只讓 Decision 保留既有狀態。
      final failTime = _resolveFrameTime(
        _monotonic.elapsed,
        DateTime.now(),
        null,
      );

      final held = _decision.analyze(
        const [],
        const {},
        timestamp: failTime,
      );

      _currentDecision = held;

      if (ObstacleConfig.enableTtcAlerts) {
        await _alert.handle(held);
      }

      return const [];
    } finally {
      if (elapsed.isRunning) {
        elapsed.stop();
      }

      _isProcessingFrame = false;

      if (!done.isCompleted) {
        done.complete();
      }

      if (identical(_activeInference, done)) {
        _activeInference = null;
      }
    }
  }

  // ========== 解析 YOLO 結果 ==========
  List<ObstacleDetectionResult> _convertPrediction(
    Map<String, dynamic> prediction,
  ) {
    final dynamic raw = prediction['detections'] is List
        ? prediction['detections']
        : prediction['boxes'];

    final output = <ObstacleDetectionResult>[];

    if (raw is! List) return output;

    for (final item in raw) {
      if (item is! Map) continue;

      final d = <String, dynamic>{};

      for (final entry in item.entries) {
        d[entry.key.toString()] = entry.value;
      }

      final kind = (d['className'] ??
              d['class_name'] ??
              d['label'] ??
              d['name'] ??
              d['class'] ??
              '')
          .toString()
          .trim();

      final conf = _number(d['confidence'] ?? d['score']);

      final box = _readNormalizedBox(d['normalizedBox']) ??
          _readNormalizedBox(d);

      if (kind.isEmpty ||
          conf == null ||
          !conf.isFinite ||
          conf < 0 ||
          conf > 1 ||
          box == null) {
        continue;
      }

      // 類別名稱不在預期清單時只提醒一次，
      // 否則 TTC 會一直回報 unknown_class。
      if (!ObstacleConfig.isKnownKind(kind) &&
          _unknownKindsLogged.add(kind)) {
        debugPrint(
          '警告：模型輸出未知類別 "$kind"，'
          '請確認與 ObstacleConfig.knownKinds 一致',
        );
      }

      output.add(
        ObstacleDetectionResult(
          objectType: kind,
          confidence: conf,
          box: box,
        ),
      );
    }

    return output;
  }

  // ========== 讀取標準化框座標 ==========
  Rect? _readNormalizedBox(dynamic raw) {
    if (raw is Rect) {
      return _clampBox(raw);
    }

    if (raw is! Map) return null;

    final b = <String, dynamic>{};

    for (final entry in raw.entries) {
      b[entry.key.toString()] = entry.value;
    }

    final l = _number(b['left'] ?? b['x1_norm']);
    final t = _number(b['top'] ?? b['y1_norm']);
    final r = _number(b['right'] ?? b['x2_norm']);
    final bottom = _number(b['bottom'] ?? b['y2_norm']);

    if (l == null || t == null || r == null || bottom == null) {
      return null;
    }

    return _clampBox(Rect.fromLTRB(l, t, r, bottom));
  }

  Rect? _clampBox(Rect b) {
    if (!b.left.isFinite ||
        !b.right.isFinite ||
        !b.top.isFinite ||
        !b.bottom.isFinite) {
      return null;
    }

    final l = b.left.clamp(0.0, 1.0).toDouble();
    final t = b.top.clamp(0.0, 1.0).toDouble();
    final r = b.right.clamp(0.0, 1.0).toDouble();
    final bottom = b.bottom.clamp(0.0, 1.0).toDouble();

    return r > l && bottom > t
        ? Rect.fromLTRB(l, t, r, bottom)
        : null;
  }

  double? _number(dynamic v) {
    if (v is num) {
      return v.toDouble();
    }

    if (v is String) {
      return double.tryParse(v);
    }

    return null;
  }

  // ========== 攝影機逾時監控 ==========
  void _checkCameraTimeout() {
    if (!_isStarted || _isStopping || _cameraFailureAnnounced) {
      return;
    }

    final now = DateTime.now();

    if (!_hasReceivedValidFrame) {
      if (_startedAt != null &&
          now.difference(_startedAt!) >=
              ObstacleConfig.cameraTimeout) {
        unawaited(notifyCameraFailure('尚未收到有效鏡頭畫面'));
      }
    } else if (_lastValidFrameAt != null &&
        now.difference(_lastValidFrameAt!) >=
            ObstacleConfig.cameraTimeout) {
      unawaited(notifyCameraFailure('鏡頭影格或模型推論逾時'));
    }
  }

  // ========== 攝影機異常 ==========
  Future<void> notifyCameraFailure([
    String reason = '鏡頭連線異常',
  ]) async {
    if (_cameraFailureAnnounced || _isStopping || !_isStarted) {
      return;
    }

    _cameraFailureAnnounced = true;
    _hasReceivedValidFrame = false;

    debugPrint('避障鏡頭異常：$reason');

    _tracker.clear();
    _ttc.clear();
    _decision.clear();

    _lastTtc = {};
    _lastFrameTime = null;

    _firstSeenAt.clear();
    _firstValidTtcLogged.clear();

    _currentDecision = ObstacleDecisionResult.none();

    await _alert.reset();
    await _alert.announceCameraFailure();
  }

  // ========== 每張影格 CSV Log（可關閉） ==========
  void _logCsv(
    Duration frameTime,
    List<ObstacleDetectionResult> tracked,
    ObstacleDecisionResult result,
  ) {
    if (!ObstacleConfig.enableFrameCsvLog || !kDebugMode) {
      return;
    }

    if (!_csvHeaderLogged) {
      _csvHeaderLogged = true;

      debugPrint(
        'CSV_HEADER,time_ms,track,class,stable,conf,width,'
        'center_x,hits,ttc,ttc_reason,r2,samples,'
        'decision,state,hold_age_ms,decision_reason',
      );
    }

    final ms = frameTime.inMilliseconds;

    for (final d in tracked) {
      final e = _lastTtc[d.trackId];
      final isDecisionTrack = result.trackId == d.trackId;

      debugPrint(
        'CSV,$ms,${d.trackId},${d.objectType},'
        '${d.stableObjectType ?? '-'},'
        '${d.confidence.toStringAsFixed(2)},'
        '${d.box.width.toStringAsFixed(3)},'
        '${d.box.center.dx.toStringAsFixed(3)},'
        '${d.trackHits},'
        '${e?.seconds?.toStringAsFixed(2) ?? 'NA'},'
        '${e?.reason ?? 'unknown'},'
        '${e?.r2?.toStringAsFixed(2) ?? '-'},'
        '${e?.samples ?? 0},'
        '${isDecisionTrack ? result.warningType.name : '-'},'
        '${isDecisionTrack ? result.riskState.name : '-'},'
        '${isDecisionTrack ? (result.holdAge?.inMilliseconds ?? '-') : '-'},'
        '${isDecisionTrack ? result.reason : '-'}',
      );
    }

    // 沒有本張偵測、但仍有 HOLD 輸出的情況。
    if (tracked.isEmpty &&
        result.warningType != ObstacleWarningType.none) {
      debugPrint(
        'CSV,$ms,${result.trackId},-,-,-,-,-,-,NA,no_detection,-,0,'
        '${result.warningType.name},${result.riskState.name},'
        '${result.holdAge?.inMilliseconds ?? '-'},${result.reason}',
      );
    }
  }

  // ========== 摘要 Log（每 2 秒） ==========
  void _logResults(
    int ms,
    List<ObstacleDetectionResult> tracked,
    ObstacleDecisionResult result,
  ) {
    final now = DateTime.now();

    if (_lastLogTime != null &&
        now.difference(_lastLogTime!) <
            ObstacleConfig.diagnosticLogEvery) {
      return;
    }

    _lastLogTime = now;

    debugPrint('YOLO ${ms}ms，本幀框數=${tracked.length}');

    for (final d in tracked) {
      final e = _lastTtc[d.trackId];

      debugPrint(
        'Track=${d.trackId} '
        '${d.objectType} '
        'stable=${d.stableObjectType} '
        'conf=${d.confidence.toStringAsFixed(2)} '
        'hits=${d.trackHits} '
        'width=${d.box.width.toStringAsFixed(3)} '
        'TTC=${e?.seconds?.toStringAsFixed(2) ?? 'N/A'} '
        'reason=${e?.reason ?? 'unknown'} '
        'R2=${e?.r2?.toStringAsFixed(2) ?? '-'}',
      );
    }

    debugPrint(
      'Decision=${result.warningType.name} '
      'state=${result.riskState.name} '
      'direction=${result.direction?.name} '
      'id=${result.trackId} '
      'group=${result.groupKey ?? '-'} '
      'holdAge=${result.holdAge?.inMilliseconds ?? '-'}ms '
      'reason=${result.reason}',
    );
  }

  // ========== 清理資源 ==========
  Future<void> _cleanupResources() async {
    _cameraWatchdog?.cancel();
    _cameraWatchdog = null;

    final inFlight = _activeInference;

    if (inFlight != null && !inFlight.isCompleted) {
      await inFlight.future;
    }

    final model = _yolo;
    _yolo = null;

    if (model != null) {
      try {
        await model.dispose();
      } catch (e) {
        debugPrint('YOLO 清理失敗：$e');
      }
    }

    await _alert.stop();

    _tracker.clear();
    _ttc.clear();
    _decision.clear();

    _lastTtc = {};
    _lastFrameTime = null;

    _firstSeenAt.clear();
    _firstValidTtcLogged.clear();
    _unknownKindsLogged.clear();

    _currentDecision = ObstacleDecisionResult.none();

    _isStarted = false;
    _isProcessingFrame = false;
    _activeInference = null;

    _hasReceivedValidFrame = false;
    _cameraFailureAnnounced = false;

    _startedAt = null;
    _lastValidFrameAt = null;
    _lastLogTime = null;

    _firstPredictionLogged = false;
    _firstDetectionLogged = false;
    _csvHeaderLogged = false;
  }

  // ========== 停止 ==========
  Future<void> stop() async {
    if (_isStopping) return;

    while (_isStarting) {
      await Future<void>.delayed(
        const Duration(milliseconds: 20),
      );
    }

    if (!_isStarted && _yolo == null) {
      return;
    }

    _isStopping = true;

    try {
      await _cleanupResources();

      debugPrint('避障已停止');
    } finally {
      _isStopping = false;
    }
  }
}
