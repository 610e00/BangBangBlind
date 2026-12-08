import './zh.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 用於主畫面快速功能鍵（人臉辨識、紅綠燈、導航、緊急求助等）
/// - 尺寸符合 A11yDimens.primaryActionTarget（88dp），比一般按鈕大，方便 TalkBack 使用者選取
/// - semanticLabel 提供完整語意描述，不能只靠 icon + 短文字
/// - onTap 用單擊即可觸發，不需要多指手勢
class AccessibleActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String semanticHint;
  final VoidCallback onTap;
  final Color? color;

  const AccessibleActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.semanticHint,
    required this.onTap,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ?? Theme.of(context).colorScheme.primary;

    // v13：整張按鈕只產生「一個」語意節點（excludeSemantics），
    // TalkBack 摸到時會唸「這是誰，按鈕，啟動人臉辨識…」，
    // 不再出現只唸「按鈕」的情況（原本的寫法會多出一個沒有名字的 InkWell 節點）。
    return Semantics(
      container: true,
      button: true,
      attributedLabel: zhLabel(label),
      // v16：不再唸說明文字，TalkBack 只說「名稱，按鈕」（semanticHint 參數保留相容，不使用）
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: effectiveColor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            // v15：填滿被分配到的空間（外面用 Expanded 平均分配），圖示與文字放大
            width: double.infinity,
            height: double.infinity,
            padding: const EdgeInsets.all(A11yDimens.spacingM),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ExcludeSemantics(
                    child: Icon(icon, size: 72, color: effectiveColor),
                  ),
                  const SizedBox(height: 12),
                  ExcludeSemantics(
                    child: ZhText(
                      label,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: effectiveColor,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
