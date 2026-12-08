import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:flutter/services.dart';
import 'package:uvc_android_flutter/uvc_android_flutter.dart';

import 'camera_hub.dart';

/// 「取一張目前前方畫面」的共用介面（v18 新增、v20 擴充，整合負責人）。
///
/// 紅綠燈、人臉辨識（之後還有避障）都只需要「一張 JPEG」＋「讓使用者看到鏡頭畫面」。
/// 用 [FrameSource.auto] 取得鏡頭：有接 USB 外接鏡頭就用外接，沒有就用手機後鏡頭。
/// 所以沒有外接鏡頭時，功能照樣能用（只是由手機拿著對準前方）。
abstract class FrameSource {
  /// 給使用者聽／看的名稱：「外接鏡頭」或「手機鏡頭」
  String get label;

  /// 開啟鏡頭。失敗會丟出例外（例如沒有給相機權限）。
  Future<void> start();

  /// 拍一張，回傳 JPEG 位元組。
  Future<Uint8List> captureJpeg();

  /// 鏡頭即時畫面（讓使用者看到系統拍到什麼）。start() 之後呼叫 setState 才會出現畫面。
  Widget buildPreview();

  /// 關閉鏡頭（離開畫面一定要呼叫，否則別的功能開不了鏡頭）。
  Future<void> stop();

  /// 自動選鏡頭：有 USB 外接鏡頭 → 外接；否則 → 手機後鏡頭。
  /// 2026-11-03：改成向 [CameraHub]（全 App 共用的一支鏡頭）借用，
  /// 因為避障會常駐使用鏡頭，外接鏡頭不能被同時打開兩次。
  static Future<FrameSource> auto() async => SharedFrameSource();

  /// 外接鏡頭失敗時的備用
  static FrameSource phone() => PhoneCameraFrameSource();
}

/// 偵測有沒有接 USB 影像裝置（原生端 MainActivity 的 bangblind/usb）
class UsbCamera {
  static const _channel = MethodChannel('bangblind/usb');

  static String? _lastInfo;
  /// 最近一次系統回報的 USB 裝置清單（給畫面顯示診斷用）
  static String lastInfo = '尚未偵測';
  /// 最近一次查詢的時間(診斷頁用來分辨是不是舊資料)
  static DateTime? lastInfoAt;
  static Future<bool> present() async {
    try {
      final info = await _channel.invokeMethod<String>('usbInfo');
      lastInfo = info ?? '無回應';
      lastInfoAt = DateTime.now();
      if (info != _lastInfo) {
        _lastInfo = info;
        // ignore: avoid_print
        print('USB 裝置：$info');
      }
    } catch (e) {
      lastInfo = '查詢失敗：$e';
      lastInfoAt = DateTime.now();
    }
    try {
      return (await _channel.invokeMethod<bool>('hasUsbCamera')) ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// 把相機例外轉成「可以唸給使用者聽」的一句話（不顯示 CameraException(...) 這種代碼）
String friendlyCameraError(Object e) {
  final s = e.toString();
  if (s.contains('Denied') || s.contains('permission') || s.contains('Permission')) {
    return '沒有相機權限，請到手機設定允許本 App 使用相機';
  }
  if (s.contains('No camera') || s.contains('找不到鏡頭')) {
    return '找不到鏡頭';
  }
  return '鏡頭暫時無法拍照，請稍等一下再試一次';
}

// ===================== 手機後鏡頭 =====================

class PhoneCameraFrameSource implements FrameSource {
  CameraController? _controller;
  Future<void>? _initFuture;
  bool _stopped = false;

  @override
  String get label => '手機鏡頭';

  @override
  Future<void> start() {
    // 重複呼叫 start() 回傳同一個初始化動作，避免開出兩個鏡頭
    return _initFuture ??= _doStart();
  }

  Future<void> _doStart() async {
    final cameras = await availableCameras();
    if (cameras.isEmpty) {
      throw StateError('找不到鏡頭');
    }
    final back = cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );
    final c = CameraController(
      back,
      ResolutionPreset.medium, // 跟測試 app 一樣(避障優先要快;high 每張更慢)
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );
    // 先存起來：stop() 才知道要等它初始化完再關，避免「初始化到一半被關掉」
    _controller = c;
    await c.initialize(); // 第一次會跳出相機權限
    if (_stopped) return; // 初始化期間使用者已離開，交給 stop() 關閉
    try {
      await c.setFlashMode(FlashMode.off);
    } catch (_) {}
    try {
      await c.setFocusMode(FocusMode.auto);
    } catch (_) {}
  }

  @override
  Future<Uint8List> captureJpeg() async {
    final c = _controller;
    if (_stopped || c == null || !c.value.isInitialized) {
      throw StateError('鏡頭還沒開啟');
    }
    // 偶爾第一次拍會失敗（鏡頭還在對焦／預覽尚未就緒），等一下重試
    Object? last;
    for (var i = 0; i < 3; i++) {
      if (_stopped) break;
      try {
        final shot = await c.takePicture();
        var bytes = await shot.readAsBytes();
        try {
          await File(shot.path).delete(); // 不要讓暫存照片越積越多
        } catch (_) {}
        // 有些手機的 JPEG 只用「標記」表示方向,模型讀到的會是橫的 → 先轉正(跟測試 app 一樣)
        bytes = await compute(_bakeOrientation, bytes);
        return bytes;
      } catch (e) {
        last = e;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    throw last ?? StateError('拍照失敗');
  }

  @override
  Widget buildPreview() {
    final c = _controller;
    if (_stopped || c == null || !c.value.isInitialized) {
      return const ColoredBox(color: Colors.black12);
    }
    // 這個 CameraPreview 一定要顯示在畫面上：沒有預覽時，部分手機的拍照會失敗
    return ColoredBox(
      color: Colors.black,
      child: Center(child: CameraPreview(c)),
    );
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    final c = _controller;
    final init = _initFuture;
    _controller = null;
    _initFuture = null;
    if (init != null) {
      try {
        await init; // 等初始化結束再關閉，否則會出現「CameraController was used after being disposed」
      } catch (_) {}
    }
    try {
      await c?.dispose();
    } catch (_) {}
  }
}

// ===================== USB 外接鏡頭（UVC） =====================

/// v26：外接鏡頭的畫面方向。想讓「線在右手邊」，畫面要往左（逆時針）轉 90 度。
/// 角度單位是度，只能是 0、90、180、270。
/// ⚠️ 套件文件沒寫正方向是順時針還是逆時針，我預設 270。
/// 如果轉出來的方向反了（變成線在左手邊），把 270 改成 90 就好。
const int kUvcRotationDegrees = 180;

/// 左右鏡像（一般不用開）
const bool kUvcMirrorHorizontal = false;

/// 外接鏡頭。畫面來源是 uvc_android_flutter 的 frameStream，
/// 它是從「預覽 TextureView」截圖，所以預覽一定要顯示出來且夠大（避障 v8 已證實）。
/// 設定沿用 Rouxin 在真機驗證過的 640x480 MJPEG。
class UvcFrameSource implements FrameSource {
  final UvcAndroidFlutter _uvc = UvcAndroidFlutter.instance;
  StreamSubscription? _sub;
  Uint8List? _latest;
  DateTime _latestAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _started = false;

  @override
  String get label => '外接鏡頭';

  @override
  Future<void> start() async {
    if (_started) return;
    // v26：外接鏡頭第一次連接時，系統會跳出「允許使用 USB 裝置」的視窗，
    // 你按允許之前（或剛按完的瞬間）要求權限／開啟常會失敗，再試一次就成功。
    // 所以最多試 3 次，每次中間等 1.5 秒；3 次都失敗才放棄（外面會改用手機鏡頭）。
    Object? lastError;
    for (var attempt = 1; attempt <= 3; attempt++) {
      try {
        final granted = await _uvc.requestPermissions();
        if (!granted) {
          throw StateError('外接鏡頭權限未取得');
        }
        await _uvc.start(
          width: 640,
          height: 480,
          fps: null,
          format: UvcFrameSourceFormat.mjpeg,
          fallbackToNearest: true,
          previewTransform: const UvcPreviewTransform(
            mirrorHorizontal: kUvcMirrorHorizontal,
            flipVertical: false,
            rotationDegrees: kUvcRotationDegrees,
          ),
        );
        _sub = _uvc
            .frameStream(
              width: 640,
              fps: 10,
              format: UvcPreviewFrameFormat.jpeg,
              quality: 85,
            )
            .listen((frame) {
          _latest = frame.bytes;
          _latestAt = DateTime.now();
        });
        // 啟動指令回來不代表鏡頭真的開了(可能還在等使用者按「允許 USB」或開啟失敗):
        // 要等到收到第一張有效畫面才算成功,否則當成失敗,走重試與改用手機鏡頭。
        final firstFrameDeadline = DateTime.now().add(const Duration(seconds: 8));
        while (_latest == null) {
          if (DateTime.now().isAfter(firstFrameDeadline)) {
            throw StateError('外接鏡頭已啟動但 8 秒內沒有收到畫面');
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        _started = true;
        return;
      } catch (e) {
        lastError = e;
        try {
          await _sub?.cancel();
        } catch (_) {}
        _sub = null;
        _latest = null;
        try {
          await _uvc.release();
        } catch (_) {}
        if (attempt < 3) {
          await Future<void>.delayed(const Duration(milliseconds: 1500));
        }
      }
    }
    throw lastError ?? StateError('外接鏡頭開啟失敗');
  }

  @override
  Future<Uint8List> captureJpeg() async {
    // 等到一張「剛剛」的畫面（最多 3 秒）
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (DateTime.now().isBefore(deadline)) {
      final b = _latest;
      if (b != null &&
          DateTime.now().difference(_latestAt).inMilliseconds < 1500) {
        return Uint8List.fromList(b);
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw StateError('外接鏡頭沒有送來畫面');
  }

  @override
  Widget buildPreview() => _uvc.buildPreview();

  @override
  Future<void> stop() async {
    _started = false;
    try {
      await _sub?.cancel();
    } catch (_) {}
    _sub = null;
    _latest = null;
    try {
      await _uvc.release();
    } catch (_) {}
  }
}

/// 照片方向轉正(只有方向標記不是 1 才處理,速度影響很小)
Uint8List _bakeOrientation(Uint8List bytes) {
  try {
    final image = img.decodeJpg(bytes);
    if (image == null) return bytes;
    final o = image.exif.imageIfd.orientation;
    if (o == null || o == 1) return bytes;
    final baked = img.bakeOrientation(image);
    return Uint8List.fromList(img.encodeJpg(baked, quality: 85));
  } catch (_) {
    return bytes;
  }
}
