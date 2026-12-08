import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/audio_priority_service.dart';
import '../services/frame_source.dart';
import '../theme/app_theme.dart';
import '../widgets/a11y_tap.dart';
import '../widgets/zh.dart';
import 'face_flow.dart';
import 'familiar_people_screen.dart';

/// 「這是誰」畫面（v19 自動開始、v20 加上鏡頭畫面）。
///
/// 開啟邏輯：進入畫面（按鈕或說「這是誰」）就自動開始 ——
///   自動選鏡頭（有外接鏡頭用外接，沒有用手機後鏡頭）→ 說「請把鏡頭對著對方的臉，保持不動」
///   → 連拍最多 4 張 → 兩張認成同一個人才說「這是○○」→ 否則「可能是…」「不認識」。
/// 畫面上會顯示：即時鏡頭畫面，以及「辨識用的畫面」（系統實際拍下送去辨識的那一張）。
/// 離開畫面一定關閉鏡頭。
class WhoIsThisScreen extends StatefulWidget {
  const WhoIsThisScreen({super.key});

  @override
  State<WhoIsThisScreen> createState() => _WhoIsThisScreenState();
}

class _WhoIsThisScreenState extends State<WhoIsThisScreen> {
  FrameSource? _source;
  final _flow = FaceRecognitionFlow();

  bool _busy = false;
  String _status = '準備中…';
  Uint8List? _lastFrame;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    // v21：離開畫面時立刻停止還沒唸完的語音
    AudioPriorityService().stop();
    _source?.stop();
    FaceRecognitionFlow.log.flush();
    super.dispose();
  }

  /// 選好並開啟鏡頭；外接鏡頭失敗時自動改用手機鏡頭
  Future<bool> _openCamera() async {
    await _source?.stop();
    var src = await FrameSource.auto();
    if (mounted) setState(() => _source = src); // 先把預覽放上畫面（外接鏡頭需要）
    try {
      await src.start();
    } catch (e) {
      if (src is! PhoneCameraFrameSource) {
        try {
          await src.stop();
        } catch (_) {}
        src = FrameSource.phone();
        if (mounted) setState(() => _source = src);
        try {
          await src.start();
        } catch (e2) {
          _fail(friendlyCameraError(e2));
          return false;
        }
      } else {
        _fail(friendlyCameraError(e));
        return false;
      }
    }
    if (mounted) setState(() {});
    return true;
  }

  void _fail(String msg) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = msg;
    });
    AudioPriorityService().speak(msg, priority: 3);
  }

  int _runId = 0; // v23：離開這一頁（例如去熟人管理）時加 1，舊的辨識流程就作廢、不再說話

  Future<void> _run() async {
    if (_busy) return;
    final id = ++_runId;
    setState(() {
      _busy = true;
      _status = '正在開啟鏡頭…';
      _lastFrame = null;
    });

    if (!await _openCamera()) return;
    final src = _source!;

    // 不等語音唸完，鏡頭一開就拍（簡短提示和拍照同時進行）
    if (!mounted || id != _runId) return;
    AudioPriorityService().speak('請對著對方的臉', priority: 3);
    setState(() => _status = '辨識中…');

    final r = await _flow.run(
      src,
      onFrame: (f) {
        if (mounted) setState(() => _lastFrame = f);
      },
    );
    if (!mounted || id != _runId) return;
    setState(() {
      _busy = false;
      _status = r.spokenText;
    });
    AudioPriorityService().speak(r.spokenText, priority: 3);
  }

  Future<void> _openManage() async {
    // v23：去熟人管理前，先停掉這一頁還在進行的辨識與語音
    _runId++;
    AudioPriorityService().stop();
    try {
      await _source?.stop();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _busy = false;
        _status = '已停止。再按一次「再辨識一次」就可以重新開始';
      });
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const FamiliarPeopleScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final src = _source;
    return Scaffold(
      appBar: AppBar(
        leading: const ZhBackButton(),
        title: const ZhText('這是誰'),
        actions: [
          A11yTap(
            label: '熟人管理',
            onTap: _openManage,
            child: IconButton(
              iconSize: 36,
              icon: const Icon(Icons.group),
              onPressed: _openManage,
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(A11yDimens.spacingM),
          child: SingleChildScrollView(
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 結果已由語音播報，這裡不設 liveRegion，避免 TalkBack 重複唸一次
              Semantics(
                attributedLabel: zhLabel(_status),
                child: ExcludeSemantics(
                  child: ZhText(
                    _status,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
              ),
              if (_busy) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
              ],
              const SizedBox(height: 8),
              ExcludeSemantics(
                child: ZhText(
                  '鏡頭畫面',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              AspectRatio(
                aspectRatio: 4 / 3,
                child: ExcludeSemantics(
                  child: src == null
                      ? const ColoredBox(color: Colors.black12)
                      : src.buildPreview(),
                ),
              ),
              if (_lastFrame != null) ...[
                const SizedBox(height: 8),
                ExcludeSemantics(
                  child: ZhText(
                    '辨識用的畫面（系統實際拍下的這一張）',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                SizedBox(
                  height: 120,
                  child: ExcludeSemantics(
                    child: Image.memory(_lastFrame!, fit: BoxFit.contain),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              A11yTap(
                label: _busy ? '辨識中' : '再辨識一次',
                onTap: _busy ? () {} : _run,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _run,
                  icon: const Icon(Icons.face_retouching_natural, size: 36),
                  label: ZhText(_busy ? '辨識中…' : '再辨識一次'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(
                      A11yDimens.primaryActionTarget,
                    ),
                    textStyle: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
              ),
              const SizedBox(height: A11yDimens.spacingM),
            ],
          ),
          ),
        ),
      ),
    );
  }
}
