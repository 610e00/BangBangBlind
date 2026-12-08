import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'frame_source.dart';
import 'user_settings.dart';

/// 全 App 共用的「一支鏡頭」管理員（2026-11-03，避障整合時新增）。
///
/// 為什麼需要：避障要常駐使用鏡頭，同時「可以過馬路嗎」「這是誰」也要拍照。
/// USB 外接鏡頭同一時間只能被一個地方打開，所以全部改成向這裡借用。
///  - [acquire]／[release]：借用與歸還。全部歸還後才真的關閉鏡頭。
///  - 有外接鏡頭用外接，沒有就用手機後鏡頭；用手機鏡頭期間每 2 秒看一次有沒有插上外接，插上就自動切換。
///  - 外接鏡頭的預覽只有「藏在最底層」的那一份（[overlay]）；其他畫面要顯示鏡頭時，
///    用最新一張畫面當預覽（[buildPreview]），所以不用重新開鏡頭，也不會有兩份預覽搶。
class CameraHub extends ChangeNotifier {
  CameraHub._();
  static final CameraHub instance = CameraHub._();

  FrameSource? _source;
  Future<void>? _opening;
  final Set<Object> _holders = {};
  Timer? _usbWatcher;
  int _switchFailures = 0;

  /// 正在嘗試開啟、還沒成功的外接鏡頭。先把它的預覽掛上畫面再開（外接鏡頭的預覽要先存在才拿得到畫面）。
  FrameSource? _pending;

  /// 最近一次鏡頭問題（顯示在「顯示鏡頭畫面」頁，方便不接電腦也看得到原因）
  String lastError = '';
  void noteError(String m) {
    lastError = '${DateTime.now().toString().substring(11, 19)} $m';
    debugPrint(m);
    notifyListeners();
  }

  Future<void> _safeStop(FrameSource? s) async {
    try {
      await s?.stop().timeout(const Duration(seconds: 4));
    } catch (e) {
      noteError('關閉鏡頭失敗或逾時：$e');
    }
  }

  /// 最近一張取得的畫面（給其他畫面當預覽用）
  final ValueNotifier<Uint8List?> latestFrame = ValueNotifier<Uint8List?>(null);

  FrameSource? get source => _source;
  bool get isOpen => _source != null;
  bool get usingUvc => _source is UvcFrameSource;
  String get label => _source?.label ?? '鏡頭未開啟';

  /// 借用鏡頭。第一個借的人會負責打開；已經開著就立刻回來。
  Future<void> acquire(Object holder) async {
    _holders.add(holder);
    if (_source != null) return;
    _opening ??= _open().whenComplete(() => _opening = null);
    try {
      await _opening;
    } catch (e) {
      _holders.remove(holder);
      rethrow;
    }
  }

  /// 歸還鏡頭。沒有人在用了才真的關閉。
  Future<void> release(Object holder) async {
    _holders.remove(holder);
    if (_holders.isEmpty) {
      await _close();
    }
  }

  Future<void> _open() async {
    // 鏡頭來源設定：0 自動、1 只用手機、2 只用外接
    final mode = UserSettings.instance.cameraMode;
    final allowPhone = mode != 2;
    final usb = mode == 1 ? false : await UsbCamera.present();
    if (!usb && !allowPhone) {
      // 只用外接鏡頭：還沒插上就先不開，背景每 2 秒找一次
      noteError('等待外接鏡頭（還沒偵測到 USB 鏡頭）');
      _startUsbWatcher();
      return;
    }
    FrameSource src = usb ? UvcFrameSource() : PhoneCameraFrameSource();
    if (usb) {
      _pending = src;
      notifyListeners();
      await Future<void>.delayed(const Duration(milliseconds: 600)); // 等預覽畫面掛上去
    }
    try {
      await src.start();
      _pending = null;
    } catch (e) {
      _pending = null;
      // 外接鏡頭開不起來 → 改用手機鏡頭
      try {
        await src.stop();
      } catch (_) {}
      if (src is PhoneCameraFrameSource) rethrow;
      if (!allowPhone) {
        noteError('外接鏡頭開啟失敗，2 秒後重試：$e');
        _startUsbWatcher();
        return;
      }
      noteError('外接鏡頭開啟失敗，改用手機鏡頭：$e');
      src = PhoneCameraFrameSource();
      await src.start();
    }
    _source = src;
    debugPrint('鏡頭來源：${src.label}');
    notifyListeners();
    if (src is PhoneCameraFrameSource && mode != 1) _startUsbWatcher();
  }

  Future<void> _close() async {
    _usbWatcher?.cancel();
    _usbWatcher = null;
    final s = _source;
    _source = null;
    latestFrame.value = null;
    notifyListeners();
    await _safeStop(s);
  }

  /// 鏡頭中途壞掉（例如外接鏡頭被拔掉）時，重新偵測並打開
  Future<void> reopen() async {
    if (_holders.isEmpty) return;
    final holders = Set<Object>.from(_holders);
    _usbWatcher?.cancel();
    _usbWatcher = null;
    final s = _source;
    _source = null;
    notifyListeners();
    await _safeStop(s);
    _holders
      ..clear()
      ..addAll(holders);
    _opening ??= _open().whenComplete(() => _opening = null);
    try {
      await _opening;
    } catch (e) {
      noteError('重新開啟鏡頭失敗：$e');
    }
  }

  DateTime _lastHeal = DateTime.fromMillisecondsSinceEpoch(0);

  // 拍照排隊(先來先拍):手機鏡頭同一時間只能有一次拍照在進行,
  // 避障、人臉、紅綠燈同時要拍時,後面的會失敗(Previous capture has not returned yet)。
  // 所以全部改成排隊,一個拍完才輪到下一個。
  Future<void> _captureTail = Future<void>.value();

  Future<Uint8List> captureJpeg() {
    final prev = _captureTail;
    final done = Completer<void>();
    _captureTail = done.future;
    return () async {
      try {
        await prev;
      } catch (_) {}
      try {
        // 保險:單次拍照最久等 10 秒,避免卡住後面所有人
        return await _captureOnce().timeout(const Duration(seconds: 10));
      } finally {
        done.complete();
      }
    }();
  }

  Future<Uint8List> _captureOnce() async {
    final s = _source;
    if (s == null) throw StateError('鏡頭尚未啟動');
    try {
      final b = await s.captureJpeg();
      latestFrame.value = b;
      return b;
    } catch (e) {
      // 鏡頭被系統關掉（CameraX 回報 camera is closed／not bound）→ 自動重開一次再拍。
      // 只在 App 在前景、且距離上次自動重開超過 5 秒時才做，避免在背景或鏡頭真的壞掉時一直重開。
      final m = e.toString().toLowerCase();
      final closed = m.contains('closed') || m.contains('not bound');
      final foreground =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      if (closed &&
          foreground &&
          _holders.isNotEmpty &&
          s is PhoneCameraFrameSource &&
          DateTime.now().difference(_lastHeal).inSeconds >= 5) {
        _lastHeal = DateTime.now();
        noteError('鏡頭被關閉，自動重新開啟：$e');
        await reopen();
        final s2 = _source;
        if (s2 == null) rethrow;
        final b = await s2.captureJpeg();
        latestFrame.value = b;
        return b;
      }
      rethrow;
    }
  }

  /// 其他畫面（「這是誰」、「顯示鏡頭畫面」）要顯示的鏡頭預覽。
  Widget buildPreview() => const _HubPreview();

  /// 藏在最底層的外接鏡頭預覽（使用者看不到，被其他畫面蓋住）。
  /// 為什麼一定要有：外接鏡頭的畫面是從預覽畫面截圖來的，預覽沒有顯示出來就沒有影像。
  /// 要放在 Stack 的最底層（見 main.dart）。
  Widget overlay() {
    return ListenableBuilder(
      listenable: this,
      builder: (context, _) {
        final s = _pending ?? _source;
        // 外接鏡頭、手機鏡頭都要把預覽掛在最底層：沒有預覽畫面時，手機鏡頭拍照會失敗（Not bound to a valid Camera）
        if (s == null) return const SizedBox.shrink();
        return Positioned(
          right: 0,
          bottom: 0,
          width: kCameraOverlayWidth,
          height: kCameraOverlayHeight,
          child: IgnorePointer(
            child: ExcludeSemantics(child: s.buildPreview()),
          ),
        );
      },
    );
  }

  // ───────── 用手機鏡頭時，等外接鏡頭插上 ─────────
  void _startUsbWatcher() {
    _usbWatcher?.cancel();
    _switchFailures = 0;
    bool busy = false;
    _usbWatcher = Timer.periodic(const Duration(seconds: 2), (t) async {
      if (busy || (_source != null && _source is! PhoneCameraFrameSource)) return;
      if (UserSettings.instance.cameraMode == 1) return; // 只用手機鏡頭：不找外接
      busy = true;
      try {
        if (!await UsbCamera.present()) return;
        debugPrint('偵測到外接鏡頭，自動切換');
        final uvc = UvcFrameSource();
        _pending = uvc;
        notifyListeners();
        await Future<void>.delayed(const Duration(milliseconds: 600));
        try {
          await uvc.start();
          _pending = null;
        } catch (e) {
          _pending = null;
          notifyListeners();
          try {
            await uvc.stop();
          } catch (_) {}
          _switchFailures++;
          noteError('切換外接鏡頭失敗（第 $_switchFailures 次）：$e');
          // 不放棄：使用者可能還沒按「允許使用 USB 裝置」，之後每 2 秒再試
          return;
        }
        final old = _source;
        _source = uvc;
        t.cancel();
        notifyListeners();
        try {
          await old?.stop();
        } catch (_) {}
      } finally {
        busy = false;
      }
    });
  }
}

/// 藏在底層的外接鏡頭預覽大小。想調整改這兩行（太小的話外接鏡頭可能抓不到畫面）。
const double kCameraOverlayWidth = 320;
const double kCameraOverlayHeight = 240;

/// 顯示鏡頭畫面：外接鏡頭用「最新一張畫面」，手機鏡頭用真正的預覽。
class _HubPreview extends StatelessWidget {
  const _HubPreview();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: CameraHub.instance,
      builder: (context, _) {
        final s = CameraHub.instance.source;
        if (s == null) return const ColoredBox(color: Colors.black);
        if (s is UvcFrameSource) {
          return ValueListenableBuilder<Uint8List?>(
            valueListenable: CameraHub.instance.latestFrame,
            builder: (context, bytes, _) {
              if (bytes == null) return const ColoredBox(color: Colors.black);
              return ColoredBox(
                color: Colors.black,
                child: Image.memory(
                  bytes,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
              );
            },
          );
        }
        return s.buildPreview();
      },
    );
  }
}

/// 給原本的畫面（紅綠燈、人臉）用的「共用鏡頭」外殼：
/// start＝借用、stop＝歸還，畫面程式碼不用改。
class SharedFrameSource implements FrameSource {
  final Object _token = Object();

  @override
  String get label => CameraHub.instance.label;

  @override
  Future<void> start() => CameraHub.instance.acquire(_token);

  @override
  Future<Uint8List> captureJpeg() => CameraHub.instance.captureJpeg();

  @override
  Widget buildPreview() => CameraHub.instance.buildPreview();

  @override
  Future<void> stop() => CameraHub.instance.release(_token);
}
