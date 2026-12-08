import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// 偵測紀錄檔（v18 新增，整合負責人）。
///
/// 目的：外出測試時，把每次偵測到什麼、信心多少、框的位置與大小存在「手機裡」，
/// 回來後接 USB 就能把檔案拉回電腦用 Excel 打開看，不用靠 logcat（logcat 會被蓋掉）。
///
/// 存放位置：手機的
///   /sdcard/Android/data/<App 套件名稱>/files/logs/
/// 檔名：<種類>_<日期>.csv （例如 obstacle_20261031.csv）
/// 這個資料夾是 App 自己的資料夾，不需要額外權限；解除安裝 App 時會一起被刪除。
///
/// 設計：寫檔失敗一律吞掉，絕不影響偵測與語音。
class DetectionLog {
  DetectionLog._(this.kind, this.headers);

  /// 取得（或建立）某一種紀錄。例：DetectionLog.of('obstacle', [...欄位名稱])
  static final Map<String, DetectionLog> _all = {};
  static DetectionLog of(String kind, List<String> headers) =>
      _all.putIfAbsent(kind, () => DetectionLog._(kind, headers));

  final String kind;
  final List<String> headers;

  final List<String> _buffer = [];
  Timer? _timer;
  File? _file;
  String _fileDate = '';
  int _failCount = 0;
  bool get _failed => _failCount >= 5;

  /// 寫檔失敗的原因（給畫面顯示用）；沒失敗時為 null
  String? lastError;

  /// 目前寫入的檔案路徑（還沒寫過時為 null）
  String? get path => _file?.path;

  /// 這次開 App 以來寫了幾列
  int rows = 0;

  static String? _dirCache;

  static Future<String> _logDir() async {
    if (_dirCache != null) return _dirCache!;
    // 先請原生端提供「App 專屬外部資料夾」路徑(系統負責建立,最可靠)
    try {
      final p = await const MethodChannel('bangblind/files')
          .invokeMethod<String>('logDir');
      if (p != null && p.isNotEmpty) {
        final d = Directory(p);
        await d.create(recursive: true);
        _dirCache = d.path;
        return _dirCache!;
      }
    } catch (_) {}
    String pkg = 'unknown_app';
    try {
      // Android 上 /proc/self/cmdline 的內容就是套件名稱，不用額外套件。
      final raw = await File('/proc/self/cmdline').readAsBytes();
      final name = String.fromCharCodes(raw.takeWhile((b) => b != 0));
      if (name.isNotEmpty) pkg = name;
    } catch (_) {}
    final dir = Directory('/storage/emulated/0/Android/data/$pkg/files/logs');
    try {
      await dir.create(recursive: true);
      _dirCache = dir.path;
    } catch (_) {
      final fallback = Directory('${Directory.systemTemp.path}/logs');
      await fallback.create(recursive: true);
      _dirCache = fallback.path;
    }
    return _dirCache!;
  }

  static String _two(int n) => n < 10 ? '0$n' : '$n';

  static String _csvCell(Object? v) {
    final s = v == null ? '' : v.toString();
    if (s.contains(',') || s.contains('"') || s.contains('\n')) {
      return '"${s.replaceAll('"', '""')}"';
    }
    return s;
  }

  /// 加一列。[values] 的順序要跟 headers 一致；時間欄位會自動加在最前面。
  void add(List<Object?> values) {
    if (_failed) return;
    final now = DateTime.now();
    final ts = '${now.year}-${_two(now.month)}-${_two(now.day)} '
        '${_two(now.hour)}:${_two(now.minute)}:${_two(now.second)}'
        '.${now.millisecond.toString().padLeft(3, '0')}';
    _buffer.add([ts, ...values].map(_csvCell).join(','));
    rows++;
    // 累積一點再寫，避免每列都寫檔拖慢偵測；最多 3 秒內一定寫出去。
    if (_buffer.length >= 20) {
      unawaited(flush());
    } else {
      _timer ??= Timer(const Duration(seconds: 3), () => unawaited(flush()));
    }
  }

  /// 立刻把緩衝區寫進檔案（停止偵測、離開畫面時呼叫）。
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    if (_buffer.isEmpty || _failed) return;
    final lines = List<String>.of(_buffer);
    _buffer.clear();
    try {
      final now = DateTime.now();
      final date = '${now.year}${_two(now.month)}${_two(now.day)}';
      if (_file == null || date != _fileDate) {
        final dir = await _logDir();
        _fileDate = date;
        _file = File('$dir/${kind}_$date.csv');
        if (!await _file!.exists()) {
          // 加 UTF-8 BOM，Excel 打開中文才不會變亂碼
          await _file!.writeAsString('﻿${['時間', ...headers].join(',')}\n');
        }
      }
      await _file!.writeAsString('${lines.join('\n')}\n',
          mode: FileMode.append, flush: true);
      lastError = null;
      _failCount = 0;
    } catch (e) {
      lastError = e.toString();
      // 連續失敗 5 次就放棄，不拖慢主流程
      _failCount++;
    }
  }
}
