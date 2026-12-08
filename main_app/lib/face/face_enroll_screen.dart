import 'dart:math';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../obstacle/obstacle_runner.dart';
import '../services/audio_priority_service.dart';
import '../services/detection_log.dart';
import '../services/frame_source.dart';
import '../theme/app_theme.dart';
import '../widgets/a11y_tap.dart';
import '../widgets/zh.dart';
import 'face_flow.dart';
import 'face_models.dart';
import 'face_service.dart';

/// 新增熟人的拍照流程畫面（v20 新增）。
///
/// 步驟：自動選鏡頭（外接優先）→ 依 [kEnrollSteps] 拍 5 個角度（正面、轉左、轉右、抬頭、低頭）：
///   每張：唸提示 →「三、二、一」→ 自動拍 → 立刻檢查（有臉？一個人？夠大？距離？方向對不對？）
///   不合格就說明原因、重拍同一張（最多 3 次）。第 3 次若只是「方向／距離不夠理想」就先收下
///   （避免門檻沒校準時卡死）；若是「沒臉、多人、臉太小」這種硬性問題則整個取消。
/// 全部拍完才存檔；任何一張存檔失敗就整個取消並刪掉已存的。
/// 畫面上顯示：即時鏡頭畫面、剛剛拍下的那一張、本次的轉向量數值（方便調整門檻）。
class FaceEnrollScreen extends StatefulWidget {
  const FaceEnrollScreen({super.key, required this.label, this.service});

  /// 稱呼（例如「媽媽」）。同時當作姓名與播報用的稱呼。
  final String label;
  final FaceService? service;

  @override
  State<FaceEnrollScreen> createState() => _FaceEnrollScreenState();
}

/// 記住正面照的轉向量，判斷後面的角度是否真的有轉、左右／上下是否相反
class _PoseTracker {
  double? baseYaw;
  double? basePitch;
  double? sideSign;
  double? vertSign;

  String? problem(EnrollStep step, FaceCheckResult c) {
    final r = c.faceRatio;
    if (r != null) {
      if (r > kFaceTooClose) return '太近了，請退後一點';
      if (r < kFaceTooFar) return '太遠了，請靠近一點';
    }
    switch (step.kind) {
      case PoseKind.front:
        final y = c.yaw;
        if (y != null && y.abs() > kFrontYawMax) {
          return '請正面看著鏡頭，不要轉頭';
        }
        return null;
      case PoseKind.side:
        final y = c.yaw;
        if (y == null) return null; // 取不到關鍵點就不檢查
        final d = y - (baseYaw ?? 0);
        if (d.abs() < kYawMinDelta) return '臉轉的角度不夠，請再多轉一點';
        if (sideSign != null && d.sign == sideSign) return '請轉到另一邊';
        return null;
      case PoseKind.vertical:
        final p = c.pitch;
        final b = basePitch;
        if (p == null || b == null) return null;
        final d = p - b;
        if (d.abs() < kPitchMinDelta) return '角度不夠，請再多抬頭或低頭一點';
        if (vertSign != null && d.sign == vertSign) return '請往另一個方向，剛剛已經做過了';
        return null;
    }
  }

  void accept(EnrollStep step, FaceCheckResult c) {
    switch (step.kind) {
      case PoseKind.front:
        baseYaw = c.yaw;
        basePitch = c.pitch;
        break;
      case PoseKind.side:
        if (c.yaw != null && sideSign == null) {
          final s = (c.yaw! - (baseYaw ?? 0)).sign;
          if (s != 0) sideSign = s;
        }
        break;
      case PoseKind.vertical:
        if (c.pitch != null && basePitch != null && vertSign == null) {
          final s = (c.pitch! - basePitch!).sign;
          if (s != 0) vertSign = s;
        }
        break;
    }
  }
}

class _FaceEnrollScreenState extends State<FaceEnrollScreen> {
  late final FaceService _service = widget.service ?? FaceService.create();
  FrameSource? _source;
  bool _cancelled = false;
  bool _busy = true;
  String _status = '正在開啟鏡頭…';
  String _stepText = '';
  String _metrics = '';
  Uint8List? _lastFrame;

  static final DetectionLog _log = DetectionLog.of('face_enroll', [
    '稱呼',
    '步驟',
    '第幾次',
    '左右轉向量',
    '上下向量',
    '臉寬比例',
    '結果',
  ]);

  @override
  void initState() {
    super.initState();
    ObstacleRunner.instance.suspend(); // 新增熟人期間暫停避障播報
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    _cancelled = true;
    ObstacleRunner.instance.resume();
    // v21：離開畫面時立刻停止還沒唸完的語音
    AudioPriorityService().stop();
    _source?.stop();
    _log.flush();
    super.dispose();
  }

  Future<bool> _openCamera() async {
    var src = await FrameSource.auto();
    if (mounted) setState(() => _source = src);
    try {
      await src.start();
    } catch (e) {
      if (src is! PhoneCameraFrameSource) {
        try {
          await src.stop();
        } catch (_) {}
        src = FrameSource.phone();
        if (mounted) setState(() => _source = src);
        try {
          await src.start();
        } catch (e2) {
          await _end(friendlyCameraError(e2), ok: false);
          return false;
        }
      } else {
        await _end(friendlyCameraError(e), ok: false);
        return false;
      }
    }
    if (mounted) setState(() {});
    return true;
  }

  Future<void> _say(String t) async {
    if (_cancelled) return;
    await FaceSpeech.say(t);
  }

  /// 結束：說一句話，然後離開畫面。ok=true 表示新增成功。
  Future<void> _end(String message, {required bool ok}) async {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = message;
    });
    await FaceSpeech.say(message);
    if (mounted && !_cancelled) Navigator.of(context).pop(ok);
  }

  Future<void> _run() async {
    if (!await _openCamera()) return;
    final src = _source!;
    final name = widget.label;
    await FaceSpeech.letScreenReaderFinish(context);
    if (_cancelled) return;
    await _say('接下來要拍$kEnrollPhotoCount張「$name」的照片，'
        '請對方站在鏡頭前，大約一個手臂的距離，我會倒數後自動拍照。');

    final photos = <Uint8List>[];
    final tracker = _PoseTracker();

    for (var i = 0; i < kEnrollSteps.length; i++) {
      if (_cancelled) return;
      final step = kEnrollSteps[i];
      var accepted = false;

      for (var attempt = 1; attempt <= 3 && !accepted; attempt++) {
        if (_cancelled) return;
        if (mounted) {
          setState(() {
            _stepText = '第 ${i + 1}／${kEnrollSteps.length} 張：${step.shortName}'
                '${attempt > 1 ? '（第 $attempt 次）' : ''}';
            _status = step.prompt;
          });
        }
        await _say(step.prompt);
        await _say('三、二、一');
        if (_cancelled) return;

        Uint8List bytes;
        try {
          bytes = await src.captureJpeg();
        } catch (e) {
          _log.add([name, step.shortName, attempt, '', '', '', '拍照失敗：$e']);
          if (attempt == 3) {
            await _end('${friendlyCameraError(e)}，已取消，沒有存任何資料', ok: false);
            return;
          }
          await _say('${friendlyCameraError(e)}，重拍這一張');
          continue;
        }
        if (mounted) setState(() => _lastFrame = bytes);

        final c = await _service.check(bytes);
        if (mounted) {
          setState(() {
            _metrics = '左右轉向量 ${c.yaw?.toStringAsFixed(2) ?? "-"}　'
                '上下 ${c.pitch?.toStringAsFixed(2) ?? "-"}　'
                '臉寬比例 ${c.faceRatio?.toStringAsFixed(2) ?? "-"}';
          });
        }

        String fmt(double? v) => v == null ? '' : v.toStringAsFixed(3);

        if (!c.ok) {
          // 硬性問題：沒臉、多人、臉太小…
          _log.add([name, step.shortName, attempt, fmt(c.yaw), fmt(c.pitch), fmt(c.faceRatio), '不合格：${c.reason}']);
          if (attempt == 3) {
            await _end('${c.reason ?? '這張不能用'}。已取消，沒有存任何資料', ok: false);
            return;
          }
          await _say('${c.reason ?? '這張不能用'}。重拍這一張');
          continue;
        }

        final problem = tracker.problem(step, c);
        if (problem == null) {
          tracker.accept(step, c);
          photos.add(bytes);
          accepted = true;
          _log.add([name, step.shortName, attempt, fmt(c.yaw), fmt(c.pitch), fmt(c.faceRatio), '通過']);
          await _say('第${i + 1}張拍好了');
        } else if (attempt == 3) {
          // 軟性問題（方向／距離）：第 3 次先收下，避免門檻沒校準時卡死
          tracker.accept(step, c);
          photos.add(bytes);
          accepted = true;
          _log.add([name, step.shortName, attempt, fmt(c.yaw), fmt(c.pitch), fmt(c.faceRatio), '勉強收下：$problem']);
          await _say('第${i + 1}張角度還不夠理想，但先收下');
        } else {
          _log.add([name, step.shortName, attempt, fmt(c.yaw), fmt(c.pitch), fmt(c.faceRatio), '重拍：$problem']);
          await _say('$problem。重拍這一張');
        }
      }
    }

    // 全部合格才存檔
    if (mounted) setState(() => _status = '儲存中…');
    final registered = <String>[];
    // 同一位熟人的 5 張照片共用同一個 groupId（整個儲存流程只產生一次）
    final groupId =
        'g${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 32)}';
    try {
      for (final bytes in photos) {
        final r = await _service.register(
          name: name,
          relationship: name,
          imageBytes: bytes,
          groupId: groupId,
        );
        if (!r.ok || r.personId == null) {
          for (final id in registered) {
            await _service.deletePerson(id);
          }
          await _end('新增失敗：${r.reason ?? '儲存出錯'}，已取消，沒有存任何資料', ok: false);
          return;
        }
        registered.add(r.personId!);
      }
    } catch (e) {
      for (final id in registered) {
        try {
          await _service.deletePerson(id);
        } catch (_) {}
      }
      await _end('新增失敗，已取消，沒有存任何資料', ok: false);
      return;
    }
    await _end('已新增$name，共${photos.length}張照片', ok: true);
  }

  @override
  Widget build(BuildContext context) {
    final src = _source;
    return Scaffold(
      appBar: AppBar(
        leading: A11yTap(
          label: '取消新增',
          onTap: () => Navigator.of(context).pop(false),
          child: IconButton(
            iconSize: 36,
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(false),
          ),
        ),
        title: ZhText('新增 ${widget.label}'),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(A11yDimens.spacingM),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_stepText.isNotEmpty)
                  ExcludeSemantics(
                    child: ZhText(
                      _stepText,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                Semantics(
                  attributedLabel: zhLabel(_status),
                  child: ExcludeSemantics(
                    child: ZhText(
                      _status,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                  ),
                ),
                if (_busy) ...[
                  const SizedBox(height: 8),
                  const LinearProgressIndicator(),
                ],
                const SizedBox(height: 8),
                ExcludeSemantics(
                  child: ZhText(
                    '鏡頭畫面',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                AspectRatio(
                  aspectRatio: 4 / 3,
                  child: ExcludeSemantics(
                    child: src == null
                        ? const ColoredBox(color: Colors.black12)
                        : src.buildPreview(),
                  ),
                ),
                if (_lastFrame != null) ...[
                  const SizedBox(height: 8),
                  ExcludeSemantics(
                    child: ZhText(
                      '剛剛拍下的這一張',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  SizedBox(
                    height: 120,
                    child: ExcludeSemantics(
                      child: Image.memory(_lastFrame!, fit: BoxFit.contain),
                    ),
                  ),
                ],
                if (_metrics.isNotEmpty)
                  ExcludeSemantics(
                    child: ZhText(
                      _metrics,
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(color: Colors.black54),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
