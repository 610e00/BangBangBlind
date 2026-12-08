import '../widgets/zh.dart';
import 'package:flutter/material.dart';

import '../models/contact_model.dart';
import '../services/api_config.dart';
import '../services/announcer.dart';
import '../services/audio_priority_service.dart';
import '../services/contact_service.dart';
import '../services/camera_hub.dart';
import '../services/user_settings.dart';
import '../theme/app_theme.dart';
import '../traffic/traffic_debug_screen.dart';
import 'crossing_recorder_screen.dart';
import '../widgets/a11y_tap.dart';

/// 設定頁面模組。
/// 對應文件：緊急聯絡人管理、快速導航設定、語音設定。
///
/// 目前只有「緊急聯絡人」區塊接了真實後端（/api/contact），
/// 其他兩區塊後端還沒有對應模組，先保留 UI 位置，之後有 API 再接。
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _contactService = ContactService();

  List<ContactModel>? _contacts;
  String? _errorMessage; // 只給「載入聯絡人失敗」用
  String? _noticeMessage; // 操作被擋下或失敗的提示（列表照常顯示）
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadContacts();
  }

  Future<void> _loadContacts() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _noticeMessage = null;
    });
    try {
      final contacts = await _contactService.fetchContacts();
      if (!mounted) return;
      setState(() => _contacts = contacts);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// 修改後端電腦網址（2026-10-29）：外出測試連熱點時電腦 IP 會變，在這裡改就好
  Future<void> _editBackendUrl() async {
    final controller = TextEditingController(text: ApiConfig.baseUrl);
    final keyController = TextEditingController(text: ApiConfig.apiKey);
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        semanticLabel: '後端網址與存取密碼',
        title: const ZhText('後端網址'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  label: ZhText('網址'),
                  helper: ZhText(
                      '雲端：https://xxx.onrender.com　電腦：http://電腦IP:3000'),
                ),
              ),
              TextField(
                controller: keyController,
                decoration: const InputDecoration(
                  label: ZhText('存取密碼'),
                  helper: ZhText('連雲端才需要；連電腦後端請留空'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const ZhText('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const ZhText('儲存'),
          ),
        ],
      ),
    );
    if (saved != true) return;
    final ok = await ApiConfig.setBaseUrl(controller.text);
    await ApiConfig.setApiKey(keyController.text);
    if (!mounted) return;
    setState(() {});
    Announcer.say(ok ? '已儲存連線設定' : '網址格式不正確', priority: 5);
  }

  /// 修改使用者姓名（2026-10-29）：緊急通知裡的「求助者」
  Future<void> _editUserName() async {
    final controller = TextEditingController(text: _settings.userName);
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        semanticLabel: '我的姓名',
        title: const ZhText('我的姓名'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(label: ZhText('姓名')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const ZhText('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const ZhText('儲存'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await _settings.setUserName(controller.text);
      if (!mounted) return;
      setState(() {});
    }
  }

  Future<void> _openAddContactDialog() => _openContactDialog();

  /// 新增或編輯緊急聯絡人（[existing] 不為 null 就是編輯，可修改或刪除）。
  Future<void> _openContactDialog({ContactModel? existing}) async {
    final nameController = TextEditingController(text: existing?.contactName);
    final phoneController = TextEditingController(text: existing?.phone);
    final relationshipController =
        TextEditingController(text: existing?.relationship);
    final emailController = TextEditingController(text: existing?.email);
    var notifyOnSos = existing?.notifyOnSos ?? true;

    // 2026-10-29：最多 5 位，避免一次寄太多封（後端也有同樣限制）
    if (existing == null && (_contacts?.length ?? 0) >= 5) {
      setState(() => _noticeMessage = '緊急聯絡人最多 5 位');
      Announcer.say('緊急聯絡人最多五位', priority: 5);
      return;
    }

    // 回傳：'save' 儲存、'delete' 刪除、null 取消
    String? nameError;
    String? emailError;
    final emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          semanticLabel: existing == null ? '新增緊急聯絡人' : '編輯緊急聯絡人',
          title: ZhText(existing == null ? '新增緊急聯絡人' : '編輯緊急聯絡人'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  decoration: InputDecoration(label: const ZhText('姓名'), error: nameError == null ? null : ZhText(nameError!)),
                ),
                TextField(
                  controller: phoneController,
                  decoration: const InputDecoration(label: ZhText('電話（選填）')),
                  keyboardType: TextInputType.phone,
                ),
                TextField(
                  controller: relationshipController,
                  decoration: const InputDecoration(label: ZhText('關係（例如：媽媽）')),
                ),
                TextField(
                  controller: emailController,
                  decoration: InputDecoration(
                    label: ZhText('Email'),
                    helper: ZhText('求助通知會寄到這個信箱；儲存後會先寄一封確認信'),
                    error: emailError == null ? null : ZhText(emailError!),
                  ),
                  keyboardType: TextInputType.emailAddress,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const ZhText('緊急求助時通知這位'),
                  subtitle: const ZhText('關閉後，按求助不會通知這位聯絡人'),
                  value: notifyOnSos,
                  onChanged: (v) {
                    // v22：至少要留一位會收到求助的人，否則按求助會沒有人收到
                    if (!v) {
                      final others = (_contacts ?? [])
                          .where((c) => c.id != existing?.id && c.notifyOnSos);
                      if (others.isEmpty) {
                        Announcer.say(
                            '至少要有一位聯絡人開啟求助通知，所以不能關閉。請先新增或開啟另一位',
                            priority: 3);
                        return;
                      }
                    }
                    setDialogState(() => notifyOnSos = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop('delete'),
                child: ZhText(
                  '刪除',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const ZhText('取消'),
            ),
            FilledButton(
              onPressed: () {
                // 2026-10-29：沒有 SIM 時 Email 是唯一的通知管道，
                // 所以「要通知這位」就必須有正確的 Email；關掉通知則可以不填。
                final email = emailController.text.trim();
                String? nErr;
                String? eErr;
                if (nameController.text.trim().isEmpty) {
                  nErr = '請填寫姓名';
                }
                // v22：儲存後至少要有一位會收到求助通知
                final othersOn = (_contacts ?? [])
                    .where((c) => c.id != existing?.id && c.notifyOnSos)
                    .isNotEmpty;
                if (!notifyOnSos && !othersOn) {
                  eErr = '至少要有一位聯絡人開啟求助通知，請打開下面的開關';
                } else if (email.isEmpty && notifyOnSos) {
                  eErr = othersOn
                      ? '要通知這位，請填寫 Email（或把下面的開關關掉）'
                      : '要通知這位，請填寫 Email（這是唯一會收到求助的人，不能關閉通知）';
                } else if (email.isNotEmpty && !emailPattern.hasMatch(email)) {
                  eErr = 'Email 格式不正確，請再確認';
                }
                if (nErr != null || eErr != null) {
                  setDialogState(() {
                    nameError = nErr;
                    emailError = eErr;
                  });
                  Announcer.say(eErr ?? nErr!, priority: 3);
                  return;
                }
                Navigator.of(dialogContext).pop('save');
              },
              child: ZhText(existing == null ? '新增' : '儲存'),
            ),
          ],
        ),
      ),
    );

    if (action == null) return;

    try {
      if (action == 'delete' && existing?.id != null) {
        // v22：至少要留一位會收到求助通知的人，最後一位不能刪
        final left = (_contacts ?? [])
            .where((c) => c.id != existing!.id && c.notifyOnSos)
            .length;
        if (left == 0) {
          const msg = '至少要留一位會收到求助通知的聯絡人，所以不能刪除。請先新增或開啟另一位';
          setState(() => _noticeMessage = msg);
          Announcer.say(msg, priority: 3);
          return;
        }
        await _contactService.deleteContact(existing!.id!);
        Announcer.say('已刪除${existing.contactName}', priority: 5);
      } else if (action == 'save') {
        // 2026-10-29：電話改選填，只有姓名必填
        if (nameController.text.trim().isEmpty) {
          return;
        }
        final contact = ContactModel(
          id: existing?.id,
          contactName: nameController.text.trim(),
          phone: phoneController.text.trim(),
          relationship: relationshipController.text.trim(),
          // 2026-10-29：不再讓使用者設定順位（SOS 通知全部開關為開的人），
          // 內部仍保留一個遞增編號，維持列表順序與資料庫相容
          priority: existing?.priority ?? ((_contacts?.length ?? 0) + 1),
          email: emailController.text.trim(),
          notifyOnSos: notifyOnSos,
        );
        final confirmationSent = existing == null
            ? await _contactService.addContact(contact)
            : await _contactService.updateContact(contact);
        // 2026-10-29：寄了確認信就告訴使用者，請聯絡人確認有沒有收到；
        // 沒寄成（例如後端沒設定寄信）也老實說，不假裝成功
        Announcer.say(
          confirmationSent
              ? '已儲存，並寄出確認信給${contact.contactName}，請請對方確認是否收到'
              : '已儲存${contact.contactName}',
          priority: 5,
        );
      }
      await _loadContacts();
    } catch (e) {
      if (!mounted) return;
      final why = e.toString().replaceFirst('Exception: ', '');
      setState(() => _noticeMessage = why);
      Announcer.say(why, priority: 3);
    }
  }

  // ---------- 快速導航（常用目的地，存在手機本機） ----------
  final _settings = UserSettings.instance;

  Future<void> _addDestination() => _openDestinationDialog();

  /// 新增或編輯常用目的地（[index] 不為 null 就是編輯，可修改或刪除）。
  Future<void> _openDestinationDialog({int? index}) async {
    final existing = index == null ? null : _settings.quickDestinations[index];
    final nameC = TextEditingController(text: existing?.name);
    final addrC = TextEditingController(text: existing?.address);

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        semanticLabel: existing == null ? '新增常用目的地' : '編輯常用目的地',
        title: ZhText(existing == null ? '新增常用目的地' : '編輯常用目的地'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameC,
                decoration: const InputDecoration(
                  label: ZhText('稱呼'),
                  helper: ZhText('你平常怎麼叫它，例如：家、學校。畫面按鈕和語音會用這個名字'),
                ),
              ),
              TextField(
                controller: addrC,
                decoration: const InputDecoration(
                  label: ZhText('實際要去的地方'),
                  helper: ZhText('給導航用的完整地址或店名，例如：桃園市中壢區中北路200號，或「中原大學」'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (existing != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'delete'),
              child: ZhText(
                '刪除',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const ZhText('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'save'),
            child: ZhText(existing == null ? '新增' : '儲存'),
          ),
        ],
      ),
    );

    if (action == 'delete' && index != null) {
      await _settings.removeDestination(index);
    } else if (action == 'save') {
      if (nameC.text.trim().isEmpty || addrC.text.trim().isEmpty) return;
      final d = QuickDestination(
        name: nameC.text.trim(),
        address: addrC.text.trim(),
      );
      if (index == null) {
        await _settings.addDestination(d);
        Announcer.say('已新增常用目的地${d.name}', priority: 5);
      } else {
        await _settings.updateDestination(index, d);
      }
    }
    if (mounted) setState(() {});
  }

  List<Widget> _buildQuickDestinations() {
    final list = _settings.quickDestinations;
    return [
      if (list.isEmpty)
        const Padding(
          padding: EdgeInsets.all(A11yDimens.spacingM),
          child: ZhText('尚未新增常用目的地。新增後，在「帶我去」畫面可以一鍵選用。'),
        )
      else
        for (var i = 0; i < list.length; i++)
          Card(
            child: A11yTap(
              onTap: () => _openDestinationDialog(index: i),
              hint: '點兩下可編輯或刪除',
              label: '${list[i].name}，${list[i].address}',
              child: ListTile(
                leading: const Icon(Icons.place),
                title: ZhText(list[i].name),
                subtitle: ZhText(list[i].address),
                trailing: const Icon(Icons.edit),
                onTap: () => _openDestinationDialog(index: i),
              ),
            ),
          ),
      const SizedBox(height: A11yDimens.spacingM),
      OutlinedButton.icon(
        onPressed: _addDestination,
        icon: const Icon(Icons.add),
        label: const ZhText('新增常用目的地'),
      ),
    ];
  }

  // ---------- 語音設定（語速、音量，立即生效並記住） ----------
  // v12：滑桿改成「調慢／調快」「變小／變大」按鈕。
  // 原本的滑桿外面又包了一層自訂語意，TalkBack 用手指探索時會讓 Flutter 內部
  // 讀到空的座標資料而閃退；按鈕也比滑桿更容易用 TalkBack 操作。
  int _level(double v) => (v * 10).round();

  void _stepRate(int delta) {
    final next = ((_level(_settings.speechRate) + delta) / 10).clamp(0.2, 1.0);
    setState(() => _settings.speechRate = next);
    _settings.setSpeech(rate: next);
    AudioPriorityService().speak('語速 ${_level(next)}', priority: 5);
  }

  void _stepVolume(int delta) {
    final next = ((_level(_settings.speechVolume) + delta) / 10).clamp(0.0, 1.0);
    setState(() => _settings.speechVolume = next);
    _settings.setSpeech(volume: next);
    AudioPriorityService().speak('音量 ${_level(next)}', priority: 5);
  }

  Widget _stepperRow({
    required String title,
    required int level,
    required String downLabel,
    required String upLabel,
    required VoidCallback onDown,
    required VoidCallback onUp,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ZhText('$title：$level（滿分 10）',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(onPressed: onDown, child: ZhText(downLabel)),
              ),
              const SizedBox(width: A11yDimens.spacingM),
              Expanded(
                child: OutlinedButton(onPressed: onUp, child: ZhText(upLabel)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _pickCameraMode(int mode, String name) async {
    if (_settings.cameraMode == mode) return;
    await _settings.setCameraMode(mode);
    if (mounted) setState(() {});
    Announcer.say('鏡頭來源改為$name', priority: 4);
    await CameraHub.instance.reopen(); // 立刻套用
  }

  List<Widget> _buildCameraModes() {
    const items = <(int, String, String, IconData)>[
      (0, '自動', '有外接鏡頭用外接，沒有就用手機鏡頭', Icons.autorenew),
      (1, '只用手機鏡頭', '不使用外接鏡頭', Icons.smartphone),
      (2, '只用外接鏡頭', '沒接外接鏡頭時，避障等功能沒有畫面', Icons.usb),
    ];
    return [
      for (final it in items)
        A11yTap(
          label: '${it.$2}，${it.$3}，${_settings.cameraMode == it.$1 ? '目前選擇' : '未選擇'}',
          hint: '點兩下選擇',
          onTap: () => _pickCameraMode(it.$1, it.$2),
          child: Card(
            child: ListTile(
              leading: Icon(it.$4),
              title: ZhText(it.$2),
              subtitle: ZhText(it.$3),
              trailing: Icon(_settings.cameraMode == it.$1
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked),
              onTap: () => _pickCameraMode(it.$1, it.$2),
            ),
          ),
        ),
    ];
  }

  List<Widget> _buildVoiceSettings() {
    return [
      _stepperRow(
        title: '語速',
        level: _level(_settings.speechRate),
        downLabel: '語速調慢',
        upLabel: '語速調快',
        onDown: () => _stepRate(-1),
        onUp: () => _stepRate(1),
      ),
      _stepperRow(
        title: '音量',
        level: _level(_settings.speechVolume),
        downLabel: '音量變小',
        upLabel: '音量變大',
        onDown: () => _stepVolume(-1),
        onUp: () => _stepVolume(1),
      ),
      OutlinedButton.icon(
        onPressed: () => AudioPriorityService()
            .speak('這是目前的語速與音量，前方五十公尺右轉。', priority: 5),
        icon: const Icon(Icons.volume_up),
        label: const ZhText('試聽目前的語速與音量'),
      ),
    ];
  }

  void _openCrossingRecorder() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const CrossingRecorderScreen()),
    );
  }

  void _openTrafficDebug() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const TrafficDebugScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(leading: const ZhBackButton(), title: const ZhText('設定')),
      // 2026-10-28：加 SafeArea 並在最底多留空白，避免被手機底部的系統按鈕（返回／主頁）蓋住
      body: SafeArea(
        child: ListView(
        padding: const EdgeInsets.fromLTRB(
          A11yDimens.spacingM,
          A11yDimens.spacingM,
          A11yDimens.spacingM,
          A11yDimens.spacingL * 3,
        ),
        children: [
          _SectionHeader(title: '我的資料'),
          A11yTap(
            label: _settings.userName.isEmpty
                ? '我的姓名，尚未設定'
                : '我的姓名，${_settings.userName}',
            hint: '點兩下修改',
            onTap: _editUserName,
            child: Card(
              child: ListTile(
                leading: const Icon(Icons.badge),
                title: ZhText(_settings.userName.isEmpty
                    ? '尚未設定姓名'
                    : _settings.userName),
                trailing: const Icon(Icons.edit),
                onTap: _editUserName,
              ),
            ),
          ),
          const SizedBox(height: A11yDimens.spacingL),

          _SectionHeader(title: '緊急聯絡人'),
          if (_noticeMessage != null)
            Padding(
              padding: const EdgeInsets.all(A11yDimens.spacingM),
              child: ZhText(
                _noticeMessage!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.all(A11yDimens.spacingL),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.all(A11yDimens.spacingM),
              child: ZhText(
                '載入聯絡人失敗：$_errorMessage',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            )
          else if (_contacts == null || _contacts!.isEmpty)
            const Padding(
              padding: EdgeInsets.all(A11yDimens.spacingM),
              child: ZhText('尚未新增任何緊急聯絡人'),
            )
          else
            ..._contacts!.map(
              (contact) => A11yTap(
                onTap: () => _openContactDialog(existing: contact),
                hint: '點兩下可編輯或刪除',
                // v15：標籤只念姓名、關係、有沒有 Email、會不會通知；
                // 不念電話號碼和完整 Email（念出來又長又容易被當成英文唸，要看或改請點進去）
                label:
                    '${contact.contactName}，${contact.relationship}，'
                    '${contact.email.isEmpty ? '尚未設定 Email' : '已設定 Email'}，'
                    '${contact.notifyOnSos ? '緊急求助會通知' : '緊急求助不會通知'}',
                child: Card(
                  child: ListTile(
                    leading: const Icon(Icons.person),
                    title: ZhText(contact.contactName),
                    subtitle: ZhText(
                      '${contact.relationship}${contact.phone.isEmpty ? '' : ' · ${contact.phone}'}\n'
                      '${contact.email.isEmpty ? '⚠ 尚未設定 Email' : contact.email}'
                      '${contact.notifyOnSos ? '' : '（SOS 不通知）'}',
                    ),
                    isThreeLine: true,
                    trailing: const Icon(Icons.edit),
                    onTap: () => _openContactDialog(existing: contact),
                  ),
                ),
              ),
            ),
          const SizedBox(height: A11yDimens.spacingM),
          OutlinedButton.icon(
            onPressed: _openAddContactDialog,
            icon: const Icon(Icons.add),
            label: const ZhText('新增緊急聯絡人'),
          ),
          const SizedBox(height: A11yDimens.spacingL),

          _SectionHeader(title: '快速導航'),
          ..._buildQuickDestinations(),
          const SizedBox(height: A11yDimens.spacingL),

          _SectionHeader(title: '語音設定'),
          ..._buildVoiceSettings(),
          const SizedBox(height: A11yDimens.spacingL),

          _SectionHeader(title: '鏡頭來源'),
          ..._buildCameraModes(),
          const SizedBox(height: A11yDimens.spacingL),
          // v12：連線網址是開發測試用，一般使用者不需要，收進預設收合的「進階」
          ExpansionTile(
            title: const ZhText('進階（測試用）'),
            tilePadding: EdgeInsets.zero,
            children: [
              A11yTap(
                label: '後端電腦網址，目前 ${ApiConfig.baseUrl}',
                hint: '點兩下修改',
                onTap: _editBackendUrl,
                child: Card(
                  child: ListTile(
                    leading: const Icon(Icons.wifi),
                    title: const ZhText('後端電腦網址'),
                    subtitle: ZhText(ApiConfig.baseUrl),
                    trailing: const Icon(Icons.edit),
                    onTap: _editBackendUrl,
                  ),
                ),
              ),
              A11yTap(
                label: '號誌辨識測試，開發用',
                hint: '點兩下開啟',
                onTap: _openTrafficDebug,
                child: Card(
                  child: ListTile(
                    leading: const Icon(Icons.traffic),
                    title: const ZhText('號誌辨識測試'),
                    subtitle: const ZhText('開發用：只顯示辨識結果與耗時，不播報'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _openTrafficDebug,
                  ),
                ),
              ),
              A11yTap(
                label: '記錄路口位置，開發用',
                hint: '點兩下開啟',
                onTap: _openCrossingRecorder,
                child: Card(
                  child: ListTile(
                    leading: const Icon(Icons.add_location_alt),
                    title: const ZhText('記錄路口位置'),
                    subtitle: const ZhText('開發用：站在等綠燈的位置按一下，記下路口座標'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _openCrossingRecorder,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: A11yDimens.spacingM / 2),
        child: ZhText(title, style: Theme.of(context).textTheme.titleLarge),
      ),
    );
  }
}
