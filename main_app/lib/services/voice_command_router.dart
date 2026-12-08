import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../face/who_is_this_screen.dart';
import '../screens/navigation_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/traffic_light_screen.dart';
import 'announcer.dart';
import '../models/contact_model.dart';
import 'contact_matcher.dart';
import 'contact_service.dart';
import 'audio_priority_service.dart';
import 'camera_hub.dart';
import 'emergency_service.dart';
import 'location_helper.dart';
import 'navigation_session.dart';
import 'user_settings.dart';
import 'voice_input_service.dart';

/// 全域語音指令（v12 新增）。
///
/// 觸發方式（兩種，任何頁面都可以）：
///  1. 單指按住螢幕 2 秒（GlobalVoiceTrigger）
///  2. 長按手機「音量上鍵」約 1 秒（MainActivity 原生偵測，開 TalkBack 也能用）
/// 觸發後：震動 → 唸「請說話」→ 聽一句話 → 依內容執行：
///   「帶我去 X」「我要回家」「我要求救」「通知 X」「這是誰」「可以過馬路嗎」「設定」「返回」
class VoiceCommandRouter {
  VoiceCommandRouter._();

  static final navigatorKey = GlobalKey<NavigatorState>();
  static const _channel = MethodChannel('bangblind/voice');

  /// 目前畫面若想優先處理這句話（例如導航頁正在列出候選地點時，說「第二個」），
  /// 就註冊一個處理函式；回傳 true 代表已處理，不再往下判斷。
  static Future<bool> Function(String heard)? screenHandler;

  static bool _busy = false;

  /// v21：候選地點選擇中，App 已經自動在聽，手動觸發（長按螢幕／音量鍵）不要再開第二個麥克風
  static bool suppressManual = false;

  /// 直接叫手機馬達震（原生）。pattern：[等待, 震, 等待, 震…] 毫秒。
  /// 不用 Flutter 的 HapticFeedback，因為它會被三星的「觸控回饋」設定關掉。
  static Future<void> buzz(List<int> pattern) async {
    try {
      await _channel.invokeMethod('vibrate', {'pattern': pattern});
    } catch (_) {
      HapticFeedback.heavyImpact();
    }
  }

  static void init() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'volumeLongPress') activate();
      // 2026-11-03：藍牙耳機按鍵。播放／暫停／耳機鍵（點一下）＝開始語音，和長按音量上鍵一樣。
      // 耳機的按鍵代碼：79＝耳機鍵、85＝播放暫停、126＝播放、127＝暫停。其他先只記錄，方便找出你的耳機實際送什麼。
      if (call.method == 'headsetButton') {
        final k = call.arguments;
        // ignore: avoid_print
        print('耳機按鍵 keyCode=$k');
        CameraHub.instance.noteError('耳機按鍵 keyCode=$k');
        if (k is int && const {79, 85, 126, 127, 231}.contains(k)) activate();
      }
      return null;
    });
  }

  /// 從一句話抽出目的地；不是導航句型回傳 null。
  /// 口語都可以：「帶我去X」「我要去X」「我想要到X」「我要回家」「帶我回家」「送我回學校」
  /// 「導航到X」「麻煩帶我去X」「可以帶我去X嗎」。
  /// 「回去／回首頁／回上一頁」是返回指令，不當成目的地。
  static String? parseDestination(String text) {
    // 去掉空白與標點（語音辨識有時會自己加）
    final t = text.replaceAll(RegExp(r'[\s，。！？、,.!?]'), '');
    if (t.isEmpty) return null;

    // 回家：只要有「回家／回我家／回到家」就是要回家（不含否定）
    if (RegExp(r'回(?:到)?(?:我)?家').hasMatch(t) && !t.contains('不')) {
      return '家';
    }

    const lead = r'(?:請|麻煩|拜託|幫我|可以|可不可以|能不能|能|現在|馬上|那|好)*';
    final patterns = <RegExp>[
      // 帶我去X、送我回X、陪我到X
      RegExp('^$lead(?:帶我|送我|載我|陪我|領我)(?:去|到|回到|回|前往)(.+)\$'),
      // 我要去X、我想要到X、想去X、我得去X、我要回X
      RegExp('^$lead(?:我)?(?:要|想要|想|得|需要|打算)(?:去|到|回到|回|前往)(.+)\$'),
      // 導航到X、導航去X、導航X、前往X、出發去X
      RegExp('^$lead(?:導航到|導航去|導航至|導航|前往|出發去|出發到)(.+)\$'),
    ];
    String? d;
    for (final re in patterns) {
      final m = re.firstMatch(t);
      if (m != null) {
        d = m.group(1);
        break;
      }
    }
    if (d == null) return null;

    d = d.replaceAll(
        RegExp(r'(?:可以嗎|好不好|好嗎|謝謝你|謝謝|拜託|吧|啦|喔|哦|啊|嗎|一下)$'), '');
    // 「回去／回來」是返回指令；「回首頁」等也是
    if (d.isEmpty ||
        RegExp(r'^(?:去|來|了|首頁|主畫面|主頁|上一頁|前一頁|桌面)$').hasMatch(d)) {
      return null;
    }
    return d;
  }

  static Future<void> activate() async {
    if (_busy || suppressManual) return;
    _busy = true;
    try {
      buzz([0, 350]); // 長震一下：已經收到你的長按
      final audio = AudioPriorityService();
      await audio.stop();
      audio.speak('請說話', priority: 1);
      await Future.delayed(const Duration(milliseconds: 700));
      String? heard;
      for (var attempt = 0; attempt < 2; attempt++) {
        heard = await VoiceInputService.instance.listenOnce(
          // 麥克風真的開始收音：連震兩下 = 現在可以說話
          onListening: () => buzz([0, 120, 100, 120]),
        );
        if (heard != null) break;
        buzz([0, 500]); // 一長震 = 沒收到
        final why = VoiceInputService.instance.describeLastError();
        // 沒聽到聲音：直接再聽一次（最多一次），不用重新觸發
        if (attempt == 0 && why.startsWith('沒有聽到聲音')) {
          await _sayAndWait('沒聽清楚，請再說一次');
          continue;
        }
        await Announcer.say(why, priority: 1);
        return;
      }
      if (heard == null) return;
      await _dispatch(heard.replaceAll(' ', ''));
    } finally {
      _busy = false;
    }
  }

  static NavigatorState? get _nav => navigatorKey.currentState;

  static Future<void> _dispatch(String text) async {
    // 1) 目前畫面優先（候選地點選擇、導航中換目的地）
    final handler = screenHandler;
    if (handler != null && await handler(text)) return;

    // 1.5) 停止導航（任何頁面都可以說）
    if (RegExp(r'(停止|結束|取消|中止|關掉|關閉|不要|別)導航|導航(停止|結束|取消)|不用導航').hasMatch(text)) {
      NavigationSession.instance.stop(announce: true);
      return;
    }

    // 2) 導航
    final dest = parseDestination(text);
    if (dest != null) {
      // 「回家」：還沒設定家的地址時不要拿「家」去地圖亂搜，直接告訴使用者怎麼設定
      if (RegExp(r'^(?:我)?(?:的)?家(?:裡)?$').hasMatch(dest) &&
          !UserSettings.instance.quickDestinations
              .any((q) => RegExp(r'^(?:我)?(?:的)?家(?:裡)?$')
                  .hasMatch(q.name.replaceAll(' ', '')))) {
        await Announcer.say(
            '還沒有設定家的地址。請到設定，新增一個名稱叫「家」的常用目的地', priority: 1);
        return;
      }
      _nav?.push(MaterialPageRoute(
          builder: (_) => NavigationScreen(initialQuery: dest)));
      return;
    }

    // 3) 求助
    if (VoiceKeywords.sos.any(text.contains)) {
      await _sos(text);
      return;
    }

    // 4) 其他功能
    if (RegExp(r'誰|認識').hasMatch(text)) {
      _nav?.push(MaterialPageRoute(builder: (_) => const WhoIsThisScreen()));
      return;
    }
    if (RegExp(r'馬路|紅綠燈|號誌|紅燈|綠燈').hasMatch(text)) {
      _nav?.push(MaterialPageRoute(builder: (_) => const TrafficLightScreen()));
      return;
    }
    if (text.contains('設定')) {
      _nav?.push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
      return;
    }
    if (RegExp(r'返回|上一頁|回去|首頁|主畫面').hasMatch(text)) {
      _nav?.popUntil((r) => r.isFirst);
      return;
    }

    await Announcer.say(
      '沒聽懂。可以說：帶我去某某地方、我要求救、這是誰、可以過馬路嗎',
      priority: 1,
    );
  }

  /// 唸一句並大約等它唸完（TTS 套件本身不會等）
  static Future<void> _sayAndWait(String text, {int priority = 1}) async {
    await Announcer.say(text, priority: priority);
    final rate = UserSettings.instance.speechRate.clamp(0.2, 1.0);
    final ms = (600 + text.length * 260 * (0.5 / rate)).round();
    await Future<void>.delayed(Duration(milliseconds: ms.clamp(700, 9000)));
  }

  static Future<void> _sos(String heard) async {
    final spoken = VoiceKeywords.spokenTarget(heard);

    // 先取得聯絡人，用「聽起來像」的方式找你點名的人（連不上後端就跳過，維持原本做法）
    List<ContactModel>? contacts;
    try {
      contacts = await ContactService()
          .fetchContacts()
          .timeout(const Duration(seconds: 3));
    } catch (_) {}

    var target = heard; // 送給後端的對象文字
    String? preface; // 找不到人時，發送的同時先唸的話
    if (contacts != null) {
      final hit = ContactMatcher.match(heard, contacts);
      if (hit.isNotEmpty) {
        // 用聯絡人本來的姓名當對象，後端一定對得上
        target = hit.map((c) => c.contactName).join('、');
      } else if (spoken != null) {
        final names = contacts
            .where((c) => c.notifyOnSos)
            .map((c) => c.contactName)
            .toList();
        preface = '沒有叫$spoken的聯絡人，所以發送給'
            '${names.isEmpty ? '開啟通知的聯絡人' : names.join('、')}';
      } else {
        target = ''; // 沒點名任何人：通知全部開啟通知的人
      }
    }

    if (preface == null) {
      await Announcer.say('正在發送求助', priority: 1);
    }
    await _sosSend(target, preface: preface, spoken: spoken);
  }

  /// [preface]：發送的同時要先唸完的話（唸完才唸結果，避免互相打斷）
  static Future<void> _sosSend(
    String target, {
    String? preface,
    String? spoken,
  }) async {
    try {
      final position = await LocationHelper.currentPositionOrNull();
      final sending = EmergencyService().trigger(
        latitude: position?.latitude,
        longitude: position?.longitude,
        target: target,
      );
      if (preface != null) await _sayAndWait(preface);
      final result = await sending;
      // 事前沒能確認（連不上後端查聯絡人）時，發送後如果後端說沒對上人，照樣要說
      final notFound = (preface == null && result.targetMatched == false)
          ? '找不到${spoken != null ? '叫$spoken的' : '你說的'}聯絡人，所以發送給'
              '${result.notifiedNames.isEmpty ? '開啟通知的聯絡人' : result.notifiedNames.join('、')}。'
          : '';
      await Announcer.say('$notFound${result.summary}', priority: 1);
    } catch (e) {
      final why = EmergencyService.friendlyError(e);
      await Announcer.say('求助沒有送出。$why。請改用其他方式求助', priority: 1);
    }
  }
}
