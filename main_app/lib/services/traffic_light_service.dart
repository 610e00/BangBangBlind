import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import '../models/traffic_light_model.dart';
import 'api_config.dart';

/// 紅綠燈辨識服務層。
/// 對應 API_SPEC.md：POST /traffic/detect（見 python_backend/traffic/app.py）
///
/// 用 XFile + bytes（而非 dart:io File）是為了同時支援 Web 和手機平台，
/// 因為 flutter run -d chrome 測試時沒有真正的檔案系統路徑可用。
class TrafficLightService {
  Future<TrafficLightModel> detect(XFile imageFile) async {
    final uri = Uri.parse('${ApiConfig.trafficModuleBaseUrl}/traffic/detect');
    final request = http.MultipartRequest('POST', uri);

    final bytes = await imageFile.readAsBytes();
    request.files.add(
      http.MultipartFile.fromBytes(
        'image',
        bytes,
        filename: imageFile.name,
      ),
    );

    final streamedResponse = await request.send();
    final response = await http.Response.fromStream(streamedResponse);

    final json = jsonDecode(response.body) as Map<String, dynamic>;

    if (json['status'] != 'success') {
      throw Exception(json['message'] ?? '紅綠燈辨識失敗');
    }

    return TrafficLightModel.fromJson(json['data'] as Map<String, dynamic>);
  }
}
