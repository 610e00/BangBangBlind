/// 人臉辨識模組（POST /face/recognize）
class FaceRecognitionModel {
  final bool faceDetected;
  final String? personName;
  final double? confidence;

  const FaceRecognitionModel({
    required this.faceDetected,
    required this.personName,
    required this.confidence,
  });

  factory FaceRecognitionModel.fromJson(Map<String, dynamic> json) {
    return FaceRecognitionModel(
      faceDetected: json['face_detected'] as bool,
      personName: json['person_name'] as String?,
      confidence: (json['confidence'] as num?)?.toDouble(),
    );
  }
}

/// 紅綠燈模組（POST /traffic/detect）
/// light_color 只能是 red / green
class TrafficLightModel {
  final bool lightDetected;
  final String? lightColor;
  final int? secondsRemaining;
  final bool isSafeToCross;

  const TrafficLightModel({
    required this.lightDetected,
    required this.lightColor,
    required this.secondsRemaining,
    required this.isSafeToCross,
  });

  factory TrafficLightModel.fromJson(Map<String, dynamic> json) {
    return TrafficLightModel(
      lightDetected: json['light_detected'] as bool,
      lightColor: json['light_color'] as String?,
      secondsRemaining: json['seconds_remaining'] as int?,
      isSafeToCross: json['is_safe_to_cross'] as bool,
    );
  }
}

/// 導航模組（POST /navigation/start）
///
/// 2026-10-03 新增（整合負責人）：eta、destinationName 這幾個欄位是在原本
/// API_SPEC.md 規格之外加的，只有「剛開始導航那一次」後端才會帶值，
/// 之後每次回報最新位置都會是 null，畫面/語音只要在收到非 null 時播報一次即可。
class NavigationModel {
  final String instruction;
  final int distanceToNextCm;
  final bool arrived;

  /// 預計到達時間（秒），例如 900 代表約 15 分鐘。只有開始導航那一次會有值。
  final int? etaSeconds;

  /// 預計到達時間的中文顯示文字，例如「15 分鐘」。只有開始導航那一次會有值。
  final String? etaText;

  /// 實際導航去的地點名稱（例如使用者輸入「7-11」，這裡會是離目前位置
  /// 最近那家分店的真實店名，例如「7-ELEVEN 興隆門市」）。
  /// 查不到對應地點（例如使用者輸入的本來就是完整地址）時為 null。
  final String? destinationName;

  /// 對應上面 destinationName 的地址，查不到時為 null。
  final String? destinationAddress;

  /// 全程距離的中文文字（Google 提供，例如「1.2 公里」）。只有開始導航那一次有值。
  final String? distanceText;

  /// 這一段路的終點座標（後端新增欄位，起步校正用）。已抵達時為 null。
  final double? nextLat;
  final double? nextLng;

  /// 起步校正的提醒（由 App 端算出，不是後端給的）。沒有需要提醒時為 null。
  final String? guidance;

  const NavigationModel({
    required this.instruction,
    required this.distanceToNextCm,
    required this.arrived,
    this.etaSeconds,
    this.etaText,
    this.destinationName,
    this.destinationAddress,
    this.distanceText,
    this.nextLat,
    this.nextLng,
    this.guidance,
  });

  /// 附上起步校正提醒的副本。
  NavigationModel withGuidance(String? text) => NavigationModel(
        instruction: instruction,
        distanceToNextCm: distanceToNextCm,
        arrived: arrived,
        etaSeconds: etaSeconds,
        etaText: etaText,
        destinationName: destinationName,
        destinationAddress: destinationAddress,
        distanceText: distanceText,
        nextLat: nextLat,
        nextLng: nextLng,
        guidance: text,
      );

  factory NavigationModel.fromJson(Map<String, dynamic> json) {
    return NavigationModel(
      instruction: json['instruction'] as String,
      distanceToNextCm: json['distance_to_next_cm'] as int,
      arrived: json['arrived'] as bool,
      etaSeconds: json['eta_seconds'] as int?,
      etaText: json['eta_text'] as String?,
      destinationName: json['destination_name'] as String?,
      destinationAddress: json['destination_address'] as String?,
      distanceText: json['distance_text'] as String?,
      nextLat: (json['next_lat'] as num?)?.toDouble(),
      nextLng: (json['next_lng'] as num?)?.toDouble(),
    );
  }
}

/// 緊急聯絡模組（POST /emergency/trigger）
class EmergencyModel {
  final bool smsSent;
  /// 取不到定位時為 null（求助仍會送出，通知裡寫「位置未知」）
  final double? locationLat;
  final double? locationLng;
  final String contactName;

  /// 2026-10-29：逐人結果。成功通知到的、沒能通知到的聯絡人姓名
  final List<String> notifiedNames;
  final List<String> failedNames;

  /// 語音點名的結果：null＝沒指定對象；true＝找到了；false＝說了名字但找不到（已改通知全部）
  final bool? targetMatched;

  const EmergencyModel({
    this.targetMatched,
    required this.smsSent,
    this.notifiedNames = const [],
    this.failedNames = const [],
    this.locationLat,
    this.locationLng,
    required this.contactName,
  });

  factory EmergencyModel.fromJson(Map<String, dynamic> json) {
    return EmergencyModel(
      smsSent: json['sms_sent'] as bool,
      locationLat: (json['location_lat'] as num?)?.toDouble(),
      locationLng: (json['location_lng'] as num?)?.toDouble(),
      contactName: (json['contact_name'] as String?) ?? '',
      targetMatched: json['target_matched'] as bool?,
      notifiedNames: ((json['notified_names'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      failedNames: ((json['failed_names'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
    );
  }

  /// 念給使用者聽／顯示的結果句子。通知沒送出時要老實說。
  String get summary {
    if (!smsSent) {
      return '求助已記錄，但通知沒有送出，請改用其他方式求助';
    }
    final ok = notifiedNames.isEmpty ? '緊急聯絡人' : notifiedNames.join('、');
    final fail = failedNames.isEmpty ? '' : '。沒能通知${failedNames.join('、')}';
    return '求助已發送給$ok$fail';
  }
}
