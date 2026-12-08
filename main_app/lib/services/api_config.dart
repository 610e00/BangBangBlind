import 'package:shared_preferences/shared_preferences.dart';

/// 後端 API 的共用設定。
///
/// 2026-10-29 改版：後端網址改成「可以在 App 的設定頁修改並記住」，
/// 外出測試時電腦 IP 會變（例如連手機熱點），不必再改程式碼重新安裝。
/// 第一次使用或沒設定時，預設 http://localhost:3000（只有電腦瀏覽器測試用得到）。
class ApiConfig {
  static const String _kBaseUrl = 'backend_base_url';
  static const String _kApiKey = 'backend_api_key';

  /// navigation 模組後端（緊急聯絡、導航、決策等）。例：http://192.168.43.100:3000
  static String baseUrl = 'http://localhost:3000';

  /// 雲端後端的存取密碼（後端有設 APP_API_KEY 才需要；本機電腦後端留空）
  static String apiKey = '';

  /// 所有打後端的請求都用這個 headers（自動帶密碼）
  static Map<String, String> headers() => {
        'Content-Type': 'application/json',
        if (apiKey.isNotEmpty) 'x-api-key': apiKey,
      };
  static const String apiPrefix = '/api';

  /// ai-module 後端（語音上傳、AI 語意路由）
  static const String aiModuleBaseUrl = 'http://localhost:3001';

  /// 紅綠燈模組後端（FastAPI）。用 8001，避開避障模組規格保留的 8000
  static const String trafficModuleBaseUrl = 'http://localhost:8001';

  /// App 啟動時讀取使用者設定的後端網址（由 UserSettings.load() 呼叫）
  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final saved = p.getString(_kBaseUrl);
      if (saved != null && saved.isNotEmpty) baseUrl = saved;
      apiKey = p.getString(_kApiKey) ?? '';
    } catch (_) {}
  }

  /// 儲存新的後端網址。回傳 false 表示格式不對。
  static Future<bool> setBaseUrl(String url) async {
    var v = url.trim();
    while (v.endsWith('/')) {
      v = v.substring(0, v.length - 1);
    }
    final uri = Uri.tryParse(v);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) {
      return false;
    }
    baseUrl = v;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_kBaseUrl, v);
    } catch (_) {}
    return true;
  }

  /// 儲存存取密碼（可為空）
  static Future<void> setApiKey(String key) async {
    apiKey = key.trim();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_kApiKey, apiKey);
    } catch (_) {}
  }
}
