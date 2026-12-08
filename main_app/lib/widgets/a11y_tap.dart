import './zh.dart';
import 'package:flutter/material.dart';

/// 「整張卡片是一個按鈕」的正確無障礙寫法（v12 新增）。
///
/// 只產生一個語意節點：TalkBack 讀 [label]，點兩下會執行 [onTap]。
/// 取代舊的「Semantics + ExcludeSemantics + ListTile」疊法
/// （那種寫法會有按鈕沒有動作、或重複朗讀的問題）。
class A11yTap extends StatelessWidget {
  final String label;
  final String? hint;
  final VoidCallback onTap;
  final Widget child;

  const A11yTap({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.hint,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      attributedLabel: zhLabel(label),
      // v16：不再唸說明文字（hint 參數保留相容，不使用）
      onTap: onTap,
      excludeSemantics: true,
      child: child,
    );
  }
}

/// 返回鍵（v15 新增）：用繁體中文標記的「返回上一頁」，並加大。
/// 放在 AppBar 的 leading。
class ZhBackButton extends StatelessWidget {
  const ZhBackButton({super.key});

  @override
  Widget build(BuildContext context) {
    return A11yTap(
      label: '返回上一頁',
      onTap: () => Navigator.of(context).maybePop(),
      child: IconButton(
        iconSize: 36,
        icon: const Icon(Icons.arrow_back),
        onPressed: () => Navigator.of(context).maybePop(),
      ),
    );
  }
}
