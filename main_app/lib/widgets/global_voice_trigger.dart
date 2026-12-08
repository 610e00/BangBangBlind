import 'dart:async';

import 'package:flutter/widgets.dart';

import '../services/voice_command_router.dart';

/// 全域語音入口（v12 新增）：在 App 任何頁面「單指按住螢幕 2 秒不動」就開始聽指令。
/// 放在 MaterialApp.builder 最外層，所以每個頁面都有效。
/// 手指移動超過 40 像素（正常捲動、拖曳）或多指，都會取消，避免誤觸。
///
/// 注意：開著 TalkBack 時，系統會接管觸控，這個手勢收不到，
/// 請改用「長按音量上鍵」（MainActivity 原生處理）。
class GlobalVoiceTrigger extends StatefulWidget {
  final Widget child;
  const GlobalVoiceTrigger({super.key, required this.child});

  @override
  State<GlobalVoiceTrigger> createState() => _GlobalVoiceTriggerState();
}

class _GlobalVoiceTriggerState extends State<GlobalVoiceTrigger> {
  static const _holdTime = Duration(seconds: 2);
  Timer? _timer;
  Offset? _start;
  int _pointers = 0;

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _start = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        _pointers++;
        if (_pointers == 1) {
          _start = e.position;
          _timer = Timer(_holdTime, () {
            _cancel();
            VoiceCommandRouter.activate();
          });
        } else {
          _cancel();
        }
      },
      onPointerMove: (e) {
        final s = _start;
        if (s != null && (e.position - s).distance > 40) _cancel();
      },
      onPointerUp: (_) {
        _pointers = (_pointers - 1).clamp(0, 10);
        _cancel();
      },
      onPointerCancel: (_) {
        _pointers = (_pointers - 1).clamp(0, 10);
        _cancel();
      },
      child: widget.child,
    );
  }
}
