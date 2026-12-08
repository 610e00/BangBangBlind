/// direction 只能是這五個值（對應 API_SPEC.md）
enum ObstacleDirection {
  left,
  leftCenter,
  center,
  rightCenter,
  right;

  static ObstacleDirection? fromApiValue(String? value) {
    switch (value) {
      case 'left':
        return ObstacleDirection.left;
      case 'left-center':
        return ObstacleDirection.leftCenter;
      case 'center':
        return ObstacleDirection.center;
      case 'right-center':
        return ObstacleDirection.rightCenter;
      case 'right':
        return ObstacleDirection.right;
      default:
        return null;
    }
  }

  /// 給語音播報用的中文方向描述
  String get spokenLabel {
    switch (this) {
      case ObstacleDirection.left:
        return '左方';
      case ObstacleDirection.leftCenter:
        return '左前方';
      case ObstacleDirection.center:
        return '正前方';
      case ObstacleDirection.rightCenter:
        return '右前方';
      case ObstacleDirection.right:
        return '右方';
    }
  }
}

class ObstacleModel {
  final bool hasObstacle;
  final String? objectType;
  final ObstacleDirection? direction;
  final int? distanceCm;

  const ObstacleModel({
    required this.hasObstacle,
    required this.objectType,
    required this.direction,
    required this.distanceCm,
  });

  factory ObstacleModel.fromJson(Map<String, dynamic> json) {
    return ObstacleModel(
      hasObstacle: json['has_obstacle'] as bool,
      objectType: json['object_type'] as String?,
      direction: ObstacleDirection.fromApiValue(json['direction'] as String?),
      distanceCm: json['distance_cm'] as int?,
    );
  }

  /// 沒有偵測到障礙物的預設狀態，App 剛啟動時使用
  factory ObstacleModel.empty() {
    return const ObstacleModel(
      hasObstacle: false,
      objectType: null,
      direction: null,
      distanceCm: null,
    );
  }

  /// 對應 API_SPEC.md 音效優先級規則的等級判斷
  /// 等級2：distance_cm < 100（急促警示音＋震動）
  /// 等級3：100 <= distance_cm <= 200（語音說出方向和障礙物）
  /// 等級4：distance_cm > 200（短音效就好）
  int get alertLevel {
    if (!hasObstacle || distanceCm == null) return 0;
    if (distanceCm! < 100) return 2;
    if (distanceCm! <= 200) return 3;
    return 4;
  }
}
