import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'obstacle/obstacle_runner.dart';
import 'screens/main_screen.dart';
import 'services/camera_hub.dart';
import 'services/user_settings.dart';
import 'services/voice_input_service.dart';
import 'services/voice_command_router.dart';
import 'theme/app_theme.dart';
import 'widgets/global_voice_trigger.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 先載入使用者的語速/音量/常用目的地，讀不到就用預設值
  await UserSettings.instance.load();
  // v12：全域語音入口（音量上鍵長按由原生端通知）
  VoiceCommandRouter.init();
  runApp(const BangBangBlindApp());
  // v15：一開 App 就先問麥克風權限（只會問一次），之後長按說話才不會卡在權限
  unawaited(VoiceInputService.instance.ensureReady());
  // 2026-11-03：一開 App 就啟動常駐避障（失敗只會顯示在主畫面卡片，不影響其他功能）
  unawaited(ObstacleRunner.instance.start());
}

class BangBangBlindApp extends StatelessWidget {
  const BangBangBlindApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AI之眼幫幫盲',
      debugShowCheckedModeBanner: false,
      // v15：整個 App 用繁體中文（返回鍵、對話框等系統文字也會是中文）
      locale: const Locale('zh', 'TW'),
      supportedLocales: const [Locale('zh', 'TW')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // v15：標題列加大、反白（深藍底白字、粗體 28），讓 App 名稱與各頁標題一眼看得清楚
      theme: AppTheme.light.copyWith(
        appBarTheme: const AppBarTheme(
          centerTitle: true,
          toolbarHeight: 80,
          backgroundColor: Color(0xFF0D3B8C),
          foregroundColor: Colors.white,
          iconTheme: IconThemeData(size: 36, color: Colors.white),
          actionsIconTheme: IconThemeData(size: 36, color: Colors.white),
          titleTextStyle: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
          systemOverlayStyle: SystemUiOverlayStyle.light,
        ),
      ),
      navigatorKey: VoiceCommandRouter.navigatorKey,
      // 尊重使用者在系統層級設定的文字放大倍率，最高放寬到 1.6 倍，
      // 避免放太大導致排版破版，同時仍照顧低視能使用者的需求。
      builder: (context, child) {
        final mediaQuery = MediaQuery.of(context);
        final clampedScaler = mediaQuery.textScaler.clamp(
          minScaleFactor: 1.0,
          maxScaleFactor: 1.6,
        );
        return MediaQuery(
          data: mediaQuery.copyWith(textScaler: clampedScaler),
          // v12：任何頁面按住 2 秒 → 語音指令
          child: Stack(
            children: [
              // 最底層：外接鏡頭的預覽（被上面的畫面完全蓋住，使用者看不到；沒有它就拿不到外接鏡頭的畫面）
              CameraHub.instance.overlay(),
              GlobalVoiceTrigger(child: child!),
            ],
          ),
        );
      },
      home: const MainScreen(),
    );
  }
}
