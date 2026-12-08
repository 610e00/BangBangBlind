import 'package:flutter/material.dart';

import '../services/camera_hub.dart';
import '../theme/app_theme.dart';
import '../widgets/a11y_tap.dart';
import '../widgets/zh.dart';

/// 顯示目前鏡頭畫面（給明眼的協助者看；有外接鏡頭顯示外接，沒有就是手機鏡頭）。
/// 不會重新開鏡頭，只是顯示避障正在使用的那支鏡頭。
class CameraViewScreen extends StatelessWidget {
  const CameraViewScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final hub = CameraHub.instance;
    return Scaffold(
      appBar: AppBar(leading: const ZhBackButton(), title: const ZhText('鏡頭畫面')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(A11yDimens.spacingM),
          child: ListenableBuilder(
            listenable: hub,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ZhText(
                  hub.isOpen ? '鏡頭畫面' : '鏡頭尚未開啟',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: A11yDimens.spacingM),
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 4 / 3,
                      child: hub.isOpen
                          ? hub.buildPreview()
                          : const ColoredBox(color: Colors.black12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
