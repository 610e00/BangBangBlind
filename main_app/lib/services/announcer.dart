import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import 'audio_priority_service.dart';

/// 統一播報入口（v12 新增，整合負責人）
///
/// 目的：解決「開 TalkBack 時 App 自己的語音和 TalkBack 搶話」。
/// 規則：
/// - 緊急（優先級 1～3：紅燈、求助、近距離障礙、選單）→ 一律用 App 自己的語音，
///   會直接蓋過 TalkBack，因為這些一定要聽到。
/// - 一般（優先級 4～5：導航、儲存成功…）
///     - TalkBack 關閉 → App 自己的語音（可調語速音量）
///     - TalkBack 開啟 → 交給 TalkBack 排隊播報（不會打斷使用者正在聽的內容）
class Announcer {
  Announcer._();

  static bool get talkBackOn => WidgetsBinding
      .instance.platformDispatcher.accessibilityFeatures.accessibleNavigation;

  static Future<void> say(String text, {required int priority}) async {
    if (text.isEmpty) return;
    // v19：App 不在前景（螢幕關了／切到別的 App）時，TalkBack 的播報不會響，
    // 所以一律改用 App 自己的語音，導航才聽得到。
    final inForeground = WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (priority <= 3 || !talkBackOn || !inForeground) {
      await AudioPriorityService().speak(text, priority: priority);
      return;
    }
    try {
      // ignore: deprecated_member_use
      await SemanticsService.announce(text, TextDirection.ltr);
    } catch (_) {
      await AudioPriorityService().speak(text, priority: priority);
    }
  }
}
