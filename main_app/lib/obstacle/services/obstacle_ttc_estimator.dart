import '../models/obstacle_detection_result.dart';
import 'obstacle_config.dart';

/// seconds == null 代表沒有可信的接近時間，不等於安全。
class ObstacleTtcEstimate {
  const ObstacleTtcEstimate(
    this.seconds,
    this.reason,
    this.samples, {
    this.r2,
  });

  final double? seconds;
  final String reason;
  final int samples;
  final double? r2;

  bool get reliable => seconds != null;
}

class _TtcSample {
  const _TtcSample(
    this.time,
    this.width,
    this.centerX,
    this.kind,
  );

  final Duration time;
  final double width;
  final double centerX;
  final String kind;
}

class ObstacleTtcEstimator {
  // 【整合者補回】TTC 的時間條件（外接鏡頭 = Rouxin 預設值；手機鏡頭由 controller 放寬）
  Duration window = ObstacleConfig.ttcWindow;
  int minSamples = ObstacleConfig.ttcMinSamples;
  Duration maxSampleGap = ObstacleConfig.ttcMaxSampleGap;

  final Stopwatch _clock = Stopwatch()..start();

  final Map<int, List<_TtcSample>> _history = {};

  Map<int, ObstacleTtcEstimate> update(
    List<ObstacleDetectionResult> detections, {
    Duration? timestamp,
  }) {
    final now = timestamp ?? _clock.elapsed;
    final output = <int, ObstacleTtcEstimate>{};

    for (final d in detections) {
      final id = d.trackId;
      if (id == null) continue;

      final history = _history.putIfAbsent(id, () => []);

      history.removeWhere(
        (s) => now - s.time > window,
      );

      final w = d.box.width;
      final kind = ObstacleConfig.normalizeKind(d.objectType);

      // 低信心或未知類別：不寫入歷史。
      if (d.confidence < ObstacleConfig.minConfidence(kind)) {
        output[id] = ObstacleTtcEstimate(
          null,
          ObstacleConfig.isKnownKind(kind)
              ? 'low_confidence'
              : 'unknown_class',
          history.length,
        );
        continue;
      }

      if (!w.isFinite || w <= 0.01 || w >= 0.99) {
        history.clear();

        output[id] = const ObstacleTtcEstimate(
          null,
          'invalid_width',
          0,
        );
        continue;
      }

      // 框被畫面裁切，框寬不再可靠。
      if (d.box.left <= ObstacleConfig.ttcEdgeMargin ||
          d.box.right >= 1 - ObstacleConfig.ttcEdgeMargin) {
        history.clear();

        output[id] = const ObstacleTtcEstimate(
          null,
          'box_clipped',
          0,
        );
        continue;
      }

      if (history.isNotEmpty) {
        final prev = history.last;
        final gap = now - prev.time;
        final dt = gap.inMicroseconds / 1000000.0;

        final relativeJump = (w / prev.width - 1).abs();

        final move = (d.box.center.dx - prev.centerX).abs();

        if (gap <= Duration.zero ||
            gap > maxSampleGap ||
            relativeJump > ObstacleConfig.ttcMaxWidthJump ||
            (kind != prev.kind &&
                relativeJump >
                    ObstacleConfig.ttcClassChangeJump) ||
            move > ObstacleConfig.ttcMaxCenterJump ||
            (dt > 0 &&
                move / dt > ObstacleConfig.ttcMaxCenterSpeed)) {
          history
            ..clear()
            ..add(
              _TtcSample(now, w, d.box.center.dx, kind),
            );

          output[id] = const ObstacleTtcEstimate(
            null,
            'history_reset',
            1,
          );
          continue;
        }
      }

      history.add(
        _TtcSample(now, w, d.box.center.dx, kind),
      );

      output[id] = _fit(history);
    }

    return output;
  }

  ObstacleTtcEstimate _fit(List<_TtcSample> samples) {
    final n = samples.length;

    if (n < minSamples) {
      return ObstacleTtcEstimate(null, 'collecting_frames', n);
    }

    if (samples.last.time - samples.first.time <
        ObstacleConfig.ttcMinSpan) {
      return ObstacleTtcEstimate(null, 'collecting_time', n);
    }

    final last = samples.last.time;

    // x：相對現在的時間（過去為負），y：框寬倒數。
    final xs = samples
        .map((s) =>
            (s.time - last).inMicroseconds / 1000000.0)
        .toList();

    final ys = samples.map((s) => 1.0 / s.width).toList();

    final mx = xs.reduce((a, b) => a + b) / n;
    final my = ys.reduce((a, b) => a + b) / n;

    var sxx = 0.0;
    var sxy = 0.0;
    var syy = 0.0;

    for (var i = 0; i < n; i++) {
      final dx = xs[i] - mx;
      final dy = ys[i] - my;

      sxx += dx * dx;
      sxy += dx * dy;
      syy += dy * dy;
    }

    if (sxx <= 1e-9 || syy <= 1e-9) {
      return ObstacleTtcEstimate(null, 'not_approaching', n);
    }

    // y = slope*x + intercept
    final slope = sxy / sxx;
    final intercept = my - slope * mx;

    if (slope >= -1e-6 || intercept <= 0) {
      return ObstacleTtcEstimate(null, 'not_approaching', n);
    }

    // 以擬合線判斷長期增長，不只比較頭尾兩個框。
    final firstFitted = intercept + slope * xs.first;

    if (firstFitted <= 0 ||
        firstFitted / intercept - 1 <
            ObstacleConfig.ttcMinFittedGrowth) {
      return ObstacleTtcEstimate(
        null,
        'insufficient_fitted_growth',
        n,
      );
    }

    var errorSum = 0.0;

    for (var i = 0; i < n; i++) {
      final e = ys[i] - (intercept + slope * xs[i]);
      errorSum += e * e;
    }

    final r2 =
        (1 - errorSum / syy).clamp(0.0, 1.0).toDouble();

    // TTC = -截距 / 斜率
    final ttc = -intercept / slope;

    if (r2 < ObstacleConfig.ttcMinR2 ||
        !ttc.isFinite ||
        ttc <= 0 ||
        ttc > ObstacleConfig.ttcMaxSeconds) {
      return ObstacleTtcEstimate(
        null,
        'poor_fit_or_range',
        n,
        r2: r2,
      );
    }

    return ObstacleTtcEstimate(ttc, 'valid', n, r2: r2);
  }

  void retainTracks(Set<int> activeIds) {
    _history.removeWhere(
      (id, _) => !activeIds.contains(id),
    );
  }

  void clear() {
    _history.clear();
  }
}
