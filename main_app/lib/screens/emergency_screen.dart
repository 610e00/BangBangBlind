import '../widgets/a11y_tap.dart';
import '../widgets/zh.dart';
import 'package:flutter/material.dart';

import '../models/feature_models.dart';
import '../services/announcer.dart';
import '../services/emergency_service.dart';
import '../services/location_helper.dart';
import '../theme/app_theme.dart';

/// 緊急求助模組畫面。
/// 對應文件「緊急聯絡模組」：觸發後會發送求助通知給優先順序最高的緊急聯絡人。
class EmergencyScreen extends StatefulWidget {
  const EmergencyScreen({super.key});

  @override
  State<EmergencyScreen> createState() => _EmergencyScreenState();
}

class _EmergencyScreenState extends State<EmergencyScreen> {
  final _emergencyService = EmergencyService();

  bool _isSending = false;
  EmergencyModel? _result;
  String? _errorMessage;

  Future<void> _confirmAndSend() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        semanticLabel: '確認發送緊急求助',
        title: const ZhText('確認發送緊急求助？'),
        content: const ZhText('將會發送您目前的位置給緊急聯絡人。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const ZhText('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const ZhText('確認發送'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    await _sendSos();
  }

  // v12：「語音求助」按鈕已移除，改用全域語音（長按螢幕 2 秒或長按音量上鍵，
  // 說「我要求救」「通知姑姑」），見 services/voice_command_router.dart。

  Future<void> _sendSos({String? target}) async {
    setState(() {
      _isSending = true;
      _errorMessage = null;
    });

    try {
      // TODO: 目前用固定座標示範流程，之後接 geolocator 套件取得真實 GPS 位置
      // 需要在 android/app/src/main/AndroidManifest.xml 加定位權限
      // 2026-10-28：改用手機真實 GPS（原本是寫死的台北座標）。
      // 拿不到位置時照常送出求助，通知會寫「位置未知」。
      final position = await LocationHelper.currentPositionOrNull();
      final result = await _emergencyService.trigger(
        latitude: position?.latitude,
        longitude: position?.longitude,
        target: target,
      );
      if (!mounted) return;
      setState(() => _result = result);
      // 語音告知結果（等級1，最高）。通知沒有真的送出時要老實說，
      // 不能讓使用者以為有人收到了。
      // 2026-10-29：說了名字但找不到人時，要先說清楚「找不到、所以通知全部」
      Announcer.say(result.summary, priority: 1);
    } catch (e) {
      if (!mounted) return;
      final why = EmergencyService.friendlyError(e);
      setState(() => _errorMessage = why);
      Announcer.say('求助沒有送出。$why。請改用其他方式求助', priority: 1);
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(leading: const ZhBackButton(), title: const ZhText('緊急求助')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(A11yDimens.spacingL),
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 260,
                child: Center(
                  child: Semantics(
                    button: true,
                    attributedLabel: zhLabel('緊急求助'),
                    onTap: _isSending ? null : _confirmAndSend,
                    child: GestureDetector(
                      onDoubleTap: _isSending ? null : _confirmAndSend,
                      child: Container(
                        width: 200,
                        height: 200,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colorScheme.error,
                        ),
                        child: ExcludeSemantics(
                          child: Center(
                            child: _isSending
                                ? const CircularProgressIndicator(
                                    color: Colors.white,
                                  )
                                : const Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.sos, size: 56, color: Colors.white),
                                      SizedBox(height: 8),
                                      ZhText(
                                        '雙擊求助',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 18,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: A11yDimens.spacingM),
              if (_result != null)
                Semantics(
                  attributedLabel: zhLabel(_result!.summary),
                  child: ExcludeSemantics(
                    child: Container(
                      padding: const EdgeInsets.all(A11yDimens.spacingM),
                      decoration: BoxDecoration(
                        color: _result!.smsSent
                            ? Colors.green.shade50
                            : Colors.orange.shade50,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _result!.smsSent
                              ? Colors.green.shade700
                              : Colors.orange.shade800,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _result!.smsSent
                                ? Icons.check_circle
                                : Icons.warning_amber,
                            color: _result!.smsSent
                                ? Colors.green.shade700
                                : Colors.orange.shade800,
                          ),
                          const SizedBox(width: A11yDimens.spacingM),
                          Expanded(
                            child: ZhText(
                              _result!.smsSent
                                  ? _result!.summary
                                  : '已記錄求助，但通知沒有送出（請確認聯絡人 Email 與後端寄信設定）',
                              style: Theme.of(context).textTheme.bodyLarge,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (_errorMessage != null)
                Semantics(
                  attributedLabel: zhLabel('發送失敗：$_errorMessage'),
                  child: ExcludeSemantics(
                    child: ZhText(
                      _errorMessage!,
                      style: TextStyle(color: colorScheme.error),
                    ),
                  ),
                ),
            ],
          ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
