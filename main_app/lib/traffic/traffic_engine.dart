import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import 'countdown_fp16_service.dart';
import 'countdown_segmenter_service.dart';

/// 單張照片的辨識結果(只描述「看到什麼」,不做通行判斷、不播報)。
class TrafficFrameResult {
  final bool red; // 看到紅燈
  final bool green; // 看到綠燈候選
  final double redConf;
  final double greenConf;
  final int signalCount; // 看到幾個行人號誌(紅+綠框數)
  final int? seconds; // 倒數秒數(沒讀到 = null)
  final String digits;
  final double? minDigitConf; // 各數字信心中最低的
  final String strategy;
  final int frameW;
  final int frameH;
  final int? roiW;
  final int? roiH;
  final Uint8List? roiPng;
  final String error; // 空字串 = 沒錯誤
  // 各步驟耗時(毫秒)
  final int decodeMs;
  final int yoloMs;
  final int segmentMs;
  final int cnnMs;
  final int totalMs;

  const TrafficFrameResult({
    required this.red,
    required this.green,
    required this.redConf,
    required this.greenConf,
    required this.signalCount,
    required this.seconds,
    required this.digits,
    required this.minDigitConf,
    required this.strategy,
    required this.frameW,
    required this.frameH,
    required this.roiW,
    required this.roiH,
    required this.roiPng,
    required this.error,
    required this.decodeMs,
    required this.yoloMs,
    required this.segmentMs,
    required this.cnnMs,
    required this.totalMs,
  });

  String get lightText => red && green
      ? '紅綠衝突'
      : red
          ? '紅燈'
          : green
              ? '綠燈候選'
              : '沒看到號誌';

  String toLogLine() =>
      'TRAFFIC light=$lightText redConf=${redConf.toStringAsFixed(2)} '
      'greenConf=${greenConf.toStringAsFixed(2)} signals=$signalCount '
      'sec=${seconds ?? "--"} digits=$digits '
      'cnnMin=${minDigitConf?.toStringAsFixed(2) ?? "--"} '
      'frame=${frameW}x$frameH roi=${roiW ?? "--"}x${roiH ?? "--"} '
      'ms(decode/yolo/seg/cnn/total)=$decodeMs/$yoloMs/$segmentMs/$cnnMs/$totalMs'
      '${error.isEmpty ? "" : " ERR=$error"}';
}

/// 行人號誌離線辨識(階段 1:只做辨識)。
/// 流程跟組員離線分支一致:YOLO v6(1280)→ 切出倒數框 → OpenCV 切數字 → CNN(FP16)。
/// 模型都在手機上跑,不連網。
class TrafficEngine {
  TrafficEngine._();
  static final TrafficEngine instance = TrafficEngine._();

  // 門檻值沿用組員離線分支(之後依實測再調)
  static const double yoloConf = 0.10;
  static const double yoloIou = 0.50;
  static const double redMin = 0.25;
  static const double greenMin = 0.15;
  static const double countdownMin = 0.25;

  YOLO? _yolo;
  bool _loading = false;

  bool get loaded => _yolo != null;

  Future<void> load() async {
    if (_yolo != null || _loading) return;
    _loading = true;
    try {
      final y = YOLO(
        modelPath: 'assets/models/traffic_yolov8n_v6_1280.tflite',
        task: YOLOTask.detect,
        useGpu: false, // 組員離線分支用 CPU
      );
      final ok = await y.loadModel();
      if (!ok) throw StateError('號誌模型載入失敗');
      _yolo = y;
    } finally {
      _loading = false;
    }
  }

  Future<void> dispose() async {
    final y = _yolo;
    _yolo = null;
    try {
      await y?.dispose();
    } catch (e) {
      debugPrint('號誌模型釋放失敗：$e');
    }
  }

  /// 辨識一張 JPEG。任何錯誤都放進 result.error,不丟例外。
  Future<TrafficFrameResult> analyze(Uint8List jpeg) async {
    final total = Stopwatch()..start();
    final sw = Stopwatch()..start();
    int decodeMs = 0, yoloMs = 0, segmentMs = 0, cnnMs = 0;
    int fw = 0, fh = 0;
    bool red = false, green = false;
    double redConf = 0, greenConf = 0;
    int signals = 0;
    int? seconds, roiW, roiH;
    String digits = '--', strategy = '--', error = '';
    double? minConf;
    Uint8List? roiPng;

    try {
      final y = _yolo;
      if (y == null) throw StateError('號誌模型尚未載入');

      // 1) 解碼並轉正(手機鏡頭的照片可能帶旋轉資訊)
      final original = img.decodeImage(jpeg);
      if (original == null) throw StateError('JPEG 解碼失敗');
      final decoded = img.bakeOrientation(original);
      fw = decoded.width;
      fh = decoded.height;
      final normalized = Uint8List.fromList(img.encodeJpg(decoded, quality: 95));
      decodeMs = sw.elapsedMilliseconds;

      // 2) YOLO
      sw.reset();
      final resp = await y.predict(
        normalized,
        confidenceThreshold: yoloConf,
        iouThreshold: yoloIou,
      );
      yoloMs = sw.elapsedMilliseconds;
      final raw = resp['detections'];
      if (raw is! List) throw StateError('YOLO 輸出格式不符');
      final dets = raw
          .map((v) => YOLOResult.fromMap(v as Map<dynamic, dynamic>))
          .toList();

      for (final d in dets) {
        if (d.className == 'pedestrian_red' && d.confidence >= redMin) {
          red = true;
          signals++;
          redConf = math.max(redConf, d.confidence);
        } else if (d.className == 'pedestrian_green' &&
            d.confidence >= greenMin) {
          green = true;
          signals++;
          greenConf = math.max(greenConf, d.confidence);
        }
      }

      // 3) 倒數框 → 切數字 → CNN(紅燈時不讀倒數,跟組員流程一致)
      final countdowns = dets
          .where((d) =>
              d.className == 'countdown_timer' && d.confidence >= countdownMin)
          .toList()
        ..sort((a, b) => b.confidence.compareTo(a.confidence));

      if (!red && countdowns.isNotEmpty) {
        final roi = _cropRoi(decoded, countdowns.first);
        roiPng = roi.png;
        roiW = roi.w;
        roiH = roi.h;

        sw.reset();
        final seg = await CountdownSegmenterService()
            .segment(roi.png, noOverlap: true);
        segmentMs = sw.elapsedMilliseconds;
        strategy = seg.strategy;

        sw.reset();
        final rec = await CountdownFp16Service().recognize(seg);
        cnnMs = sw.elapsedMilliseconds;
        seconds = rec.seconds;
        digits = rec.displayText;
        minConf = rec.confidences.reduce(math.min);
      }
    } catch (e) {
      error = e.toString();
    }

    total.stop();
    return TrafficFrameResult(
      red: red,
      green: green,
      redConf: redConf,
      greenConf: greenConf,
      signalCount: signals,
      seconds: seconds,
      digits: digits,
      minDigitConf: minConf,
      strategy: strategy,
      frameW: fw,
      frameH: fh,
      roiW: roiW,
      roiH: roiH,
      roiPng: roiPng,
      error: error,
      decodeMs: decodeMs,
      yoloMs: yoloMs,
      segmentMs: segmentMs,
      cnnMs: cnnMs,
      totalMs: total.elapsedMilliseconds,
    );
  }

  ({Uint8List png, int w, int h}) _cropRoi(img.Image image, YOLOResult d) {
    final b = d.boundingBox;
    final padX = (b.right - b.left) * 0.10;
    final padY = (b.bottom - b.top) * 0.10;
    final left = (b.left - padX).floor().clamp(0, image.width);
    final top = (b.top - padY).floor().clamp(0, image.height);
    final right = (b.right + padX).ceil().clamp(0, image.width);
    final bottom = (b.bottom + padY).ceil().clamp(0, image.height);
    if (right <= left || bottom <= top) throw StateError('倒數 ROI 座標無效');
    final roi = img.copyCrop(image,
        x: left, y: top, width: right - left, height: bottom - top);
    return (
      png: Uint8List.fromList(img.encodePng(roi)),
      w: roi.width,
      h: roi.height
    );
  }
}
