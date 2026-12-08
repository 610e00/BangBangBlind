import '../widgets/zh.dart';
import 'package:flutter/material.dart';

import '../face/who_is_this_screen.dart';
import '../obstacle/obstacle_runner.dart';
import '../services/camera_hub.dart';
import '../services/keep_alive.dart';
import '../services/navigation_session.dart';
import '../theme/app_theme.dart';
import '../widgets/a11y_tap.dart';
import '../widgets/accessible_action_button.dart';
import '../widgets/obstacle_status_card.dart';
import 'camera_view_screen.dart';
import 'emergency_screen.dart';
import 'navigation_screen.dart';
import 'settings_screen.dart';
import 'traffic_light_screen.dart';

/// 主畫面模組。
/// App 開啟後自動連線避障串流（目前接的是 MockObstacleService 假資料，
/// 之後組員後端做好後，只要把這裡換成真的 WebSocket 實作即可，
/// 畫面與其他程式碼完全不用動）。
class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  // v13：移除避障「假資料」（MockObstacleService 每 2 秒亂跳）。
  // 避障接進 App 之前，卡片只顯示「避障功能尚未啟動」。
  // 之後接真的避障時：在這裡訂閱真實 ObstacleService，並把 active 改成 true。

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const ZhText('AI之眼幫幫盲'),
        actions: [
          A11yTap(
            label: '設定',
            hint: '進入設定頁面，管理緊急聯絡人與語音設定',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
            child: IconButton(
              iconSize: 36,
              icon: const Icon(Icons.settings),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(A11yDimens.spacingM),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 常駐避障狀態，畫面最上方最先被 TalkBack 讀到
              ListenableBuilder(
                listenable: Listenable.merge([ObstacleRunner.instance, CameraHub.instance]),
                builder: (context, _) {
                  final r = ObstacleRunner.instance;
                  final camOk = CameraHub.instance.isOpen;
                  return ObstacleStatusCard(
                    obstacle: r.model,
                    // 鏡頭沒接上或避障暫停時，不能顯示「前方暢通」
                    active: r.running && camOk && !r.suspended,
                    inactiveText: !r.running
                        ? '避障功能尚未啟動'
                        : (r.suspended ? '避障暫停中' : '鏡頭未連接，避障暫時無法使用'),
                  );
                },
              ),
              const SizedBox(height: 8.0),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const CameraViewScreen()),
                ),
                icon: const Icon(Icons.videocam),
                label: const ZhText('顯示鏡頭畫面'),
              ),
              // v16：導航進行中時，主畫面顯示一條提示，可直接停止或回到導航頁
              ListenableBuilder(
                listenable: NavigationSession.instance,
                builder: (context, _) {
                  final nav = NavigationSession.instance;
                  if (!nav.isNavigating) return const SizedBox.shrink();
                  final name = nav.destinationName ?? nav.destinationText ?? '';
                  return Padding(
                    padding: const EdgeInsets.only(top: A11yDimens.spacingM),
                    child: Card(
                      child: ListTile(
                        leading: const Icon(Icons.navigation),
                        title: ZhText('導航中：$name'),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const NavigationScreen()),
                        ),
                        trailing: TextButton(
                          onPressed: () => NavigationSession.instance.stop(announce: true),
                          child: const ZhText('停止導航'),
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: A11yDimens.spacingM),
              Semantics(
                header: true,
                child: ZhText(
                  '快速功能',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
              ),
              const SizedBox(height: A11yDimens.spacingM),
              // v15：四顆按鈕平均分配剩下的空間（保留邊界與彼此間距）。
              // 排列：左上 帶我去、右上 可以過馬路嗎、左下 這是誰、右下 緊急求助
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(
                            child: AccessibleActionButton(
                              icon: Icons.navigation,
                              label: '帶我去',
                              semanticHint: '語音輸入目的地，開始逐步語音導航',
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const NavigationScreen(),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: A11yDimens.spacingM),
                          Expanded(
                            child: AccessibleActionButton(
                              icon: Icons.traffic,
                              label: '可以過馬路嗎',
                              semanticHint: '辨識前方行人號誌，判斷是否安全通行',
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const TrafficLightScreen(),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: A11yDimens.spacingM),
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(
                            child: AccessibleActionButton(
                              icon: Icons.face_retouching_natural,
                              label: '這是誰',
                              semanticHint: '啟動人臉辨識，辨識前方的人是否為熟人',
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const WhoIsThisScreen(),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: A11yDimens.spacingM),
                          Expanded(
                            child: AccessibleActionButton(
                              icon: Icons.sos,
                              label: '緊急求助',
                              semanticHint: '點兩下進入緊急求助，可通知緊急聯絡人',
                              color: Theme.of(context).colorScheme.error,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const EmergencyScreen(),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
