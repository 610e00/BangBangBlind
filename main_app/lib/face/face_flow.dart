
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../services/audio_priority_service.dart';
import '../services/detection_log.dart';
import '../services/frame_source.dart';
import '../services/user_settings.dart';
import 'face_models.dart';
import 'face_service.dart';

/// 人臉辨識的流程邏輯。
/// 畫面檔只管顯示與按鈕，「什麼時候算認出來」都集中在這裡。

/// 開著 TalkBack 進入畫面後，我們的語音要等多久。
const Duration kScreenReaderWait = Duration(milliseconds: 4500);

/// 說一句話，並且估算等待它說完的時間。
class FaceSpeech {
  static Future<void> letScreenReaderFinish(BuildContext context) async {
    try {
      if (MediaQuery.of(context).accessibleNavigation) {
        await Future<void>.delayed(kScreenReaderWait);
      }
    } catch (_) {}
  }

  static Future<void> say(String text, {int priority = 3}) async {
    if (text.isEmpty) return;

    await AudioPriorityService().speak(text, priority: priority);

    final rate = UserSettings.instance.speechRate.clamp(0.2, 1.0);
    final ms = (600 + text.length * 260 * (0.5 / rate)).round();

    await Future<void>.delayed(
      Duration(milliseconds: ms.clamp(700, 9000)),
    );
  }
}

enum FaceOutcome {
  /// 兩張以上認成同一個人
  recognized,

  /// 只有一張認出來
  maybe,

  /// 有看到臉，但不是任何一位熟人
  unknown,

  /// 結果互相矛盾，或只看到一次陌生臉
  uncertain,

  /// 沒有看到臉
  noFace,

  /// 鏡頭或辨識出錯
  error,
}

class FaceFlowResult {
  final FaceOutcome outcome;
  final String? name;
  final double? similarity;
  final String? errorMessage;

  const FaceFlowResult(
    this.outcome, {
    this.name,
    this.similarity,
    this.errorMessage,
  });

  String get spokenText {
    switch (outcome) {
      case FaceOutcome.recognized:
        return '這是$name';
      case FaceOutcome.maybe:
        return '可能是$name，不太確定，請再試一次';
      case FaceOutcome.unknown:
        return '不認識這個人';
      case FaceOutcome.uncertain:
        return '沒有辦法確定，請再試一次';
      case FaceOutcome.noFace:
        return '沒有看到人臉，請靠近一點，對準臉';
      case FaceOutcome.error:
        return errorMessage ?? '辨識失敗，請再試一次';
    }
  }
}

/// 「這是誰」的辨識邏輯。
///
/// 連拍最多 kRecognizeMaxFrames 張。
/// 任兩張認成同一個 groupId，才直接說出名字。
class FaceRecognitionFlow {
  FaceRecognitionFlow({FaceService? service})
      : service = service ?? FaceService.create();

  final FaceService service;

  /// 取得人物群組識別碼。
  ///
  /// 舊資料或舊版本結果沒有 groupId 時，
  /// 暫時退回 personId，避免不同人物被錯誤合併。
  String? _getGroupKey(FaceRecognitionResult result) {
    if (result.groupId != null && result.groupId!.trim().isNotEmpty) {
      return result.groupId!.trim();
    }

    if (result.personId != null && result.personId!.trim().isNotEmpty) {
      return result.personId!.trim();
    }

    return null;
  }

  /// 紀錄檔（手機裡的 CSV）。
  static final DetectionLog log = DetectionLog.of('face', [
    '流程',
    '第幾張',
    '偵測到臉',
    '辨識為',
    '相似度',
    '最終判斷',
  ]);

  Future<FaceFlowResult> run(
    FrameSource source, {
    void Function(Uint8List frame)? onFrame,
  }) async {
    final recs = <FaceRecognitionResult>[];

    int faces = 0;
    int unknown = 0;
    String? lastError;

    for (var i = 1; i <= kRecognizeMaxFrames; i++) {
      try {
        final Uint8List bytes = await source.captureJpeg();

        onFrame?.call(bytes);

        final r = await service.recognize(bytes);

        log.add([
          '辨識',
          i,
          r.faceDetected ? '是' : '否',
          r.recognized
              ? (r.displayName ?? '')
              : (r.faceDetected ? '不認識' : ''),
          r.confidence == null
              ? ''
              : r.confidence!.toStringAsFixed(3),
          '',
        ]);

        if (r.faceDetected) {
          faces++;

          if (r.recognized && _getGroupKey(r) != null) {
            recs.add(r);
          } else {
            unknown++;
          }
        }
      } catch (e) {
        lastError = friendlyCameraError(e);

        log.add([
          '辨識',
          i,
          '',
          '',
          '',
          '錯誤：$e',
        ]);

        break;
      }

      // 同一個 groupId 累積兩票，就可以提早結束。
      final counts = <String, int>{};

      for (final r in recs) {
        final key = _getGroupKey(r);

        if (key != null) {
          counts[key] = (counts[key] ?? 0) + 1;
        }
      }

      if (counts.values.any((count) => count >= 2)) {
        break;
      }

      await Future<void>.delayed(
        const Duration(milliseconds: 350),
      );
    }

    final result = _decide(
      recs,
      faces,
      unknown,
      lastError,
    );

    log.add([
      '辨識',
      '',
      '',
      result.name ?? '',
      result.similarity?.toStringAsFixed(3) ?? '',
      result.outcome.name,
    ]);

    unawaited(log.flush());

    return result;
  }

  FaceFlowResult _decide(
    List<FaceRecognitionResult> recs,
    int faces,
    int unknown,
    String? lastError,
  ) {
    if (lastError != null && faces == 0) {
      return FaceFlowResult(
        FaceOutcome.error,
        errorMessage: lastError,
      );
    }

    if (recs.isNotEmpty) {
      // 改用 groupId 分組，不再使用 personId 計票。
      final byGroup = <String, List<FaceRecognitionResult>>{};

      for (final r in recs) {
        final key = _getGroupKey(r);

        if (key == null) continue;

        byGroup.putIfAbsent(key, () => []).add(r);
      }

      // 同一個人物群組被辨識兩次以上。
      for (final list in byGroup.values) {
        if (list.length >= 2) {
          final best = list.reduce(
            (a, b) =>
                (a.confidence ?? 0) >= (b.confidence ?? 0) ? a : b,
          );

          return FaceFlowResult(
            FaceOutcome.recognized,
            name: best.displayName,
            similarity: best.confidence,
          );
        }
      }

      // 不同人物群組各被認出一次，代表結果互相矛盾。
      if (byGroup.length > 1) {
        return const FaceFlowResult(FaceOutcome.uncertain);
      }

      // 只有一張認出來。
      final only = recs.first;

      return FaceFlowResult(
        FaceOutcome.maybe,
        name: only.displayName,
        similarity: only.confidence,
      );
    }

    if (unknown >= 2) {
      return const FaceFlowResult(FaceOutcome.unknown);
    }

    if (unknown == 1) {
      return const FaceFlowResult(FaceOutcome.uncertain);
    }

    return const FaceFlowResult(FaceOutcome.noFace);
  }
}
