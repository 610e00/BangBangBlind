import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/announcer.dart';
import '../services/detection_log.dart';
import '../services/location_helper.dart';
import '../theme/app_theme.dart';
import '../widgets/a11y_tap.dart';
import '../widgets/zh.dart';

/// 開發用：記錄「過馬路前等待的位置」。
/// 站在人行道邊、斑馬線起點（你實際會停下來等綠燈的地方）按一次。
/// 十字路口有幾條斑馬線，就在路線上真的會過的每一條各按一次。
/// 資料存在手機（重開 App 還在），同時寫進紀錄檔 crossings_*.csv，可用 adb pull 拉出，
/// 也可以按「複製全部座標」貼給我整理成路口清單。
class CrossingRecorderScreen extends StatefulWidget {
  const CrossingRecorderScreen({super.key});

  @override
  State<CrossingRecorderScreen> createState() => _CrossingRecorderScreenState();
}

class _CrossingRecorderScreenState extends State<CrossingRecorderScreen> {
  static const _kKey = 'crossing_points';
  static const double _maxAccuracyM = 30; // 定位誤差超過這個數字就不記，請到空曠處再按

  final List<Map<String, dynamic>> _points = [];
  bool _busy = false;
  String _status = '站在要等綠燈的位置，按下面的按鈕';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_kKey);
      if (raw != null) {
        final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
        _points
          ..clear()
          ..addAll(list);
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_kKey, jsonEncode(_points));
    } catch (_) {}
  }

  Future<void> _record() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = '定位中，請站著不動…';
    });
    final pos = await LocationHelper.currentPositionOrNull(
        timeout: const Duration(seconds: 15));
    if (!mounted) return;
    if (pos == null) {
      _finish('拿不到位置。請確認定位已開啟、在戶外後再按一次');
      return;
    }
    final acc = pos.accuracy;
    if (acc > _maxAccuracyM) {
      _finish('定位誤差約 ${acc.round()} 公尺，太大了沒有記錄。請到空曠處等一下再按');
      return;
    }
    final n = _points.length + 1;
    final name = '路口$n';
    _points.add({
      'name': name,
      'lat': pos.latitude,
      'lng': pos.longitude,
      'acc': acc,
      'time': DateTime.now().toIso8601String(),
    });
    await _save();
    final log = DetectionLog.of('crossings', ['name', 'lat', 'lng', 'accuracy_m']);
    log.add([name, pos.latitude, pos.longitude, acc.toStringAsFixed(1)]);
    await log.flush();
    _finish('已記錄第 $n 個，誤差約 ${acc.round()} 公尺');
  }

  void _finish(String msg) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = msg;
    });
    Announcer.say(msg, priority: 3);
  }

  Future<void> _removeLast() async {
    if (_points.isEmpty) return;
    _points.removeLast();
    await _save();
    if (mounted) setState(() => _status = '已刪除最後一個');
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const ZhText('清除全部路口？'),
        content: const ZhText('手機上記的座標會全部刪除（已寫進紀錄檔的不受影響）'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false), child: const ZhText('取消')),
          TextButton(
              onPressed: () => Navigator.pop(c, true), child: const ZhText('清除')),
        ],
      ),
    );
    if (ok != true) return;
    _points.clear();
    await _save();
    if (mounted) setState(() => _status = '已清除');
  }

  String _asText() => _points
      .map((p) =>
          '${p['name']},${(p['lat'] as num).toStringAsFixed(6)},${(p['lng'] as num).toStringAsFixed(6)},誤差${(p['acc'] as num).round()}公尺')
      .join('\n');

  Future<void> _copy() async {
    if (_points.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _asText()));
    if (mounted) setState(() => _status = '已複製 ${_points.length} 個座標，可以貼給整合負責人');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(leading: const ZhBackButton(), title: const ZhText('記錄路口位置')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(A11yDimens.spacingM),
          children: [
            const ZhText('開發用：站在過馬路前要等綠燈的位置（人行道邊、斑馬線起點）按一次。'
                '十字路口只記路線上真的會過的每一條斑馬線。'),
            const SizedBox(height: 12),
            ZhText(_status, style: Theme.of(context).textTheme.titleLarge),
            if (_busy) const LinearProgressIndicator(),
            const SizedBox(height: 12),
            SizedBox(
              height: 72,
              child: FilledButton.icon(
                onPressed: _busy ? null : _record,
                icon: const Icon(Icons.add_location_alt),
                label: const ZhText('記錄目前位置為路口'),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _points.isEmpty ? null : _copy,
                    child: const ZhText('複製全部座標'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _points.isEmpty ? null : _removeLast,
                    child: const ZhText('刪除最後一個'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _points.isEmpty ? null : _clearAll,
                    child: const ZhText('清除全部'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ZhText('已記錄 ${_points.length} 個', style: Theme.of(context).textTheme.titleMedium),
            for (final p in _points)
              Card(
                child: ListTile(
                  title: ZhText('${p['name']}'),
                  subtitle: Text(
                      '${(p['lat'] as num).toStringAsFixed(6)}, ${(p['lng'] as num).toStringAsFixed(6)}　誤差約 ${(p['acc'] as num).round()} 公尺'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
