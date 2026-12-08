
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'face_models.dart';

/// 人臉辨識服務介面。
///
/// 真正的辨識在手機原生層：
/// MediaPipe 偵測＋MobileFaceNet 比對＋本機 SQLite。
///
/// Flutter 負責傳送 JPEG 影像及接收辨識結果。
///
/// 特徵向量只儲存在手機原生層，不會上傳。
abstract class FaceService {
  Future<FaceRecognitionResult> recognize(Uint8List imageBytes);

  /// 檢查照片能不能註冊，不存檔。
  Future<FaceCheckResult> check(Uint8List imageBytes);

  /// 新增熟人。
  ///
  /// groupId：
  /// 同一個人物的多張照片必須傳入相同 groupId。
  /// 不同人物必須使用不同 groupId。
  Future<FaceRegisterResult> register({
    required String name,
    required String relationship,
    required Uint8List imageBytes,
    String? groupId,
  });

  Future<List<FamiliarPersonInfo>> listPeople();

  Future<bool> updatePerson({
    required String id,
    required String name,
    required String relationship,
  });

  Future<bool> deletePerson(String id);

  /// 讀取某筆熟人當初拍攝的照片。
  Future<Uint8List?> getPhoto(String id);

  /// 依平台挑選實作。
  factory FaceService.create() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return NativeFaceService();
    }
    return MockFaceService();
  }
}

/// Android 原生實作。
class NativeFaceService implements FaceService {
  static const _channel = MethodChannel('bangblind/face');

  @override
  Future<FaceRecognitionResult> recognize(Uint8List imageBytes) async {
    final r = await _channel.invokeMethod<Map>('recognize', {
      'image': imageBytes,
    });

    if (r == null) {
      throw PlatformException(
        code: 'EMPTY_RECOGNITION_RESULT',
        message: '原生人臉辨識沒有回傳結果',
      );
    }

    return FaceRecognitionResult.fromMap(r);
  }

  @override
  Future<FaceCheckResult> check(Uint8List imageBytes) async {
    final r = await _channel.invokeMethod<Map>('check', {
      'image': imageBytes,
    });

    if (r == null) {
      throw PlatformException(
        code: 'EMPTY_CHECK_RESULT',
        message: '原生照片檢查沒有回傳結果',
      );
    }

    return FaceCheckResult(
      ok: r['ok'] as bool,
      reason: r['reason'] as String?,
      yaw: (r['yaw'] as num?)?.toDouble(),
      pitch: (r['pitch'] as num?)?.toDouble(),
      faceRatio: (r['faceRatio'] as num?)?.toDouble(),
    );
  }

  @override
  Future<FaceRegisterResult> register({
    required String name,
    required String relationship,
    required Uint8List imageBytes,
    String? groupId,
  }) async {
    final r = await _channel.invokeMethod<Map>('register', {
      'name': name,
      'relationship': relationship,
      'groupId': groupId,
      'image': imageBytes,
    });

    if (r == null) {
      throw PlatformException(
        code: 'EMPTY_REGISTER_RESULT',
        message: '原生熟人註冊沒有回傳結果',
      );
    }

    return FaceRegisterResult.fromMap(r);
  }

  @override
  Future<List<FamiliarPersonInfo>> listPeople() async {
    final r = await _channel.invokeMethod<List>('listPeople');

    return (r ?? const [])
        .map((e) => FamiliarPersonInfo.fromMap(e as Map))
        .toList();
  }

  @override
  Future<bool> updatePerson({
    required String id,
    required String name,
    required String relationship,
  }) async {
    final r = await _channel.invokeMethod<bool>('updatePerson', {
      'id': id,
      'name': name,
      'relationship': relationship,
    });

    return r ?? false;
  }

  @override
  Future<bool> deletePerson(String id) async {
    final r = await _channel.invokeMethod<bool>('deletePerson', {
      'id': id,
    });

    return r ?? false;
  }

  @override
  Future<Uint8List?> getPhoto(String id) async {
    return await _channel.invokeMethod<Uint8List>(
      'getPhoto',
      {'id': id},
    );
  }
}

/// 假實作：Chrome／非 Android 開發測試使用。
class MockFaceService implements FaceService {
  final List<FamiliarPersonInfo> _people = [];

  int _seq = 0;

  @override
  Future<FaceRecognitionResult> recognize(
    Uint8List imageBytes,
  ) async {
    await Future<void>.delayed(
      const Duration(milliseconds: 300),
    );

    if (_people.isEmpty) {
      return const FaceRecognitionResult(
        faceDetected: true,
        recognized: false,
        confidence: 0.31,
      );
    }

    final p = _people.first;

    return FaceRecognitionResult(
      faceDetected: true,
      recognized: true,
      personId: p.id,
      groupId: p.groupId,
      displayName: p.displayName,
      confidence: 0.92,
    );
  }

  @override
  Future<FaceCheckResult> check(
    Uint8List imageBytes,
  ) async {
    return const FaceCheckResult(ok: true);
  }

  @override
  Future<FaceRegisterResult> register({
    required String name,
    required String relationship,
    required Uint8List imageBytes,
    String? groupId,
  }) async {
    final id = 'mock_${_seq++}';

    // 沒有傳入 groupId 時，這筆照片獨立成一個群組。
    // 同一人物的多張照片，呼叫端必須傳入相同 groupId。
    final resolvedGroupId =
        groupId?.trim().isNotEmpty == true ? groupId!.trim() : id;

    _people.add(
      FamiliarPersonInfo(
        id: id,
        groupId: resolvedGroupId,
        name: name,
        relationship: relationship,
      ),
    );

    return FaceRegisterResult(
      ok: true,
      personId: id,
      groupId: resolvedGroupId,
    );
  }

  @override
  Future<List<FamiliarPersonInfo>> listPeople() async {
    return List.of(_people);
  }

  @override
  Future<bool> updatePerson({
    required String id,
    required String name,
    required String relationship,
  }) async {
    final i = _people.indexWhere((p) => p.id == id);

    if (i < 0) return false;

    final oldPerson = _people[i];

    _people[i] = FamiliarPersonInfo(
      id: id,
      groupId: oldPerson.groupId,
      name: name,
      relationship: relationship,
    );

    return true;
  }

  @override
  Future<Uint8List?> getPhoto(String id) async {
    return null;
  }

  @override
  Future<bool> deletePerson(String id) async {
    final before = _people.length;

    _people.removeWhere((p) => p.id == id);

    return _people.length < before;
  }
}
