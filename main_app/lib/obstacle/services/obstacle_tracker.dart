import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../models/obstacle_detection_result.dart';
import 'obstacle_config.dart';

/// 【整合者補回】手機鏡頭／外接鏡頭兩套追蹤時間參數。
/// 外接鏡頭 = Rouxin v2 的 ObstacleConfig 預設值；
/// 手機鏡頭 = 沿用主 App 舊版「時間放寬為 2 倍」的做法。
class TrackingProfile {
  const TrackingProfile({
    required this.normalMatch,
    required this.hitsResetGap,
    required this.reliableCenterAge,
  });

  final Duration normalMatch;
  final Duration hitsResetGap;
  final Duration reliableCenterAge;

  static const TrackingProfile external = TrackingProfile(
    normalMatch: ObstacleConfig.trackerNormalMatch,
    hitsResetGap: ObstacleConfig.trackerHitsResetGap,
    reliableCenterAge: ObstacleConfig.trackerReliableCenterAge,
  );

  static const TrackingProfile phone = TrackingProfile(
    normalMatch: Duration(milliseconds: 1400),
    hitsResetGap: Duration(milliseconds: 1600),
    reliableCenterAge: Duration(milliseconds: 2400),
  );
}

class ObstacleTracker {
  final Stopwatch _clock = Stopwatch()..start();
  final List<_Track> _tracks = [];
  final Map<String, Duration> _dedupLogAt = {};

  // 本張影格被 Tracker 回收的 ID。
  // 注意：Tracker 回收不代表 Decision 已 CLEARED，
  // 不應該拿它來清除語音紀錄。
  // 【整合者補回】目前使用的鏡頭參數（由 controller.setCameraProfile 切換）
  TrackingProfile profile = TrackingProfile.external;

  final Set<int> retiredTrackIds = {};

  int _nextId = 1;

  // 包含尚在待回收期間的 ID。
  Set<int> get activeTrackIds =>
      _tracks.map((t) => t.id).toSet();

  List<ObstacleDetectionResult> update(
    List<ObstacleDetectionResult> detections, {
    Duration? timestamp,
  }) {
    final now = timestamp ?? _clock.elapsed;

    retiredTrackIds.clear();

    _tracks.removeWhere((t) {
      final expired = now - t.lastSeen >
          ObstacleConfig.trackerDormantRecovery;
      if (expired) retiredTrackIds.add(t.id);
      return expired;
    });

    final sorted = [...detections]
      ..sort(
        (a, b) => b.confidence.compareTo(a.confidence),
      );

    // ========== 同一影格的重複框過濾 ==========
    final filtered = <ObstacleDetectionResult>[];

    for (final d in sorted) {
      ObstacleDetectionResult? duplicate;

      for (final kept in filtered) {
        final iou = _iou(d.box, kept.box);

        final distance = _distance(
          d.box.center,
          kept.box.center,
        );

        final area = _areaRatio(d.box, kept.box);

        if (iou >= ObstacleConfig.duplicateIou &&
            distance <=
                ObstacleConfig.duplicateCenterDistance &&
            area >= ObstacleConfig.duplicateAreaRatio) {
          duplicate = kept;
          _logDuplicate(d, kept, iou, now);
          break;
        }
      }

      if (duplicate == null ||
          !ObstacleConfig.enableCrossClassDedup) {
        filtered.add(d);
      }
    }

    // ========== 全影格候選配對 ==========
    final edges = <_Edge>[];

    for (var i = 0; i < filtered.length; i++) {
      for (final t in _tracks) {
        final missing = now - t.lastSeen;
        final predicted = t.predictedBox(now);

        final iou = _iou(predicted, filtered[i].box);

        final distance = _distance(
          predicted.center,
          filtered[i].box.center,
        );

        final areaRatio = _areaRatio(
          t.box,
          filtered[i].box,
        );

        final dormant =
            missing > profile.normalMatch;

        final plausible = dormant
            ? distance <=
                    ObstacleConfig.trackerDormantMaxDistance &&
                areaRatio >=
                    ObstacleConfig.trackerDormantMinAreaRatio
            : iou >= ObstacleConfig.trackerMinIou ||
                (distance <=
                        ObstacleConfig.trackerMaxCenterDistance &&
                    areaRatio >=
                        ObstacleConfig.trackerMinAreaRatio);

        if (!plausible) continue;

        final score = iou * 2 +
            (1 - distance).clamp(0.0, 1.0).toDouble() *
                0.25 +
            areaRatio * 0.10 -
            (dormant ? 0.30 : 0.0);

        edges.add(_Edge(i, t, score));
      }
    }

    edges.sort((a, b) => b.score.compareTo(a.score));

    final assigned = <int, _Track>{};
    final usedTracks = <int>{};

    for (final e in edges) {
      if (assigned.containsKey(e.detectionIndex) ||
          usedTracks.contains(e.track.id)) {
        continue;
      }

      assigned[e.detectionIndex] = e.track;
      usedTracks.add(e.track.id);
    }

    // ========== 更新 Track 並輸出 ==========
    final output = <ObstacleDetectionResult>[];

    for (var i = 0; i < filtered.length; i++) {
      final d = filtered[i];

      final t = assigned[i] ??
          _Track(_nextId++, d.box, now);

      if (assigned[i] == null) {
        _tracks.add(t);
      }

      final gap = now - t.lastSeen;

      if (gap > profile.hitsResetGap) {
        t.resetVotes();
      }

      if (d.confidence >=
          ObstacleConfig.trackingMinConfidence) {
        t.confirmedHits++;
        t.recordClass(d.objectType);

        if (d.box.width <=
            ObstacleConfig.trackerReliableCenterMaxWidth) {
          t.reliableCenterX = d.box.center.dx;
          t.reliableCenterAt = now;
        }
      } else {
        t.confirmedHits = 0;
      }

      // 低信心框可幫助位置配對，但不會進入 TTC（Estimator 會過濾）。
      t.previousBox = t.box;
      t.previousSeen = t.lastSeen;
      t.box = d.box;
      t.lastSeen = now;

      final referenceValid =
          t.reliableCenterAt != null &&
              now - t.reliableCenterAt! <=
                  profile.reliableCenterAge;

      output.add(
        ObstacleDetectionResult(
          objectType: d.objectType,
          confidence: d.confidence,
          box: d.box,
          trackId: t.id,
          trackHits: t.confirmedHits,
          stableObjectType: t.stableClass,
          reliableCenterX:
              referenceValid ? t.reliableCenterX : null,
        ),
      );
    }

    return output;
  }

  // 去重 Log 節流：同一組類別 2 秒最多印一次。
  void _logDuplicate(
    ObstacleDetectionResult a,
    ObstacleDetectionResult kept,
    double iou,
    Duration now,
  ) {
    final kinds = [
      ObstacleConfig.normalizeKind(a.objectType),
      ObstacleConfig.normalizeKind(kept.objectType),
    ]..sort();

    final key = kinds.join('|');
    final last = _dedupLogAt[key];

    if (last != null &&
        now - last < ObstacleConfig.dedupLogEvery) {
      return;
    }

    _dedupLogAt[key] = now;

    debugPrint(
      '重複框檢查：'
      '${a.objectType}(${a.confidence.toStringAsFixed(2)}) / '
      '${kept.objectType}(${kept.confidence.toStringAsFixed(2)}), '
      'IoU=${iou.toStringAsFixed(2)}, '
      'boxA=${a.box}, boxB=${kept.box}, '
      'removed=${ObstacleConfig.enableCrossClassDedup}',
    );
  }

  static double _distance(Offset a, Offset b) =>
      (a - b).distance;

  static double _areaRatio(Rect a, Rect b) {
    final x = a.width * a.height;
    final y = b.width * b.height;

    if (x <= 0 || y <= 0) return 0;

    return math.min(x, y) / math.max(x, y);
  }

  static double _iou(Rect a, Rect b) {
    final w = math.max(
      0.0,
      math.min(a.right, b.right) -
          math.max(a.left, b.left),
    );

    final h = math.max(
      0.0,
      math.min(a.bottom, b.bottom) -
          math.max(a.top, b.top),
    );

    final intersection = w * h;

    final union = a.width * a.height +
        b.width * b.height -
        intersection;

    return union > 0 ? intersection / union : 0.0;
  }

  void clear() {
    _tracks.clear();
    retiredTrackIds.clear();
    _dedupLogAt.clear();
  }
}

class _Edge {
  _Edge(this.detectionIndex, this.track, this.score);

  final int detectionIndex;
  final _Track track;
  final double score;
}

class _Track {
  _Track(this.id, this.box, this.lastSeen);

  final int id;
  Rect box;
  Duration lastSeen;

  Rect? previousBox;
  Duration? previousSeen;

  int confirmedHits = 0;
  String? stableClass;

  double? reliableCenterX;
  Duration? reliableCenterAt;

  final List<String> _votes = [];

  // 預測位置僅供 ID 配對，絕不提供 TTC。
  Rect predictedBox(Duration now) {
    if (previousBox == null ||
        previousSeen == null ||
        lastSeen - previousSeen! <= Duration.zero ||
        lastSeen - previousSeen! >
            ObstacleConfig.trackerVelocityMaxGap) {
      return box;
    }

    final delta =
        (lastSeen - previousSeen!).inMicroseconds /
            1000000.0;

    final future =
        (now - lastSeen).inMicroseconds / 1000000.0;

    if (future <= 0) return box;

    final vx =
        (box.center.dx - previousBox!.center.dx) / delta;

    final vy =
        (box.center.dy - previousBox!.center.dy) / delta;

    final dx = (vx * future)
        .clamp(
          -ObstacleConfig.trackerMaxPredictionShift,
          ObstacleConfig.trackerMaxPredictionShift,
        )
        .toDouble();

    final dy = (vy * future)
        .clamp(
          -ObstacleConfig.trackerMaxPredictionShift,
          ObstacleConfig.trackerMaxPredictionShift,
        )
        .toDouble();

    return box.shift(Offset(dx, dy));
  }

  void resetVotes() {
    confirmedHits = 0;
    stableClass = null;
    _votes.clear();
  }

  void recordClass(String name) {
    final value = ObstacleConfig.normalizeKind(name);
    if (value.isEmpty) return;

    _votes.add(value);

    if (_votes.length > ObstacleConfig.classVoteWindow) {
      _votes.removeAt(0);
    }

    // 資料不足 5 次，不猜具體名稱。
    if (_votes.length < ObstacleConfig.classVoteWindow) {
      stableClass = null;
      return;
    }

    final count = <String, int>{};

    for (final v in _votes) {
      count[v] = (count[v] ?? 0) + 1;
    }

    final best = count.entries.reduce(
      (a, b) => a.value >= b.value ? a : b,
    );

    stableClass = best.value >= ObstacleConfig.classVoteMin
        ? best.key
        : null;
  }
}
