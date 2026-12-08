import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api_config.dart';
import 'audio_priority_service.dart';

/// 一個常用目的地（例如「家」）。
class QuickDestination {
  final String name; // 唸出來／顯示的名稱，例如「家」
  final String address; // 實際丟給導航的地址或店名

  const QuickDestination({required this.name, required this.address});

  Map<String, dynamic> toJson() => {'name': name, 'address': address};

  factory QuickDestination.fromJson(Map<String, dynamic> j) => QuickDestination(
        name: j['name'] as String,
        address: j['address'] as String,
      );
}

/// 使用者個人化設定（整合負責人新增，2026-10-28）。
/// 對應文件「設定頁面模組」：語音速率、音量、快速導航目的地。
///
/// 存在手機本機（SharedPreferences），不經過後端。
/// 讀寫失敗（例如瀏覽器封鎖儲存）一律回到預設值，不讓 App 當掉。
class UserSettings {
  UserSettings._();
  static final UserSettings instance = UserSettings._();

  static const _kRate = 'speech_rate';
  static const _kVolume = 'speech_volume';
  static const _kDest = 'quick_destinations';
  static const _kName = 'user_name';
  static const _kCam = 'camera_mode';

  /// 語速 0.2（慢）～1.0（快），預設 0.5
  double speechRate = 0.5;

  /// 音量 0.0～1.0，預設 1.0
  double speechVolume = 1.0;

  /// 使用者姓名：SOS 通知裡顯示「求助者：○○」，讓收信的人知道是誰
  String userName = '';

  /// 鏡頭來源：0＝自動（有外接用外接，沒有就用手機）、1＝只用手機鏡頭、2＝只用外接鏡頭
  int cameraMode = 0;

  List<QuickDestination> quickDestinations = [];

  Future<void> load() async {
    // 2026-10-29：先讀使用者設定的後端網址
    await ApiConfig.load();
    try {
      final p = await SharedPreferences.getInstance();
      speechRate = p.getDouble(_kRate) ?? 0.5;
      speechVolume = p.getDouble(_kVolume) ?? 1.0;
      userName = p.getString(_kName) ?? '';
      // 每次開啟 App 都先回到「自動」(有外接用外接、沒有用手機)。
      // 設定頁選的「只用手機／只用外接」只在這次使用期間有效,不再跨次保存,避免忘了改回來卡在錯的模式。
      cameraMode = 0;
      final raw = p.getString(_kDest);
      if (raw != null) {
        quickDestinations = (jsonDecode(raw) as List)
            .map((e) => QuickDestination.fromJson(e as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {
      // 讀不到就用預設值
    }
    await _applyToAudio();
  }

  Future<void> setSpeech({double? rate, double? volume}) async {
    if (rate != null) speechRate = rate.clamp(0.2, 1.0);
    if (volume != null) speechVolume = volume.clamp(0.0, 1.0);
    await _applyToAudio();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setDouble(_kRate, speechRate);
      await p.setDouble(_kVolume, speechVolume);
    } catch (_) {}
  }

  Future<void> setCameraMode(int mode) async {
    cameraMode = mode.clamp(0, 2);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt(_kCam, cameraMode);
    } catch (_) {}
  }

  Future<void> setUserName(String name) async {
    userName = name.trim();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_kName, userName);
    } catch (_) {}
  }

  Future<void> addDestination(QuickDestination d) async {
    quickDestinations = [...quickDestinations, d];
    await _saveDestinations();
  }

  Future<void> updateDestination(int index, QuickDestination d) async {
    if (index < 0 || index >= quickDestinations.length) return;
    quickDestinations = [...quickDestinations]..[index] = d;
    await _saveDestinations();
  }

  Future<void> removeDestination(int index) async {
    if (index < 0 || index >= quickDestinations.length) return;
    quickDestinations = [...quickDestinations]..removeAt(index);
    await _saveDestinations();
  }

  Future<void> _saveDestinations() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
        _kDest,
        jsonEncode(quickDestinations.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> _applyToAudio() => AudioPriorityService()
      .applyVoiceSettings(rate: speechRate, volume: speechVolume);
}
