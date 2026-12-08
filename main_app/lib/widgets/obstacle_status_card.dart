import './zh.dart';
import 'package:flutter/material.dart';

import '../models/obstacle_model.dart';
import '../theme/app_theme.dart';

/// 主畫面常駐顯示的避障狀態卡片。
/// alertLevel 越高（越危險）用色與文字越明顯，但絕不單靠顏色傳達（同時給文字說明）。
class ObstacleStatusCard extends StatelessWidget {
  final ObstacleModel obstacle;

  /// v13：避障系統是否已接上。false 時只顯示「尚未啟動」，
  /// 不能顯示「前方暢通」（沒有偵測就說暢通會讓使用者誤以為安全）。
  final bool active;

  /// active＝false 時顯示的文字（例如「鏡頭未連接，避障暫時無法使用」）
  final String inactiveText;

  const ObstacleStatusCard({
    super.key,
    required this.obstacle,
    this.active = true,
    this.inactiveText = '避障功能尚未啟動',
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final level = obstacle.alertLevel;

    final Color statusColor;
    final IconData statusIcon;
    final String statusText;

    if (!active) {
      statusColor = Colors.grey.shade700;
      statusIcon = Icons.visibility_off;
      statusText = inactiveText;
    } else if (!obstacle.hasObstacle) {
      statusColor = Colors.green.shade700;
      statusIcon = Icons.check_circle;
      statusText = '前方暢通';
    } else {
      statusColor = level <= 2 ? colorScheme.error : Colors.orange.shade800;
      statusIcon = Icons.warning_rounded;
      final direction = obstacle.direction?.spokenLabel ?? '前方';
      final objectType = obstacle.objectType ?? '障礙物';
      final distance = obstacle.distanceCm;
      statusText = distance != null
          ? '$direction偵測到$objectType，距離約 $distance 公分'
          : '$direction偵測到$objectType';
    }

    // v13：不用 liveRegion。真正的避障警告由我們自己的語音＋震動負責
    // （安全警告不能排在 TalkBack 後面），這張卡片只是畫面狀態。
    return Semantics(
      attributedLabel: zhLabel('避障狀態：$statusText'),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(A11yDimens.spacingL),
        decoration: BoxDecoration(
          color: statusColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: statusColor, width: 2),
        ),
        child: ExcludeSemantics(
          child: Row(
            children: [
              Icon(statusIcon, color: statusColor, size: 40),
              const SizedBox(width: A11yDimens.spacingM),
              Expanded(
                child: ZhText(
                  statusText,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: statusColor,
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
