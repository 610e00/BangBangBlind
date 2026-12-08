import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../obstacle/obstacle_runner.dart';
import '../services/detection_log.dart';
import '../services/frame_source.dart';
import '../theme/app_theme.dart';
import '../widgets/a11y_tap.dart';
import '../widgets/zh.dart';
import 'traffic_engine.dart';

/// 行人號誌離線辨識測試頁(開發用,階段 1)。
/// 只顯示辨識結果與耗時、寫入紀錄檔,不播報、不給通行建議。
/// 進入時暫停避障(避免搶 CPU、也避免兩邊同時講話),離開時恢復。
class TrafficDebugScreen extends StatefulWidget {
  const TrafficDebugScreen({super.key});

  @override
  State<TrafficDebugScreen> createState() => _TrafficDebugScreenState();
}

class _TrafficDebugScreenState extends State<TrafficDebugScreen> {
  static final DetectionLog _log = DetectionLog.of('traffic', [
    '燈號',
    '紅信心',
    '綠信心',
    '號誌數',
    '秒數',
    '數字',
    'CNN最低信心',
    '畫面大小',
    '倒數框大小',
    '解碼ms',
    'YOLO ms',
    '切數字ms',
    'CNN ms',
    '總ms',
    '錯誤',
  ]);

  FrameSource? _source;
  Timer? _timer;
  bool _busy = false;
  bool _disposed = false;
  String _status = '準備中…';
  int _count = 0;
  TrafficFrameResult? _last;
  Uint8List? _lastFrame;

  @override
  void initState() {
    super.initState();
    ObstacleRunner.instance.suspend();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    try {
      setState(() => _status = '載入號誌模型…');
      await TrafficEngine.instance.load();
      final src = await FrameSource.auto();
      await src.start();
      if (_disposed) {
        await src.stop();
        return;
      }
      _source = src;
      setState(() => _status = '辨識中（鏡頭：${src.label}）');
      _timer = Timer.periodic(const Duration(milliseconds: 1500), (_) => _tick());
    } catch (e) {
      if (mounted) setState(() => _status = '啟動失敗：$e');
    }
  }

  Future<void> _tick() async {
    final src = _source;
    if (_busy || _disposed || src == null) return;
    _busy = true;
    try {
      final jpeg = await src.captureJpeg();
      final r = await TrafficEngine.instance.analyze(jpeg);
      debugPrint(r.toLogLine());
      _log.add([
        r.lightText,
        r.redConf.toStringAsFixed(2),
        r.greenConf.toStringAsFixed(2),
        r.signalCount,
        r.seconds ?? '',
        r.digits,
        r.minDigitConf?.toStringAsFixed(2) ?? '',
        '${r.frameW}x${r.frameH}',
        r.roiW == null ? '' : '${r.roiW}x${r.roiH}',
        r.decodeMs,
        r.yoloMs,
        r.segmentMs,
        r.cnnMs,
        r.totalMs,
        r.error,
      ]);
      if (_disposed || !mounted) return;
      setState(() {
        _count++;
        _last = r;
        _lastFrame = jpeg;
      });
    } catch (e) {
      if (mounted && !_disposed) setState(() => _status = '拍照失敗：$e');
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _source?.stop();
    _log.flush();
    TrafficEngine.instance.dispose(); // 離開時釋放號誌模型(省記憶體)
    ObstacleRunner.instance.resume();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = _last;
    return Scaffold(
      appBar: AppBar(
          leading: const ZhBackButton(), title: const ZhText('號誌辨識測試')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(A11yDimens.spacingM),
          children: [
            ZhText(_status),
            ZhText('已處理 $_count 張（紀錄檔類型：traffic）'),
            const SizedBox(height: A11yDimens.spacingM),
            if (_lastFrame != null)
              SizedBox(
                height: 200,
                child: Image.memory(_lastFrame!, fit: BoxFit.contain),
              ),
            if (r != null) ...[
              const SizedBox(height: A11yDimens.spacingM),
              ZhText('燈號：${r.lightText}（紅 ${r.redConf.toStringAsFixed(2)}／'
                  '綠 ${r.greenConf.toStringAsFixed(2)}，共 ${r.signalCount} 個號誌）'),
              ZhText('秒數：${r.seconds ?? '--'}　數字：${r.digits}　'
                  'CNN最低信心：${r.minDigitConf?.toStringAsFixed(2) ?? '--'}'),
              ZhText('畫面 ${r.frameW}x${r.frameH}　倒數框 '
                  '${r.roiW == null ? '--' : '${r.roiW}x${r.roiH}'}　分割：${r.strategy}'),
              ZhText('耗時 ms：解碼 ${r.decodeMs}／YOLO ${r.yoloMs}／'
                  '切數字 ${r.segmentMs}／CNN ${r.cnnMs}／總共 ${r.totalMs}'),
              if (r.error.isNotEmpty)
                ZhText('錯誤：${r.error}',
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              if (r.roiPng != null) ...[
                const SizedBox(height: A11yDimens.spacingM),
                SizedBox(
                    height: 90,
                    child: Image.memory(r.roiPng!, fit: BoxFit.contain)),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
