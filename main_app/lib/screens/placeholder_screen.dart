import 'package:flutter/material.dart';

/// 通用佔位頁面。之後實作對應模組時直接替換掉這個 route 即可，
/// main_screen.dart 不需要改動導覽邏輯。
class PlaceholderScreen extends StatelessWidget {
  final String title;

  const PlaceholderScreen({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: Semantics(
          label: '$title功能開發中',
          child: ExcludeSemantics(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.construction, size: 48),
                const SizedBox(height: 12),
                Text(
                  '$title功能開發中',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
