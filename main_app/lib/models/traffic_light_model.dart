/// 紅綠燈辨識結果模型。
/// 對應 API_SPEC.md：POST /traffic/detect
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
