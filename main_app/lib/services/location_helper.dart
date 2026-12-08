import 'package:geolocator/geolocator.dart';

/// 取得目前位置的共用小工具（整合負責人新增，2026-10-28）。
///
/// 與導航那邊不同：這裡**失敗不丟例外，回傳 null**，因為緊急求助即使拿不到
/// 位置也要照常送出（只是通知裡會寫「位置未知」），不能因為 GPS 失敗就讓
/// 求助整個失敗。
class LocationHelper {
  static Future<Position?> currentPositionOrNull({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }

      return await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: timeout,
      );
    } catch (_) {
      // 逾時、權限、裝置問題都一律當作「拿不到位置」
      return null;
    }
  }
}
