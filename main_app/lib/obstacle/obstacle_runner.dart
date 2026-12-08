import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'dart:ui' show Rect;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import '../models/obstacle_model.dart';
import '../services/announcer.dart';
import '../services/camera_hub.dart';
import '../services/keep_alive.dart';
import '../services/voice_command_router.dart';
import 'controllers/obstacle_controller.dart';
import 'models/obstacle_detection_result.dart';
import 'services/obstacle_alert.dart';
import 'services/obstacle_decision.dart' as ob;

/// 避障常駐執行器（2026-11-03 新增，整合負責人）。
///
/// 把 Rouxin 的 [ObstacleController]（YOLO＋追蹤＋判斷＋警示，只吃 JPEG 畫面）
/// 接到主 App：向 [CameraHub] 借鏡頭 → 不斷取最新畫面 → 交給避障模組。
///  - 語音警示 → 走全 App 統一的 [Announcer]（避障是等級 2/3，會蓋過導航）
///  - 提示音（左耳／右耳／雙耳）→ 避障模組自己用 audioplayers 播放
class ObstacleRunner extends ChangeNotifier {
  ObstacleRunner._();
  static final ObstacleRunner instance = ObstacleRunner._();

  /// 每秒最多處理幾張畫面（外接鏡頭實測整條流程約 8.5 張；這裡只是上限）
  static const int kMaxFps = 10;

  /// 避障模組要求的影像尺寸參數（只用來檢查有沒有 >0，實際尺寸由 JPEG 本身決定）
  static const int _w = 640;
  static const int _h = 480;

  final Object _token = Object();
  ObstacleController? _controller;
  bool _running = false;
  bool _starting = false;

  /// 給畫面顯示的狀態文字
  String statusText = '避障尚未啟動';

  /// 給主畫面卡片用的目前障礙物資訊
  ObstacleModel model = ObstacleModel.empty();

  bool get running => _running;

  // ───────── 暫停避障（新增熟人時不要一直播報障礙物）─────────
  int _suspendCount = 0;
  bool get suspended => _suspendCount > 0;

  /// 暫停偵測與警示（可重複呼叫，要有對應次數的 [resume]）。鏡頭仍開著，只是不辨識、不發聲、不震動。
  void suspend() {
    _suspendCount++;
    if (_suspendCount == 1) {
      model = ObstacleModel.empty();
      statusText = '避障暫停中';
      notifyListeners();
      final c = _controller;
      if (c != null) unawaited(c.stop()); // 立刻停止目前的提示音與語音
    }
  }

  void resume() {
    if (_suspendCount == 0) return;
    _suspendCount--;
    if (_suspendCount == 0 && _running) {
      statusText = '避障運作中（${CameraHub.instance.label}）';
      notifyListeners();
      final c = _controller;
      if (c != null) unawaited(c.start());
    }
  }

  Future<void> start() async {
    if (_running || _starting) return;
    _starting = true;
    statusText = '避障啟動中…';
    notifyListeners();
    try {
      final controller = ObstacleController(
        onSpeechRequested: (text, priority) =>
            Announcer.say(text, priority: priority),
      );
      await controller.start(); // 載入 YOLO 模型（GPU 失敗自動改 CPU）
      _controller = controller;

      await CameraHub.instance.acquire(_token);

      _running = true;
      statusText = '避障運作中（${CameraHub.instance.label}）';
      unawaited(BgKeepAlive.start('dataSync', '避障偵測中'));
      unawaited(BgKeepAlive.start('camera', '鏡頭使用中'));
      unawaited(BgKeepAlive.keepScreenOn(true));
      notifyListeners();
      unawaited(_loop());
    } catch (e) {
      debugPrint('避障啟動失敗：$e');
      statusText = '避障啟動失敗：$e';
      await _cleanup();
      notifyListeners();
    } finally {
      _starting = false;
    }
  }

  Future<void> stop() async {
    _running = false;
    await _cleanup();
    statusText = '避障已停止';
    model = ObstacleModel.empty();
    notifyListeners();
  }

  Future<void> _cleanup() async {
    final c = _controller;
    _controller = null;
    try {
      await c?.stop();
    } catch (_) {}
    try {
      await CameraHub.instance.release(_token);
    } catch (_) {}
    unawaited(BgKeepAlive.stop('dataSync'));
    unawaited(BgKeepAlive.stop('camera'));
    unawaited(BgKeepAlive.keepScreenOn(false));
  }

  Future<void> _loop() async {
    int fails = 0;
    const minGap = Duration(milliseconds: 1000 ~/ kMaxFps);
    String lastLabel = CameraHub.instance.label;
    DateTime lastOk = DateTime.now(); // 最近一次成功收到畫面的時間
    while (_running) {
      final t0 = DateTime.now();
      final c = _controller;
      if (c == null) break;
      try {
        if (suspended && !CameraHub.instance.usingUvc) {
          // 暫停中且用手機鏡頭:不要拍照,把鏡頭讓給人臉／紅綠燈(手機鏡頭一次只能拍一張)
          fails = 0;
          lastOk = DateTime.now();
          await Future<void>.delayed(const Duration(milliseconds: 250));
          continue;
        }
        final jpeg = await CameraHub.instance.captureJpeg();
        fails = 0;
        lastOk = DateTime.now();
        if (suspended) {
          // 暫停中：只維持鏡頭畫面（預覽用），不辨識
          await Future<void>.delayed(const Duration(milliseconds: 150));
          continue;
        }
        c.setCameraProfile(phone: !CameraHub.instance.usingUvc);
        await c.processFrame(jpeg, _w, _h);
        _updateModel(c.currentDecision);
        _vibrate(c.currentDecision);
        final label = CameraHub.instance.label;
        if (label != lastLabel) {
          lastLabel = label;
          statusText = '避障運作中（$label）';
          notifyListeners();
        }
      } catch (e) {
        fails++;
        if (fails == 1) {
          debugPrint('避障取得畫面失敗：$e');
          CameraHub.instance.noteError('取得畫面失敗：$e');
        }
        // 超過約 6 秒都沒有收到畫面（例如外接鏡頭被拔掉），或連續失敗 15 次 → 重新偵測鏡頭
        if ((fails >= 15 ||
                DateTime.now().difference(lastOk).inSeconds >= 6) &&
            CameraHub.instance.isOpen) {
          fails = 0;
          lastOk = DateTime.now();
          debugPrint('避障：重新開啟鏡頭');
          await CameraHub.instance.reopen();
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      final spent = DateTime.now().difference(t0);
      if (spent < minGap) {
        await Future<void>.delayed(minGap - spent);
      }
    }
  }

  // ───────── 測試提示音：不用真的有障礙物，確認左耳／右耳／前方的聲音有沒有出來（戴耳機測）─────────
  ObstacleAlert? _testAlert;
  int _testTrack = 90000;

  Future<void> testTones() async {
    // 直接產生「兩聲短音」的雙聲道音檔，只在左耳或右耳播放；不經過避障判斷，專門測聲音有沒有出來。
    AudioPlayer? player;
    try {
      player = AudioPlayer();
      await player.setPlayerMode(PlayerMode.mediaPlayer);
      await player.setReleaseMode(ReleaseMode.stop);
      await player.setVolume(1.0);
      Future<void> side(bool left, String name) async {
        await Announcer.say(name, priority: 2);
        await Future<void>.delayed(const Duration(milliseconds: 1300));
        await player!.stop();
        await player.play(BytesSource(_twoBeepWav(left: left), mimeType: 'audio/wav'));
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      }

      await side(true, '左邊');
      await side(false, '右邊');
      CameraHub.instance.noteError('提示音測試已播放完畢（沒有錯誤）。沒聽到請檢查媒體音量、耳機連線、單聲道音訊');
    } catch (e) {
      CameraHub.instance.noteError('提示音播放失敗：$e');
      await Announcer.say('提示音播放失敗', priority: 2);
    } finally {
      try {
        await player?.dispose();
      } catch (_) {}
    }
  }

  /// 兩聲 0.13 秒的 1000Hz 短音（間隔 0.25 秒），只放在左聲道或右聲道。16-bit、44.1kHz、雙聲道 WAV。
  static Uint8List _twoBeepWav({required bool left}) {
    const sr = 44100;
    const total = 0.38;
    final n = (sr * total).round();
    final data = ByteData(n * 4);
    for (var i = 0; i < n; i++) {
      final t = i / sr;
      final inBeep = (t < 0.13) || (t >= 0.25 && t < 0.38);
      var v = 0;
      if (inBeep) {
        final local = t < 0.13 ? t : t - 0.25;
        final env = local < 0.01 ? local / 0.01 : (local > 0.12 ? (0.13 - local) / 0.01 : 1.0);
        v = (math.sin(2 * math.pi * 1000 * t) * 0.8 * env * 32767).round();
      }
      data.setInt16(i * 4, left ? v : 0, Endian.little);
      data.setInt16(i * 4 + 2, left ? 0 : v, Endian.little);
    }
    final dataSize = n * 4;
    final out = ByteData(44 + dataSize);
    void txt(int o, String t) {
      for (var i = 0; i < t.length; i++) {
        out.setUint8(o + i, t.codeUnitAt(i));
      }
    }

    txt(0, 'RIFF');
    out.setUint32(4, 36 + dataSize, Endian.little);
    txt(8, 'WAVE');
    txt(12, 'fmt ');
    out.setUint32(16, 16, Endian.little);
    out.setUint16(20, 1, Endian.little);
    out.setUint16(22, 2, Endian.little);
    out.setUint32(24, sr, Endian.little);
    out.setUint32(28, sr * 4, Endian.little);
    out.setUint16(32, 4, Endian.little);
    out.setUint16(34, 16, Endian.little);
    txt(36, 'data');
    out.setUint32(40, dataSize, Endian.little);
    final bytes = out.buffer.asUint8List();
    bytes.setRange(44, 44 + dataSize, data.buffer.asUint8List());
    return bytes;
  }

  // ───────── 手機震動（API_SPEC：近距離要「警示音＋震動」；Rouxin 的模組沒有做震動，這裡補上）─────────
  // 手機只有一顆馬達，沒辦法分左右，所以用「節奏」表示危險程度（方向由左右耳提示音負責）：
  //   正前方約 2 公尺：短短兩下　　正前方約 1.5 公尺：一長震，之後每 0.6 秒一下短震
  //   左右約 2 公尺：一下中震　　左右約 1.5 公尺：一長震，之後每 0.6 秒一下短震
  static const bool kVibrationEnabled = true;
  int? _vibTrack;
  ob.ObstacleWarningType? _vibType;
  DateTime _lastVib = DateTime.fromMillisecondsSinceEpoch(0);

  void _vibrate(ob.ObstacleDecisionResult d) {
    if (!kVibrationEnabled) return;
    final w = d.warningType;
    if (w == ob.ObstacleWarningType.none) {
      _vibTrack = null;
      _vibType = null;
      return;
    }
    final now = DateTime.now();
    final critical = w == ob.ObstacleWarningType.frontDanger ||
        w == ob.ObstacleWarningType.sideCritical;
    if (d.trackId != _vibTrack || w != _vibType) {
      _vibTrack = d.trackId;
      _vibType = w;
      _lastVib = now;
      switch (w) {
        case ob.ObstacleWarningType.frontWarning:
          VoiceCommandRouter.buzz([0, 150, 100, 150]);
        case ob.ObstacleWarningType.sideDanger:
          VoiceCommandRouter.buzz([0, 200]);
        case ob.ObstacleWarningType.frontDanger:
        case ob.ObstacleWarningType.sideCritical:
          VoiceCommandRouter.buzz([0, 400]);
        case ob.ObstacleWarningType.none:
          break;
      }
      return;
    }
    if (critical && now.difference(_lastVib) >= const Duration(milliseconds: 600)) {
      _lastVib = now;
      VoiceCommandRouter.buzz([0, 120]);
    }
  }

  void _updateModel(ob.ObstacleDecisionResult d) {
    final has = d.warningType != ob.ObstacleWarningType.none;
    final dir = d.direction == null
        ? null
        : ObstacleDirection.values.byName(d.direction!.name);
    final type = d.obstacle?.stableObjectType ?? d.obstacle?.objectType;
    if (model.hasObstacle == has &&
        model.direction == dir &&
        model.objectType == type) {
      return;
    }
    model = ObstacleModel(
      hasObstacle: has,
      objectType: has ? _zh(type) : null,
      direction: has ? dir : null,
      distanceCm: null, // 目前用「框佔畫面比例」判斷，沒有精確公分數
    );
    notifyListeners();
  }

  static String? _zh(String? t) {
    switch ((t ?? '').toLowerCase()) {
      case 'pole':
        return '電線桿';
      case 'transformer box':
        return '變電箱';
      case 'ground billboard':
        return '立牌';
      case 'rear overhang':
        return '車尾突出物';
      default:
        return t;
    }
  }
}
