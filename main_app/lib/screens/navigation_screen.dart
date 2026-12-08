import '../widgets/a11y_tap.dart';
import '../widgets/zh.dart';
import 'package:flutter/material.dart';

import '../models/feature_models.dart';
import '../services/announcer.dart';
import '../services/choice_parser.dart';
import '../services/audio_priority_service.dart';
import '../services/http_navigation_service.dart';
import '../services/location_helper.dart';
import '../services/navigation_session.dart';
import '../services/place_search_service.dart';
import '../services/user_settings.dart';
import '../services/voice_command_router.dart';
import '../services/voice_input_service.dart';
import '../theme/app_theme.dart';

/// v21：候選地點選擇時，每一輪「每個候選唸完後聽幾秒」，最多重複幾輪就放棄。想調整改這兩行。
const int kChoiceRounds = 2;
const Duration kChoiceGapListen = Duration(seconds: 4);
const Duration kChoiceEndListen = Duration(seconds: 8);

/// 語音導航模組畫面。
/// 對應文件裡的「語音導航模組」：接收使用者語音輸入的目的地，
/// 呼叫導航模組取得路線後，逐步語音播報路口指引。
///
/// 目前文字輸入框是暫時的替代方案（方便先測試 UI 邏輯），
/// 之後接語音辨識模組（Whisper STT）時，把輸入來源換成語音結果即可，
/// 下面呼叫 NavigationService 的邏輯不用改。
class NavigationScreen extends StatefulWidget {
  /// v12：由全域語音「帶我去 X」開啟時帶入的目的地，畫面一開就自動開始確認地點
  final String? initialQuery;

  const NavigationScreen({super.key, this.initialQuery});

  @override
  State<NavigationScreen> createState() => _NavigationScreenState();
}

class _NavigationScreenState extends State<NavigationScreen> {
  final _destinationController = TextEditingController();
  final _audio = AudioPriorityService();

  // v16：導航狀態改放在全 App 共用的 NavigationSession，離開這一頁導航不會停止
  final _session = NavigationSession.instance;
  NavigationModel? get _currentStep => _session.currentStep;
  bool get _isNavigating => _session.isNavigating;
  String? get _errorMessage => _session.errorMessage;
  String? get _etaText => _session.etaText;
  String? get _destinationName => _session.destinationName;
  String? get _lastGuidance => _session.lastGuidance;

  final _placeSearch = PlaceSearchService();

  /// 有疑慮時列給使用者選的候選地點（有值時畫面顯示選單）
  List<PlaceCandidate>? _choices;
  bool _searching = false;

  // v21：候選地點的語音選擇流程
  int _choiceSession = 0; // 每次加 1 就代表舊的流程作廢
  int _dialogRunning = 0;
  int? _readingIndex; // 剛唸完的候選編號（說「這個」就是選它）

  @override
  void initState() {
    super.initState();
    // 已接上組員的真實後端（見 services/api_config.dart 設定網址）。
    // 若要先測試 UI、不想開後端伺服器，改成 MockNavigationService() 即可。
    _session.addListener(_onSession);
    if (_session.isNavigating && _session.destinationText != null) {
      _destinationController.text = _session.destinationText!;
    }
    // v12：註冊語音處理（候選地點時說「第二個」、導航中說「帶我去別的地方」）
    VoiceCommandRouter.screenHandler = _handleVoice;
    final q = widget.initialQuery;
    if (q != null && q.trim().isNotEmpty) {
      _destinationController.text = q.trim();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startNavigation();
      });
    }
  }

  @override
  void dispose() {
    if (VoiceCommandRouter.screenHandler == _handleVoice) {
      VoiceCommandRouter.screenHandler = null;
    }
    _session.removeListener(_onSession);
    // v16：離開這一頁不再停止導航；只在候選清單還在唸時才停掉那段語音
    if (_choices != null) {
      _choiceSession++;
      VoiceCommandRouter.suppressManual = false;
      VoiceInputService.instance.cancel();
      _audio.stop();
    }
    _destinationController.dispose();
    super.dispose();
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  /// 2026-10-28：開始導航前先確認地點。
  /// specific=true：從「常用地點」出發，使用者指定的就是那一間，不換成最近的。
  Future<void> _startNavigation({bool specific = false}) async {
    var destination = _destinationController.text.trim();
    if (destination.isEmpty || _searching) return;

    // v16：說／打的是「常用目的地」的稱呼（例如「小七」）時，直接用你設定的那一個地點，
    // 不另外搜尋（不然會被當成一般店名，導到最近的 7-11）。語音辨識常把 7 寫成數字，所以比對前先統一。
    // 「我家／家裡／我的家」都視為「家」（只有整句剛好是這樣才算，「全家」「大家樂」不算）
    String norm(String t) {
      final x = t.replaceAll(' ', '').replaceAll('7', '七');
      return RegExp(r'^(?:我)?(?:的)?家(?:裡)?$').hasMatch(x) ? '家' : x;
    }
    if (!specific) {
      final q = norm(destination);
      for (final d in UserSettings.instance.quickDestinations) {
        final n = norm(d.name);
        // 名稱只有一個字（例如「家」）時要整句完全相同，否則「全家」會被當成回家
        final hit = n.length <= 1 ? q == n : (q == n || q.contains(n));
        if (n.isNotEmpty && hit) {
          destination = d.address;
          specific = true;
          break;
        }
      }
    }

    setState(() {
      _searching = true;
      _choices = null;
    });

    PlaceCandidate? place;
    final position = await LocationHelper.currentPositionOrNull();
    if (position != null) {
      final result = await _placeSearch.search(
        destination,
        position: position,
        specific: specific,
      );
      if (!mounted) return;
      if (result.mode == 'resolved' && result.candidates.isNotEmpty) {
        place = result.candidates.first;
        // 明確的結果也把搜尋欄換成精準地點，讓使用者看到實際目的地
        final p0 = result.candidates.first;
        _destinationController.text =
            p0.address.isEmpty ? p0.name : '${p0.name}（${p0.address}）';
      } else if (result.mode == 'choose' && result.candidates.length > 1) {
        // 有疑慮：唸出候選，請使用者選或補充描述
        setState(() {
          _searching = false;
          _choices = result.candidates;
        });
        _runChoiceDialog(result.candidates);
        return;
      }
    }
    if (!mounted) return;
    setState(() => _searching = false);
    _beginNavigation(destination, place);
  }

  // ───────── v21：候選地點的語音選擇 ─────────
  // App 自己一直開著麥克風等你回答，不用再長按。流程：
  //   唸一個候選 → 聽幾秒 → 唸下一個 → 聽幾秒 … → 最後多聽一陣子 → 重複（最多 kChoiceRounds 輪）
  // 你可以在任何空檔直接說：第幾個／最近的／第二近的／大約三百公尺的／店名／都不是。
  // 為什麼不是「邊唸邊聽」：手機喇叭唸的聲音會被麥克風收進去，
  // 會把 App 自己唸的「第一個大樹藥局」當成你的回答，所以唸的時候不開麥克風。

  bool _choiceActive(int s) => mounted && _choices != null && s == _choiceSession;

  /// 唸一句並大約等它唸完（TTS 套件本身不會等）
  Future<void> _speakWait(String text) async {
    await _audio.speak(text, priority: 3);
    final rate = UserSettings.instance.speechRate.clamp(0.2, 1.0);
    final ms = (600 + text.length * 260 * (0.5 / rate)).round();
    await Future<void>.delayed(Duration(milliseconds: ms.clamp(700, 12000)));
  }

  Future<void> _runChoiceDialog(List<PlaceCandidate> cs) async {
    final s = ++_choiceSession;
    _dialogRunning++;
    VoiceCommandRouter.suppressManual = true;
    try {
      await _speakWait('找到${cs.length}個地點。每唸完一個會震一下，'
          '震動後說「這個」或第幾個，或說都不是。');
      for (var round = 0; round < kChoiceRounds; round++) {
        for (var i = 0; i < cs.length; i++) {
          if (!_choiceActive(s)) return;
          final c = cs[i];
          _readingIndex = i;
          await _speakWait('第${i + 1}個，${c.name}'
              '${c.distanceText != null ? '，距離${c.distanceText}' : ''}');
          if (!await _choiceListen(s, cs, kChoiceGapListen)) return;
        }
        if (!_choiceActive(s)) return;
        if (!await _choiceListen(s, cs, kChoiceEndListen)) return;
        if (round < kChoiceRounds - 1 && _choiceActive(s)) {
          await _speakWait('還在等你選擇，我再說一次。');
        }
      }
      if (_choiceActive(s)) {
        setState(() => _choices = null);
        Announcer.say('沒有收到選擇，已取消。需要的話，請再說一次要去哪裡', priority: 3);
      }
    } finally {
      _dialogRunning--;
      _readingIndex = null;
      VoiceCommandRouter.suppressManual = _dialogRunning > 0;
    }
  }

  /// 聽一次並處理。回傳 true＝繼續流程；false＝流程結束（已選好、已取消、或出錯）
  Future<bool> _choiceListen(int s, List<PlaceCandidate> cs, Duration d) async {
    if (!_choiceActive(s)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!_choiceActive(s)) return false;
    VoiceCommandRouter.buzz([0, 80]); // 很短的一下：現在可以說
    final heard = await VoiceInputService.instance.listenOnce(
      listenFor: d,
      pauseFor: const Duration(milliseconds: 1500),
    );
    if (!_choiceActive(s)) return false;
    if (heard == null) {
      final e = VoiceInputService.instance.lastError ?? '';
      if (e.contains('permission') ||
          e.contains('network') ||
          e.contains('no_recognizer') ||
          e.contains('language')) {
        await Announcer.say(
            '${VoiceInputService.instance.describeLastError()}。也可以直接點選畫面上的地點',
            priority: 3);
        return false;
      }
      return true; // 單純沒說話，繼續下一個
    }
    final r = ChoiceParser.parse(heard, cs, current: _readingIndex);
    if (r.index != null) {
      _choiceSession++;
      await _chooseCandidate(cs[r.index!]);
      return false;
    }
    if (r.noneOfThese) {
      _choiceSession++;
      setState(() => _choices = null);
      await _audio.stop();
      await _askNewDestination();
      return false;
    }
    if (r.newQuery != null) {
      _choiceSession++;
      _audio.stop();
      _destinationController.text = r.newQuery!;
      _startNavigation(); // 會開新的選擇流程或直接導航
      return false;
    }
    return true; // 沒聽懂，繼續
  }

  /// 說「都不是」之後：直接問要去哪裡並聽一次
  Future<void> _askNewDestination() async {
    VoiceCommandRouter.suppressManual = true;
    try {
      await _speakWait('好的，請說要去哪裡');
      if (!mounted) return;
      VoiceCommandRouter.buzz([0, 80]);
      var heard = await VoiceInputService.instance.listenOnce();
      if (!mounted) return;
      if (heard == null) {
        // 沒聽到：自動再聽一次，不用重新觸發
        await _speakWait('沒聽清楚，請再說一次');
        if (!mounted) return;
        VoiceCommandRouter.buzz([0, 80]);
        heard = await VoiceInputService.instance.listenOnce();
        if (!mounted) return;
      }
      if (heard == null) {
        Announcer.say('還是沒有聽到，請稍後再試', priority: 3);
        return;
      }
      final d = VoiceCommandRouter.parseDestination(heard) ??
          heard.replaceAll(' ', '');
      _destinationController.text = d;
    } finally {
      VoiceCommandRouter.suppressManual = _dialogRunning > 0;
    }
    if (mounted) _startNavigation();
  }

  /// v12：全域語音交給本頁優先處理。回傳 true＝本頁已處理。
  /// - 候選清單出現時：說「第二個」「都不是」
  /// - 其他時候說「帶我去 X」：換目的地（先停掉目前的導航）
  Future<bool> _handleVoice(String heard) async {
    if (!mounted) return false;
    final choices = _choices;
    if (choices != null) {
      final pre = ChoiceParser.parse(heard, choices, current: _readingIndex);
      if (pre.index != null) {
        await _chooseCandidate(choices[pre.index!]);
        return true;
      }
      final n = VoiceInputService.parseChoice(heard, choices.length);
      if (n == null) {
        // 也許是新的目的地描述
        final d = VoiceCommandRouter.parseDestination(heard);
        if (d == null) {
          Announcer.say('沒聽懂「$heard」，請說第幾個，例如第二個', priority: 3);
          return true;
        }
        _destinationController.text = d;
        await _startNavigation();
        return true;
      }
      if (n == 0) {
        setState(() => _choices = null);
        await _askNewDestination();
      } else {
        await _chooseCandidate(choices[n - 1]);
      }
      return true;
    }
    final d = VoiceCommandRouter.parseDestination(heard);
    if (d != null) {
      if (_isNavigating) _stopNavigation();
      _destinationController.text = d;
      await _startNavigation();
      return true;
    }
    return false;
  }

  Future<void> _chooseCandidate(PlaceCandidate c) async {
    // 2026-10-29：使用者一選定，立刻停掉還在唸的候選清單。
    // 否則清單語音（等級3）還在播時，導航語音（等級5）會被規則直接捨棄，
    // 造成「選了之後還繼續唸完剩下選項、也沒說出導航」。
    _choiceSession++;
    VoiceInputService.instance.cancel();
    await _audio.stop();
    if (!mounted) return;
    // 搜尋欄改顯示較精準的地點（店名＋地址），讓使用者知道實際去哪
    _destinationController.text =
        c.address.isEmpty ? c.name : '${c.name}（${c.address}）';
    setState(() => _choices = null);
    _beginNavigation(c.name, c);
  }

  void _beginNavigation(String destination, PlaceCandidate? place) {
    _audio.resetState(); // v24：清掉可能卡住的播報狀態，確保導航語音會響
    _session.begin(destination, place);
  }

  void _stopNavigation() => _session.stop();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(leading: const ZhBackButton(), title: const ZhText('帶我去')),
      body: SafeArea(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(A11yDimens.spacingM),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _destinationController,
                enabled: !_isNavigating,
                style: Theme.of(context).textTheme.bodyLarge,
                decoration: const InputDecoration(
                  label: ZhText('目的地'),
                  hint: ZhText('例如：台北車站'),
                  border: OutlineInputBorder(),
                ),
              ),
              if (!_isNavigating &&
                  UserSettings.instance.quickDestinations.isNotEmpty) ...[
                const SizedBox(height: A11yDimens.spacingM),
                // 常用目的地（在「設定」新增）：點一下就直接開始導航
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final d in UserSettings.instance.quickDestinations)
                      ActionChip(
                        avatar: const Icon(Icons.place, size: 20),
                        label: ZhText('前往${d.name}'),
                        onPressed: () {
                          _destinationController.text = d.address;
                          _startNavigation(specific: true);
                        },
                      ),
                  ],
                ),
              ],
              if (_searching) ...[
                const SizedBox(height: A11yDimens.spacingM),
                Semantics(
                  attributedLabel: zhLabel('正在確認地點'),
                  child: const LinearProgressIndicator(),
                ),
              ],
              if (_choices != null) ...[
                const SizedBox(height: A11yDimens.spacingM),
                Semantics(
                  header: true,
                  child: ZhText('請選擇要去的地方',
                      style: Theme.of(context).textTheme.titleLarge),
                ),
                for (var i = 0; i < _choices!.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: SizedBox(
                      height: A11yDimens.primaryActionTarget,
                      child: OutlinedButton(
                        onPressed: () => _chooseCandidate(_choices![i]),
                        child: ZhText(
                          '第${i + 1}個，${_choices![i].name}'
                          '${_choices![i].distanceText != null ? '，距離${_choices![i].distanceText}' : ''}'
                          '\n${_choices![i].address}',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                TextButton(
                  onPressed: () {
                    _choiceSession++;
                    VoiceInputService.instance.cancel();
                    _audio.stop();
                    setState(() => _choices = null);
                  },
                  child: const ZhText('都不是，我再描述一下'),
                ),
              ],
              const SizedBox(height: A11yDimens.spacingM),
              SizedBox(
                height: A11yDimens.primaryActionTarget,
                child: ElevatedButton(
                  onPressed: _isNavigating
                      ? _stopNavigation
                      : (_searching ? null : () => _startNavigation()),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _isNavigating
                        ? Theme.of(context).colorScheme.error
                        : null,
                  ),
                  child: ZhText(_isNavigating ? '停止導航' : '開始導航'),
                ),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: A11yDimens.spacingM),
                ZhText(
                  '導航發生錯誤：$_errorMessage',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: A11yDimens.spacingL),
              if (_currentStep != null)
                _NavigationStepCard(
                  step: _currentStep!,
                  etaText: _etaText,
                  destinationName: _destinationName,
                ),
              if (_lastGuidance != null && _isNavigating) ...[
                const SizedBox(height: A11yDimens.spacingM),
                ExcludeSemantics(
                  child: ZhText(
                    '方向提示：$_lastGuidance',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _NavigationStepCard extends StatelessWidget {
  final NavigationModel step;
  final String? etaText;
  final String? destinationName;

  const _NavigationStepCard({
    required this.step,
    this.etaText,
    this.destinationName,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final statusColor = step.arrived ? Colors.green.shade700 : colorScheme.primary;

    final distanceText = step.arrived
        ? '已抵達目的地'
        : '距離下個路口約 ${(step.distanceToNextCm / 100).toStringAsFixed(0)} 公尺';

    // 這兩個只在導航剛開始時才有值，之後畫面上會一直顯示同一份內容
    final destinationLine =
        destinationName != null ? '導航地點：$destinationName' : null;
    final etaLine = etaText != null && !step.arrived ? '預計 $etaText 後抵達' : null;

    final semanticsLabel = [
      step.instruction,
      distanceText,
      if (destinationLine != null) destinationLine,
      if (etaLine != null) etaLine,
    ].join('。');

    // v12：不再用 liveRegion。導航語音已由統一播報（Announcer）負責，
    // 再加 liveRegion 會變成同一句被唸兩次、而且和 TalkBack 搶話。
    return Semantics(
      attributedLabel: zhLabel(semanticsLabel),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(A11yDimens.spacingL),
        decoration: BoxDecoration(
          color: statusColor.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: statusColor, width: 2),
        ),
        child: ExcludeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    step.arrived ? Icons.flag : Icons.directions_walk,
                    color: statusColor,
                    size: 32,
                  ),
                  const SizedBox(width: A11yDimens.spacingM),
                  Expanded(
                    child: ZhText(
                      step.instruction,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            color: statusColor,
                          ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ZhText(
                distanceText,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              if (destinationLine != null) ...[
                const SizedBox(height: 4),
                ZhText(
                  destinationLine,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
              if (etaLine != null) ...[
                const SizedBox(height: 4),
                ZhText(
                  etaLine,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
