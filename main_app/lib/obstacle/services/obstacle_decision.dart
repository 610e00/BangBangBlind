import 'dart:math' as math;
import 'dart:ui';

import '../models/obstacle_detection_result.dart';
import 'obstacle_config.dart';
import 'obstacle_ttc_estimator.dart';

// 保留舊列舉值，避免整合端 switch 編譯失敗。
enum ObstacleDirection {
  left,
  leftCenter,
  center,
  rightCenter,
  right,
}

enum ObstacleWarningType {
  none,
  frontWarning,
  frontDanger,
  sideDanger,
  sideCritical,
}

enum ObstacleRiskState {
  active,
  hold,
  cleared,
}

class ObstacleDecisionResult {
  const ObstacleDecisionResult({
    required this.obstacle,
    required this.direction,
    required this.warningType,
    required this.closeness,
    this.trackId,
    this.ttcSeconds,
    this.riskState = ObstacleRiskState.active,
    this.genericSpeech = false,
    this.groupKey,
    this.holdAge,
    this.reason = '',
  });

  final ObstacleDetectionResult? obstacle;
  final ObstacleDirection? direction;
  final ObstacleWarningType warningType;

  // 目前代表中央覆蓋比例，不代表公尺。
  final double closeness;

  final int? trackId;
  final double? ttcSeconds;
  final ObstacleRiskState riskState;
  final bool genericSpeech;
  final String? groupKey;

  // HOLD 已持續多久
  final Duration? holdAge;

  final String reason;

  bool get isHold => riskState == ObstacleRiskState.hold;

  factory ObstacleDecisionResult.none() {
    return const ObstacleDecisionResult(
      obstacle: null,
      direction: null,
      warningType: ObstacleWarningType.none,
      closeness: 0,
      riskState: ObstacleRiskState.cleared,
    );
  }
}

class _RiskMemory {
  ObstacleWarningType level = ObstacleWarningType.none;

  ObstacleDirection direction = ObstacleDirection.center;

  ObstacleDetectionResult? lastDetection;

  Duration? lastSeen;
  Duration? outsideSince;
  Duration? urgentReleaseSince;
  Duration? firstReleaseSince;
  Duration? sideReleaseSince;
  Duration? holdSince;

  // 側邊 TTC 失效的獨立計時
  Duration? sideHoldSince;

  int overlapHits = 0;
  double coverage = 0;
}

class ObstacleDecision {
  // 【整合者補回】連續命中幾次才警示：外接鏡頭 3、手機鏡頭 2（由 controller 切換）
  int minTrackHits = ObstacleConfig.minTrackHits;

  final Stopwatch _clock = Stopwatch()..start();

  final Map<int, _RiskMemory> _memory = {};

  // 真正離開路徑，重新進入可再播
  final Set<int> clearedTrackIds = {};

  // 逾時回收
  final Set<int> retiredTrackIds = {};

  ObstacleDecisionResult analyze(
    List<ObstacleDetectionResult> detections,
    Map<int, ObstacleTtcEstimate> ttcById, {
    Duration? timestamp,
  }) {
    final now = timestamp ?? _clock.elapsed;

    clearedTrackIds.clear();
    retiredTrackIds.clear();

    final candidates = <ObstacleDecisionResult>[];
    final seen = <int>{};

    for (final d in detections) {
      final id = d.trackId;

      if (id == null ||
          d.box.width <= 0 ||
          d.box.height <= 0) {
        continue;
      }

      seen.add(id);

      final m = _memory.putIfAbsent(id, _RiskMemory.new);

      // 漏框後，中央重疊次數重新累積。
      if (m.lastSeen != null &&
          now - m.lastSeen! >
              ObstacleConfig.missingAudioHold) {
        m.overlapHits = 0;
      }

      m.lastSeen = now;
      m.lastDetection = d;

      final old = m.level;
      final box = d.box;

      final centerX = box.width >=
                  ObstacleConfig.largeBoxReferenceWidth &&
              d.reliableCenterX != null
          ? d.reliableCenterX!
          : box.center.dx;

      final direction =
          _direction(centerX.clamp(0.0, 1.0).toDouble());

      // 物體框與中央通行區域的水平重疊。
      final overlap = math.max(
        0.0,
        math.min(box.right, ObstacleConfig.centralRight) -
            math.max(box.left, ObstacleConfig.centralLeft),
      );

      final objectOverlap = overlap / box.width;

      m.coverage = (overlap /
              (ObstacleConfig.centralRight -
                  ObstacleConfig.centralLeft))
          .clamp(0.0, 1.0)
          .toDouble();

      if (objectOverlap >= ObstacleConfig.centralOverlapRatio) {
        m.overlapHits++;
      } else {
        m.overlapHits = 0;
      }

      final inCenter =
          direction == ObstacleDirection.center ||
              m.overlapHits >= ObstacleConfig.centralOverlapHits;

      if (inCenter) {
        m.outsideSince = null;
      } else {
        m.outsideSince ??= now;
      }

      final kind = ObstacleConfig.normalizeKind(d.objectType);

      final validDetection =
          d.trackHits >= minTrackHits &&
              d.confidence >= ObstacleConfig.minConfidence(kind);

      final estimate = ttcById[id];

      final ttc = validDetection ? estimate?.seconds : null;

      // 側邊 TTC 恢復可靠，側邊 HOLD 計時才重設。
      if (ttc != null) {
        m.sideHoldSince = null;
      }

      var level = ObstacleWarningType.none;
      var hold = false;
      var reason = 'observing';

      // ========== 中央警示 ==========
      if (inCenter) {
        m.sideHoldSince = null;

        if (ttc != null) {
          // 第二階段：TTC <= 2 秒。
          // 已進入第二階段時，TTC 回升到 2.8 秒後需持續 700ms 才降級。
          if (ttc <= ObstacleConfig.urgentTtc ||
              (old == ObstacleWarningType.frontDanger &&
                  ttc < ObstacleConfig.urgentReleaseTtc)) {
            level = ObstacleWarningType.frontDanger;
            m.urgentReleaseSince = null;
            reason = 'front_urgent';
          } else if (old == ObstacleWarningType.frontDanger) {
            m.urgentReleaseSince ??= now;

            if (now - m.urgentReleaseSince! <
                ObstacleConfig.releaseConfirm) {
              level = ObstacleWarningType.frontDanger;
              reason = 'urgent_downgrade_pending';
            }
          }

          // 第一階段：TTC <= 3.5 秒（遲滯 4.5 秒）。
          if (level == ObstacleWarningType.none) {
            if (ttc <= ObstacleConfig.firstTtc ||
                (_isFront(old) &&
                    ttc < ObstacleConfig.firstReleaseTtc)) {
              level = ObstacleWarningType.frontWarning;
              m.firstReleaseSince = null;
              reason = 'front_warning';
            } else if (_isFront(old)) {
              m.firstReleaseSince ??= now;

              if (now - m.firstReleaseSince! <
                  ObstacleConfig.releaseConfirm) {
                level = ObstacleWarningType.frontWarning;
                reason = 'front_release_pending';
              }
            }
          }
        } else if (_isFront(old)) {
          // TTC 失效：保留既有風險狀態，不重播語音。
          // 是否繼續發出緊急短音由 Alert 依 holdAge 判斷。
          level = old;
          hold = true;
          reason = 'ttc_unreliable_hold';

          m.urgentReleaseSince = null;
          m.firstReleaseSince = null;
        }
      }

      // ========== 離開中央確認 ==========
      else if (_isFront(old) &&
          m.outsideSince != null &&
          now - m.outsideSince! < ObstacleConfig.outsideConfirm) {
        level = old;
        hold = true;
        reason = 'outside_pending';
      }

      // ========== 左右側短音 ==========
      else if (_nearSideBoundary(box, centerX) &&
          validDetection &&
          ttc != null) {
        if (ttc <= ObstacleConfig.sideTtc ||
            (old == ObstacleWarningType.sideCritical &&
                ttc < ObstacleConfig.sideReleaseTtc)) {
          level = ObstacleWarningType.sideCritical;
          m.sideReleaseSince = null;
          reason = 'side_beep';
        } else if (old == ObstacleWarningType.sideCritical) {
          m.sideReleaseSince ??= now;

          if (now - m.sideReleaseSince! <
              ObstacleConfig.releaseConfirm) {
            level = ObstacleWarningType.sideCritical;
            reason = 'side_release_pending';
          }
        }
      }

      // ========== 側邊 TTC 失效：獨立計時 ==========
      else if (old == ObstacleWarningType.sideCritical &&
          ttc == null) {
        m.sideHoldSince ??= now;

        if (now - m.sideHoldSince! < ObstacleConfig.sideHoldMax) {
          level = old;
          hold = true;
          reason = 'side_unreliable_hold';
        }
      }

      // HOLD 累計計時：第一次進入時記錄，之後不重設。
      if (hold) {
        m.holdSince ??= now;
      } else {
        m.holdSince = null;
      }

      // 警示階段歸零不等於 CLEARED。
      // CLEARED 需要：離開中央 >= 1 秒，且有不再接近的證據。
      final outsideLongEnough = m.outsideSince != null &&
          now - m.outsideSince! >= ObstacleConfig.outsideConfirm;

      final nonApproachingEvidence =
          estimate?.reason == 'not_approaching' ||
              (ttc != null &&
                  ttc >= ObstacleConfig.firstReleaseTtc);

      if (outsideLongEnough &&
          nonApproachingEvidence &&
          level == ObstacleWarningType.none) {
        clearedTrackIds.add(id);
      }

      m.level = level;

      m.direction =
          _isFront(level) ? ObstacleDirection.center : direction;

      if (level != ObstacleWarningType.none) {
        candidates.add(
          ObstacleDecisionResult(
            obstacle: d,
            direction: m.direction,
            warningType: level,
            closeness: m.coverage,
            trackId: id,
            ttcSeconds: ttc,
            riskState: hold
                ? ObstacleRiskState.hold
                : ObstacleRiskState.active,
            holdAge: hold ? now - m.holdSince! : null,
            reason: reason,
          ),
        );
      }
    }

    // ========== 短暫漏框 ==========
    // 保留危險狀態，不把舊 TTC 當新資料。
    for (final entry in _memory.entries) {
      if (seen.contains(entry.key)) continue;

      final m = entry.value;
      m.overlapHits = 0;

      if (m.lastSeen == null ||
          m.lastDetection == null ||
          m.level == ObstacleWarningType.none) {
        continue;
      }

      if (now - m.lastSeen! <= ObstacleConfig.missingAudioHold) {
        // 若之前沒有 HOLD，從最後一次看到的時間開始累計。
        m.holdSince ??= m.lastSeen;

        candidates.add(
          ObstacleDecisionResult(
            obstacle: m.lastDetection,
            direction: m.direction,
            warningType: m.level,
            closeness: m.coverage,
            trackId: entry.key,
            riskState: ObstacleRiskState.hold,
            holdAge: now - m.holdSince!,
            reason: 'brief_missing',
          ),
        );
      }
    }

    // ========== 回收過期記憶（7 秒） ==========
    // 回收不代表前方安全，只代表允許該 ID 日後重新播報。
    _memory.removeWhere((id, m) {
      final expired = m.lastSeen != null &&
          now - m.lastSeen! > ObstacleConfig.staleTrackCleanup;

      if (expired) {
        retiredTrackIds.add(id);
      }

      return expired;
    });

    if (candidates.isEmpty) {
      return ObstacleDecisionResult.none();
    }

    // ========== 多物體優先順序 ==========
    // ACTIVE 優先，HOLD 只在沒有 ACTIVE 時才輸出。
    final active = candidates.where((c) => !c.isHold).toList();

    final pool = active.isNotEmpty ? active : candidates;

    // 中央第二階段 > 中央第一階段 > 左右側
    final maxPriority = pool
        .map((c) => _priority(c.warningType))
        .reduce((a, b) => a > b ? a : b);

    final sameStage = pool
        .where((c) => _priority(c.warningType) == maxPriority)
        .toList();

    final knownTtc =
        sameStage.where((c) => c.ttcSeconds != null).toList();

    ObstacleDecisionResult best;

    if (knownTtc.isEmpty) {
      best = sameStage.reduce(
        (a, b) => a.closeness >= b.closeness ? a : b,
      );
    } else {
      final smallest = knownTtc
          .map((c) => c.ttcSeconds!)
          .reduce((a, b) => a < b ? a : b);

      // 先找 TTC 最小者，再看和它相差不超過 0.3 秒的，
      // 在這一組中比較中央覆蓋程度。
      final tied = knownTtc
          .where((c) =>
              c.ttcSeconds! - smallest <=
              ObstacleConfig.ttcTieSeconds)
          .toList();

      best = tied.reduce(
        (a, b) => a.closeness >= b.closeness ? a : b,
      );
    }

    // ========== 多個中央高風險障礙物 ==========
    // 只計算 ACTIVE、TTC 可靠且 <= 3.5 秒，TTC 彼此接近者。
    if (!best.isHold &&
        _isFront(best.warningType) &&
        best.ttcSeconds != null) {
      final peers = active
          .where((c) =>
              _isFront(c.warningType) &&
              c.ttcSeconds != null &&
              c.ttcSeconds! <= ObstacleConfig.firstTtc &&
              (c.ttcSeconds! - best.ttcSeconds!).abs() <=
                  ObstacleConfig.multiObjectTtcGap)
          .toList();

      if (peers.length >= 2 &&
          peers.any((c) => c.trackId == best.trackId)) {
        final ids = peers.map((c) => c.trackId!).toList()
          ..sort();

        return ObstacleDecisionResult(
          obstacle: best.obstacle,
          direction: best.direction,
          warningType: best.warningType,
          closeness: best.closeness,
          trackId: best.trackId,
          ttcSeconds: best.ttcSeconds,
          riskState: best.riskState,
          genericSpeech: true,
          groupKey: ids.join('|'),
          reason: 'multiple_central_risks',
        );
      }
    }

    return best;
  }

  static bool _isFront(ObstacleWarningType type) {
    return type == ObstacleWarningType.frontWarning ||
        type == ObstacleWarningType.frontDanger;
  }

  static int _priority(ObstacleWarningType type) {
    switch (type) {
      case ObstacleWarningType.frontDanger:
        return 4;
      case ObstacleWarningType.frontWarning:
        return 3;
      case ObstacleWarningType.sideCritical:
        return 2;
      case ObstacleWarningType.sideDanger:
        return 1;
      case ObstacleWarningType.none:
        return 0;
    }
  }

  static ObstacleDirection _direction(double x) {
    if (x < 0.20) return ObstacleDirection.left;
    if (x < 0.30) return ObstacleDirection.leftCenter;
    if (x <= 0.70) return ObstacleDirection.center;
    if (x <= 0.80) return ObstacleDirection.rightCenter;
    return ObstacleDirection.right;
  }

  static bool _nearSideBoundary(Rect box, double x) {
    if (x < ObstacleConfig.centralLeft) {
      return box.right >=
          ObstacleConfig.centralLeft -
              ObstacleConfig.sideBoundaryMargin;
    }

    if (x > ObstacleConfig.centralRight) {
      return box.left <=
          ObstacleConfig.centralRight +
              ObstacleConfig.sideBoundaryMargin;
    }

    return false;
  }

  void clear() {
    _memory.clear();
    clearedTrackIds.clear();
    retiredTrackIds.clear();
  }
}
