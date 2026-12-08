import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/feature_models.dart';
import 'api_config.dart';
import 'contact_service.dart';
import 'user_settings.dart';

/// v22：後端回報的失敗原因（例如「所有緊急聯絡人都關閉了 SOS 通知…」）。
/// toString 只回傳中文原因，不會再出現英文的「Exception:」字樣。
class EmergencyException implements Exception {
  final String message;
  EmergencyException(this.message);
  @override
  String toString() => message;
}

/// 緊急聯絡模組服務層。
/// 對應 API_SPEC.md：POST /emergency/trigger
/// （組員原本路徑是 /emergency/sos，整合時已修正對齊規格，見 CHANGELOG）
class EmergencyService {
  final String _endpoint =
      '${ApiConfig.baseUrl}${ApiConfig.apiPrefix}/emergency/trigger';

  /// v22：把各種錯誤變成使用者聽得懂的一句話（畫面顯示和語音播報共用）
  static String friendlyError(Object e) {
    if (e is EmergencyException) return e.message;
    final s = e.toString();
    if (s.contains('SocketException') ||
        s.contains('ClientException') ||
        s.contains('TimeoutException') ||
        s.contains('Failed host lookup')) {
      return '連不上伺服器，請確認網路，以及後端是否已啟動';
    }
    return '求助發送失敗';
  }

  Future<EmergencyModel> trigger({
    double? latitude,
    double? longitude,
    String reason = '使用者觸發緊急求助',
    String? target, // 使用者說的對象（例如「我要發送給姑姑」），null＝通知全部
  }) async {
    // 2026-10-31：聯絡人存在手機，按 SOS 時一起送給後端（後端不存聯絡人）
    final saved = await ContactService().fetchContacts();
    final contacts = saved
        .map((c) => {
              'contact_name': c.contactName,
              'relationship': c.relationship,
              'email': c.email,
              'notify_on_sos': c.notifyOnSos ? 1 : 0,
            })
        .toList();

    final response = await http.post(
      Uri.parse(_endpoint),
      headers: ApiConfig.headers(),
      body: jsonEncode({
        'contacts': contacts,
        'reason': reason,
        // 2026-10-29：通知裡顯示「求助者：○○」
        'user_name': UserSettings.instance.userName,
        if (target != null && target.isNotEmpty) 'target': target,
        // 取不到位置時不送座標，後端會在通知中寫「位置未知」
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
      }),
    ).timeout(const Duration(seconds: 40)); // 雲端休眠剛醒來要等一陣子；再久就當失敗，不要讓語音一直被卡住

    final json = jsonDecode(response.body) as Map<String, dynamic>;

    if (json['status'] != 'success') {
      throw EmergencyException('${json['message'] ?? '緊急求助發送失敗'}');
    }

    return EmergencyModel.fromJson(json['data'] as Map<String, dynamic>);
  }
}
