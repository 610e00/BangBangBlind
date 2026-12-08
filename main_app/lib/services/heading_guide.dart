import 'dart:math' as math;

/// 「起步校正」：使用者每走到新的一段路，走出約 10 公尺後，
/// 比對「實際行走方向」與「這段路應該走的方向」，用左／右轉來糾正。
/// （整合負責人新增，2026-10-28）
///
/// 為什麼不用手機羅盤？手機拿在手上、放口袋、掛脖子時，朝向都不等於
/// 身體朝向。GPS 算出的「從哪走到哪」才是使用者真正前進的方向。
///
/// 純計算、不依賴任何套件，方便單獨測試。
class HeadingGuide {
  /// 走出多少公尺才判斷（太短 GPS 誤差會蓋過實際位移）
  static const double minMoveMeters = 10.0;

  /// 距離這段終點太近就不判斷（快到了，方向差異沒意義）
  static const double minRemainingMeters = 30.0;

  /// 定位誤差超過多少公尺就不判斷
  static const double maxAccuracyMeters = 30.0;

  /// 方向差在這個範圍內視為「方向正確」
  static const double okToleranceDegrees = 30.0;

  /// 同一段路最多糾正幾次，避免一直唸
  static const int maxCorrections = 2;

  String? _stepKey;
  double? _anchorLat;
  double? _anchorLng;
  int _corrections = 0;
  bool _done = false;

  /// 重新開始導航時呼叫。
  void reset() {
    _stepKey = null;
    _anchorLat = null;
    _anchorLng = null;
    _corrections = 0;
    _done = false;
  }

  /// 每收到一次位置更新就呼叫。需要提醒使用者時回傳一句話，否則回傳 null。
  ///
  /// [stepKey] 用來辨認「現在是哪一段路」（段落換了就重新開始計算）。
  String? feed({
    required double lat,
    required double lng,
    required double? accuracy,
    required double? nextLat,
    required double? nextLng,
    required String stepKey,
  }) {
    if (nextLat == null || nextLng == null) return null;

    if (stepKey != _stepKey) {
      // 換到新的一段路：以目前位置當起點
      _stepKey = stepKey;
      _anchorLat = lat;
      _anchorLng = lng;
      _corrections = 0;
      _done = false;
      return null;
    }
    if (_done) return null;
    if (accuracy != null && accuracy > maxAccuracyMeters) return null;

    final aLat = _anchorLat!;
    final aLng = _anchorLng!;
    final moved = distanceMeters(aLat, aLng, lat, lng);
    if (moved < minMoveMeters) return null;

    final remaining = distanceMeters(lat, lng, nextLat, nextLng);
    if (remaining < minRemainingMeters) {
      _done = true;
      return null;
    }

    final walkBearing = bearingDegrees(aLat, aLng, lat, lng);
    final targetBearing = bearingDegrees(lat, lng, nextLat, nextLng);
    final diff = normalizeDegrees(targetBearing - walkBearing);
    final message = describe(diff, firstCheck: _corrections == 0);

    if (diff.abs() <= okToleranceDegrees) {
      _done = true;
      // 第一次就走對才說「方向正確」；糾正後走對了也說一聲讓使用者安心
      return message;
    }

    _corrections++;
    if (_corrections >= maxCorrections) _done = true;
    // 下一次判斷從現在的位置重新累積 10 公尺
    _anchorLat = lat;
    _anchorLng = lng;
    return message;
  }

  /// 把方向差（-180～180，正值＝目標在你的右邊）轉成口語。
  static String describe(double diff, {required bool firstCheck}) {
    final a = diff.abs();
    if (a <= okToleranceDegrees) {
      return firstCheck ? '方向正確，請繼續前進' : '方向正確了，請繼續前進';
    }
    if (a > 135) return '您好像走反方向了，請轉身後再前進';
    final side = diff > 0 ? '右' : '左';
    if (a <= 60) return '請稍微向$side轉，再繼續前進';
    if (a <= 110) return '請向$side轉，再繼續前進';
    return '請大幅向$side轉，再繼續前進';
  }

  /// 兩點間距離（公尺），球面近似。
  static double distanceMeters(
      double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = _rad(lat2 - lat1);
    final dLng = _rad(lng2 - lng1);
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(_rad(lat1)) *
            math.cos(_rad(lat2)) *
            math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.min(1.0, math.sqrt(a)));
  }

  /// 從點 1 看向點 2 的方位角（0～360 度，北＝0，順時針）。
  static double bearingDegrees(
      double lat1, double lng1, double lat2, double lng2) {
    final p1 = _rad(lat1);
    final p2 = _rad(lat2);
    final dl = _rad(lng2 - lng1);
    final y = math.sin(dl) * math.cos(p2);
    final x = math.cos(p1) * math.sin(p2) -
        math.sin(p1) * math.cos(p2) * math.cos(dl);
    return (_deg(math.atan2(y, x)) + 360) % 360;
  }

  /// 角度差正規化到 (-180, 180]。
  static double normalizeDegrees(double d) {
    var r = d % 360;
    if (r > 180) r -= 360;
    if (r <= -180) r += 360;
    return r;
  }

  static double _rad(double d) => d * math.pi / 180;
  static double _deg(double r) => r * 180 / math.pi;
}
