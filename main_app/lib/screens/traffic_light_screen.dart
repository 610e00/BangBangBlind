import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../traffic/traffic_session.dart';
import '../widgets/a11y_tap.dart';
import '../widgets/zh.dart';

/// 「可以過馬路嗎」畫面(2026-11-04 改版)。
/// 進入畫面就自動開鏡頭,在手機上連續辨識行人號誌(不連網、不需要後端),並依用詞檔播報。
/// 播報只描述「看到什麼」,不代表可以安全通行;過馬路前仍請注意周遭。
/// 舊版(拍照上傳後端)已備份為 traffic_light_screen.dart.bak_before_offline。
class TrafficLightScreen extends StatefulWidget {
  const TrafficLightScreen({super.key});

  @override
  State<TrafficLightScreen> createState() => _TrafficLightScreenState();
}

class _TrafficLightScreenState extends State<TrafficLightScreen> {
  final TrafficSession _session = TrafficSession();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _session.start());
  }

  @override
  void dispose() {
    _session.stop();
    _session.dispose();
    super.dispose();
  }

  Future<void> _restart() async {
    await _session.restart();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(leading: const ZhBackButton(), title: const ZhText('可以過馬路嗎')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(A11yDimens.spacingL),
          child: ListenableBuilder(
            listenable: _session,
            builder: (context, _) {
              final s = _session.state;
              final running = s == TrafficUiState.preparing ||
                  s == TrafficUiState.checking ||
                  s == TrafficUiState.red ||
                  s == TrafficUiState.green ||
                  s == TrafficUiState.multiple ||
                  s == TrafficUiState.none;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _StatusCard(state: s, text: _session.statusText),
                  const SizedBox(height: A11yDimens.spacingL),
                  const ZhText('提醒：這是輔助資訊，過馬路前仍請留意周遭車輛與聲音。'),
                  const Spacer(),
                  Semantics(
                    button: true,
                    attributedLabel: zhLabel(running ? '重新確認號誌' : '開始確認號誌'),
                    child: SizedBox(
                      height: A11yDimens.primaryActionTarget,
                      child: ElevatedButton.icon(
                        onPressed: s == TrafficUiState.preparing ? null : _restart,
                        icon: const Icon(Icons.refresh),
                        label: ZhText(running ? '重新確認' : '再確認一次'),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  final TrafficUiState state;
  final String text;

  const _StatusCard({required this.state, required this.text});

  @override
  Widget build(BuildContext context) {
    final Color color;
    final IconData icon;
    switch (state) {
      case TrafficUiState.red:
        color = Theme.of(context).colorScheme.error;
        icon = Icons.cancel;
        break;
      case TrafficUiState.green:
        color = Colors.green.shade700;
        icon = Icons.check_circle;
        break;
      case TrafficUiState.multiple:
        color = Colors.orange.shade800;
        icon = Icons.warning_rounded;
        break;
      case TrafficUiState.unavailable:
        color = Theme.of(context).colorScheme.error;
        icon = Icons.error_outline;
        break;
      default:
        color = Colors.grey.shade700;
        icon = Icons.help_outline;
    }
    // 語音由播報服務負責;這裡不設 liveRegion,避免 TalkBack 與播報重複念
    return Semantics(
      attributedLabel: zhLabel(text),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(A11yDimens.spacingL),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color, width: 2),
        ),
        child: ExcludeSemantics(
          child: Row(
            children: [
              Icon(icon, color: color, size: 40),
              const SizedBox(width: A11yDimens.spacingM),
              Expanded(
                child: ZhText(
                  text,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
