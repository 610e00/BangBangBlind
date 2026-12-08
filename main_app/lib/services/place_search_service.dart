import 'dart:convert';

import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

import 'api_config.dart';

/// 2026-10-28 新增（整合負責人）：開始導航前先問後端「這個地點有沒有疑慮」。
/// 對應後端 POST /navigation/candidates。

class PlaceCandidate {
  final String placeId;
  final String name;
  final String address;
  final String? distanceText;

  /// v21：後端給的距離（公尺），語音選「最近的」「約三百公尺」用
  final double? distanceM;

  const PlaceCandidate({
    required this.placeId,
    required this.name,
    required this.address,
    this.distanceText,
    this.distanceM,
  });

  factory PlaceCandidate.fromJson(Map<String, dynamic> j) => PlaceCandidate(
        placeId: j['place_id'] as String,
        name: j['name'] as String? ?? '',
        address: j['address'] as String? ?? '',
        distanceText: j['distance_text'] as String?,
        distanceM: (j['distance_m'] as num?)?.toDouble(),
      );
}

/// mode: resolved（很明確，candidates[0] 直接導航）／choose（請使用者選）／
/// none（查不到，退回原本用文字導航）
class PlaceSearchResult {
  final String mode;
  final List<PlaceCandidate> candidates;
  const PlaceSearchResult(this.mode, this.candidates);

  static const none = PlaceSearchResult('none', []);
}

class PlaceSearchService {
  final String _endpoint =
      '${ApiConfig.baseUrl}${ApiConfig.apiPrefix}/navigation/candidates';

  /// 失敗（沒網路、後端沒開、沒金鑰）一律回傳 none，讓導航退回原本做法，
  /// 不因為這個「加分功能」壞掉而讓使用者完全無法導航。
  Future<PlaceSearchResult> search(
    String query, {
    required Position position,
    bool specific = false,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse(_endpoint),
            headers: ApiConfig.headers(),
            body: jsonEncode({
              'query': query,
              'latitude': position.latitude,
              'longitude': position.longitude,
              'specific': specific,
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return PlaceSearchResult.none;
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      if (json['status'] != 'success') return PlaceSearchResult.none;
      final data = json['data'] as Map<String, dynamic>;
      final list = (data['candidates'] as List)
          .map((e) => PlaceCandidate.fromJson(e as Map<String, dynamic>))
          .toList();
      return PlaceSearchResult(data['mode'] as String? ?? 'none', list);
    } catch (_) {
      return PlaceSearchResult.none;
    }
  }
}
