import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/a11y_tap.dart';
import '../widgets/zh.dart';
import 'face_enroll_screen.dart';
import 'face_models.dart';
import 'face_service.dart';
import 'familiar_detail_screen.dart';

/// 跳出「稱呼」輸入框（新增、修改共用）。只有一個欄位；姓名與稱呼合而為一。
/// 取消或留空回傳 null。
Future<String?> askFamiliarLabel(
  BuildContext context, {
  String initial = '',
  String title = '新增熟人',
}) async {
  final c = TextEditingController(text: initial);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      semanticLabel: title,
      title: ZhText(title),
      content: TextField(
        controller: c,
        autofocus: true,
        decoration: const InputDecoration(label: ZhText('稱呼（例如：媽媽）')),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const ZhText('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const ZhText('確定'),
        ),
      ],
    ),
  );
  final t = c.text.trim();
  if (ok != true || t.isEmpty) return null;
  return t;
}

/// 熟人管理頁（v19 改版、v20 簡化）。
///
/// 新增熟人：輸入「稱呼」→ 進入拍照流程（[FaceEnrollScreen]，5 個角度，外接鏡頭優先）。
/// 點某個人 → 進入詳細頁，可以看當初拍的照片、修改稱呼、刪除。
/// 再新增同一個稱呼 = 幫這個人補拍更多張（會合併成同一個人）。
class FamiliarPeopleScreen extends StatefulWidget {
  const FamiliarPeopleScreen({super.key, this.service});

  /// 測試用：可注入假服務；平常不用傳。
  final FaceService? service;

  @override
  State<FamiliarPeopleScreen> createState() => _FamiliarPeopleScreenState();
}

class _FamiliarPeopleScreenState extends State<FamiliarPeopleScreen> {
  late final FaceService _service = widget.service ?? FaceService.create();

  List<FamiliarGroup> _groups = const [];
  bool _loading = true;
  String? _message;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      final list = await _service.listPeople();
      if (!mounted) return;
      setState(() {
        _groups = FamiliarGroup.from(list);
        _message = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '讀取熟人名單失敗，請再試一次');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addPerson() async {
    final label = await askFamiliarLabel(context);
    if (label == null || !mounted) return;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FaceEnrollScreen(label: label, service: _service),
      ),
    );
    await _reload();
  }

  Future<void> _open(FamiliarGroup g) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FamiliarDetailScreen(group: g, service: _service),
      ),
    );
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(leading: const ZhBackButton(), title: const ZhText('熟人管理')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(A11yDimens.spacingM),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              A11yTap(
                label: '新增熟人',
                onTap: _addPerson,
                child: FilledButton.icon(
                  onPressed: _addPerson,
                  icon: const Icon(Icons.person_add, size: 32),
                  label: const ZhText('新增熟人'),
                  style: FilledButton.styleFrom(
                    minimumSize:
                        const Size.fromHeight(A11yDimens.primaryActionTarget),
                  ),
                ),
              ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Semantics(
                    attributedLabel: zhLabel(_message!),
                    child: ExcludeSemantics(
                      child: ZhText(
                        _message!,
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _groups.isEmpty
                        ? const Center(child: ZhText('還沒有熟人，請先新增'))
                        : ListView.separated(
                            itemCount: _groups.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1),
                            itemBuilder: (_, i) {
                              final g = _groups[i];
                              return A11yTap(
                                label:
                                    '${g.displayName}，${g.photoCount}張照片，點兩下查看',
                                onTap: () => _open(g),
                                child: ListTile(
                                  minVerticalPadding: 12,
                                  title: ZhText(
                                    g.displayName,
                                    style:
                                        Theme.of(context).textTheme.titleLarge,
                                  ),
                                  subtitle: ZhText('${g.photoCount} 張照片'),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: () => _open(g),
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
