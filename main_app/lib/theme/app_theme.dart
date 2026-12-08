import 'package:flutter/material.dart';

/// 無障礙相關的共用尺寸常數
class A11yDimens {
  /// WCAG 2.1 (2.5.5) 建議的最小可互動目標尺寸
  static const double minTouchTarget = 48.0;

  /// 重要功能鍵（SOS、開始導航等）建議加大的尺寸
  static const double primaryActionTarget = 88.0;

  static const double spacingM = 16.0;
  static const double spacingL = 24.0;
}

class AppTheme {
  // 主色與背景需維持至少 4.5:1 的文字對比度（WCAG AA）
  static const _primaryColor = Color(0xFF1A5CB8); // 深藍，對比白底約 5.4:1
  static const _dangerColor = Color(0xFFC62828); // 用於等級1/2 警示，不單靠顏色傳達
  static const _backgroundColor = Color(0xFFFFFFFF);
  static const _surfaceColor = Color(0xFFF5F7FA);

  static ThemeData get light {
    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: _primaryColor,
        error: _dangerColor,
      ),
      scaffoldBackgroundColor: _backgroundColor,
      cardColor: _surfaceColor,
      // 字級採用系統可縮放的單位，避免寫死 px 造成低視能使用者無法放大
      textTheme: const TextTheme(
        headlineMedium: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
        titleLarge: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
        bodyLarge: TextStyle(fontSize: 18),
        bodyMedium: TextStyle(fontSize: 16),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(
            A11yDimens.minTouchTarget,
            A11yDimens.minTouchTarget,
          ),
          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
      ),
      appBarTheme: const AppBarTheme(
        centerTitle: true,
        titleTextStyle: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
      ),
    );
  }
}
