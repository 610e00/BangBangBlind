import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(
    debugShowCheckedModeBanner: false,
    home: YoloV7TestPage(),
  ));
}

class YoloV7TestPage extends StatefulWidget {
  const YoloV7TestPage({super.key});

  @override
  State<YoloV7TestPage> createState() => _YoloV7TestPageState();
}

class _YoloV7TestPageState extends State<YoloV7TestPage> {
  final YOLO _yolo = YOLO(
    modelPath: 'assets/models/yolo_v7_640_fp32.tflite',
    task: YOLOTask.detect,
    useGpu: false,
  );

  String _status = '正在載入 YOLO v7...';
  String _details = '';

  @override
  void initState() {
    super.initState();
    _test();
  }

  Future<void> _test() async {
    try {
      final loaded = await _yolo.loadModel();
      if (!loaded) {
        throw StateError('YOLO v7 loadModel 回傳 false');
      }

      if (!mounted) return;
      setState(() => _status = '模型載入成功，開始推論...');

      final image = img.Image(width: 640, height: 640);
      img.fill(image, color: img.ColorRgb8(0, 0, 0));

      final bytes = Uint8List.fromList(
        img.encodeJpg(image, quality: 95),
      );

      final watch = Stopwatch()..start();

      final result = await _yolo.predict(
        bytes,
        confidenceThreshold: 0.10,
        iouThreshold: 0.50,
      );

      watch.stop();

      final detections = result['detections'];
      if (detections is! List) {
        throw StateError(
          '偵測結果格式錯誤：${result.keys.toList()}',
        );
      }

      final summary = StringBuffer()
        ..writeln('模型：YOLO v7 640 FP32')
        ..writeln('執行位置：Android LiteRT / YOLO Plugin')
        ..writeln('推論耗時：${watch.elapsedMilliseconds} ms')
        ..writeln('偵測數量：${detections.length}')
        ..writeln('回傳欄位：${result.keys.toList()}')
        ..writeln('偵測結果：$detections');

      debugPrint('YOLO V7 ANDROID PASS');
      debugPrint(summary.toString());

      if (!mounted) return;
      setState(() {
        _status = 'YOLO v7 Android 推論成功';
        _details = summary.toString();
      });
    } catch (e, stack) {
      debugPrint('YOLO V7 ANDROID ERROR: $e');
      debugPrintStack(stackTrace: stack);

      if (!mounted) return;
      setState(() {
        _status = 'YOLO v7 測試失敗';
        _details = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('YOLO v7 Android 離線測試'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: ListView(
          children: [
            Text(
              _status,
              style: const TextStyle(fontSize: 22),
            ),
            const SizedBox(height: 20),
            SelectableText(_details),
            const SizedBox(height: 24),
            const Text(
              '此測試只驗證模型執行，不代表實際號誌辨識準確或安全通行。',
            ),
          ],
        ),
      ),
    );
  }
}
