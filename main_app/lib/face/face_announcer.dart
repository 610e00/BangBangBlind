import 'dart:typed_data';

import '../services/audio_priority_service.dart';
import 'face_models.dart';
import 'face_service.dart';

/// 把「辨識」和「播報」接起來（整合負責人新增，2026-10-28）。
///
/// 規則：
/// - 語音一律走共用的 [AudioPriorityService]，人臉辨識為**等級5**（最低），
///   所以紅燈、避障等更高等級的播報會自動優先，不會被熟人播報蓋掉。
/// - 同一位熟人 [cooldown]（預設 30 秒，與文件一致）內不重複播報。
///   使用者「主動詢問」（[manual] = true，例如說「這是誰」）不受冷卻限制，
///   因為使用者明確想知道答案。
/// - 避障有危險時（[dangerPresent] = true）自動觸發的辨識不播報；
///   主動詢問仍會回答（等級5本來就會被更高等級中斷）。
class FaceAnnouncer {
  FaceAnnouncer({
    FaceService? service,
    this.cooldown = const Duration(seconds: 30),
  }) : service = service ?? FaceService.create();

  final FaceService service;
  final Duration cooldown;

  /// 避障模組偵測到危險時設為 true。
  bool dangerPresent = false;

  final Map<String, DateTime> _lastAnnounced = {};

  /// 辨識一張影像並依規則播報，回傳辨識結果。
  Future<FaceRecognitionResult> recognizeAndAnnounce(
    Uint8List imageBytes, {
    bool manual = false,
  }) async {
    final result = await service.recognize(imageBytes);

    if (!manual && dangerPresent) return result;

    String? text;
    if (!result.faceDetected) {
      if (manual) text = '沒有看到人臉';
    } else if (result.recognized && result.displayName != null) {
      final id = result.personId ?? result.displayName!;
      final now = DateTime.now();
      final last = _lastAnnounced[id];
      if (manual || last == null || now.difference(last) >= cooldown) {
        _lastAnnounced[id] = now;
        text = '這是${result.displayName}';
      }
    } else {
      if (manual) text = '不認識這個人';
    }

    if (text != null) {
      await AudioPriorityService().speak(text, priority: 5);
    }
    return result;
  }

  /// 清除冷卻紀錄（例如刪除熟人或重新開始時）。
  void resetCooldown() => _lastAnnounced.clear();
}
