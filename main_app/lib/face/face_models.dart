
/// 人臉辨識模組的資料模型（整合負責人新增，2026-10-28）。
/// 對應 API_SPEC.md「人臉辨識模組【現行：手機端離線】」。

/// 一位熟人。特徵向量只留在手機原生層的資料庫。
class FamiliarPersonInfo {
  final String id;
  final String groupId;
  final String name;
  final String relationship;

  const FamiliarPersonInfo({
    required this.id,
    this.groupId = '',
    required this.name,
    required this.relationship,
  });

  /// 播報用稱呼：優先用關係，沒有關係就用姓名。
  String get displayName =>
      relationship.trim().isNotEmpty ? relationship : name;

  factory FamiliarPersonInfo.fromMap(Map<dynamic, dynamic> m) =>
      FamiliarPersonInfo(
        id: m['id'] as String,
        groupId: (m['groupId'] as String?) ?? (m['id'] as String),
        name: m['name'] as String,
        relationship: (m['relationship'] ?? '') as String,
      );
}

/// 辨識一張影像的結果。
class FaceRecognitionResult {
  /// 有沒有偵測到臉
  final bool faceDetected;

  /// 是否辨識為熟人
  final bool recognized;

  /// 單張照片的資料識別碼
  final String? personId;

  /// 同一人物多張照片共用的群組識別碼
  final String? groupId;

  final String? displayName;

  /// 相似度（餘弦相似度，-1～1）；沒偵測到臉時為 null
  final double? confidence;

  const FaceRecognitionResult({
    required this.faceDetected,
    required this.recognized,
    this.personId,
    this.groupId,
    this.displayName,
    this.confidence,
  });

  factory FaceRecognitionResult.fromMap(Map<dynamic, dynamic> m) =>
      FaceRecognitionResult(
        faceDetected: m['faceDetected'] as bool,
        recognized: m['recognized'] as bool,
        personId: m['personId'] as String?,
        groupId: m['groupId'] as String?,
        displayName: m['displayName'] as String?,
        confidence: (m['confidence'] as num?)?.toDouble(),
      );
}

/// 新增熟人的結果。
class FaceRegisterResult {
  final bool ok;

  /// 單張照片的資料識別碼
  final String? personId;

  /// 同一人物多張照片共用的群組識別碼
  final String? groupId;

  /// 失敗原因（可直接唸給使用者聽），成功時為 null
  final String? reason;

  const FaceRegisterResult({
    required this.ok,
    this.personId,
    this.groupId,
    this.reason,
  });

  factory FaceRegisterResult.fromMap(Map<dynamic, dynamic> m) =>
      FaceRegisterResult(
        ok: m['ok'] as bool,
        personId: m['personId'] as String?,
        groupId: m['groupId'] as String?,
        reason: m['reason'] as String?,
      );
}


// ===================== v19 新增 =====================

/// 新增熟人要拍的角度（依序）。
/// 每個角度各存一筆特徵，辨識時取最像的那筆。
enum PoseKind { front, side, vertical }

class EnrollStep {
  final String prompt;
  final String shortName;
  final PoseKind kind;

  const EnrollStep(this.prompt, this.shortName, this.kind);
}

const List<EnrollStep> kEnrollSteps = [
  EnrollStep('第一張，請對方正面看著鏡頭', '正面', PoseKind.front),
  EnrollStep('第二張，請對方把臉慢慢轉向他的左邊', '轉左', PoseKind.side),
  EnrollStep('第三張，請對方把臉轉向他的右邊', '轉右', PoseKind.side),
  EnrollStep('第四張，請對方微微抬頭', '抬頭', PoseKind.vertical),
  EnrollStep('第五張，請對方微微低頭', '低頭', PoseKind.vertical),
];

int get kEnrollPhotoCount => kEnrollSteps.length;

/// ===== 方向／距離檢查的門檻 =====

/// 臉寬占照片寬度的比例
const double kFaceTooClose = 0.60;
const double kFaceTooFar = 0.15;

/// 正面照：左右轉向量必須小於這個值
const double kFrontYawMax = 0.15;

/// 轉左／轉右：左右轉向量至少要差這麼多
const double kYawMinDelta = 0.18;

/// 抬頭／低頭：上下向量至少要差這麼多
const double kPitchMinDelta = 0.10;

/// 「這是誰」最多連拍幾張來確認
const int kRecognizeMaxFrames = 4;

/// 只檢查照片能不能用來註冊，不存檔。
class FaceCheckResult {
  final bool ok;
  final String? reason;

  /// 左右轉向量（正面約 0）
  final double? yaw;

  /// 上下向量
  final double? pitch;

  /// 臉寬占照片寬度比例
  final double? faceRatio;

  const FaceCheckResult({
    required this.ok,
    this.reason,
    this.yaw,
    this.pitch,
    this.faceRatio,
  });
}

/// 同一個人的所有照片，使用 groupId 判斷是否屬於同一人。
class FamiliarGroup {
  final String groupId;
  final String name;
  final String relationship;
  final List<String> ids;

  const FamiliarGroup({
    required this.groupId,
    required this.name,
    required this.relationship,
    required this.ids,
  });

  int get photoCount => ids.length;

  String get displayName =>
      relationship.trim().isNotEmpty ? relationship : name;

  static List<FamiliarGroup> from(List<FamiliarPersonInfo> people) {
    final map = <String, List<FamiliarPersonInfo>>{};

    for (final p in people) {
      // 舊資料沒有 groupId 時，退回使用自己的 id，避免錯誤合併。
      final key = p.groupId.isNotEmpty ? p.groupId : p.id;
      map.putIfAbsent(key, () => []).add(p);
    }

    return map.entries.map((entry) {
      final photos = entry.value;

      return FamiliarGroup(
        groupId: entry.key,
        name: photos.first.name,
        relationship: photos.first.relationship,
        ids: photos.map((e) => e.id).toList(),
      );
    }).toList();
  }
}
