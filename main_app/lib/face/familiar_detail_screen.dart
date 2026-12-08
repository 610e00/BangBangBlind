import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/audio_priority_service.dart';
import '../theme/app_theme.dart';
import '../widgets/a11y_tap.dart';
import '../widgets/zh.dart';
import 'face_models.dart';
import 'face_service.dart';
import 'familiar_people_screen.dart';

/// 某一位熟人的詳細頁（v20 新增）：看當初拍的照片、修改稱呼、刪除。
/// 照片存在手機的 App 私有資料夾（只有本 App 讀得到）。v20 之前新增的熟人沒有存照片，會顯示「沒有照片」。
class FamiliarDetailScreen extends StatefulWidget {
  const FamiliarDetailScreen({super.key, required this.group, required this.service});

  final FamiliarGroup group;
  final FaceService service;

  @override
  State<FamiliarDetailScreen> createState() => _FamiliarDetailScreenState();
}

class _FamiliarDetailScreenState extends State<FamiliarDetailScreen> {
  late FamiliarGroup _g = widget.group;
  final Map<String, Uint8List?> _photos = {};
  bool _loading = true;

  @override
  void dispose() {
    // v21：離開畫面時停止還沒唸完的語音
    AudioPriorityService().stop();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadPhotos();
  }

  Future<void> _loadPhotos() async {
    for (final id in _g.ids) {
      try {
        _photos[id] = await widget.service.getPhoto(id);
      } catch (_) {
        _photos[id] = null;
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  void _tell(String t) => AudioPriorityService().speak(t, priority: 3);

  Future<void> _rename() async {
    final label = await askFamiliarLabel(
      context,
      initial: _g.displayName,
      title: '修改稱呼',
    );
    if (label == null) return;
    var ok = true;
    for (final id in _g.ids) {
      ok = await widget.service.updatePerson(id: id, name: label, relationship: label) && ok;
    }
    _tell(ok ? '已修改' : '修改失敗');
    if (!mounted) return;
    setState(() {
      _g = FamiliarGroup(groupId: _g.groupId, name: label, relationship: label, ids: _g.ids);
    });
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        semanticLabel: '刪除${_g.displayName}',
        title: ZhText('刪除${_g.displayName}？'),
        content: const ZhText('刪除後需要重新拍照才能再辨識這個人。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const ZhText('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const ZhText('刪除'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    var ok = true;
    for (final id in _g.ids) {
      ok = await widget.service.deletePerson(id) && ok;
    }
    _tell(ok ? '已刪除${_g.displayName}' : '刪除失敗');
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final withPhoto =
        _g.ids.where((id) => _photos[id] != null).toList(growable: false);
    return Scaffold(
      appBar: AppBar(leading: const ZhBackButton(), title: ZhText(_g.displayName)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(A11yDimens.spacingM),
          children: [
            ExcludeSemantics(
              child: ZhText(
                '共 ${_g.photoCount} 張照片',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 8),
            if (_loading)
              const Center(child: CircularProgressIndicator())
            else if (withPhoto.isEmpty)
              const ZhText('沒有照片（這位熟人是舊版新增的，或照片已被清除）')
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < withPhoto.length; i++)
                    Semantics(
                      image: true,
                      attributedLabel: zhLabel('第${i + 1}張照片'),
                      child: ExcludeSemantics(
                        child: SizedBox(
                          width: 150,
                          height: 150,
                          child: Image.memory(
                            _photos[withPhoto[i]]!,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            const SizedBox(height: A11yDimens.spacingL),
            A11yTap(
              label: '修改稱呼',
              onTap: _rename,
              child: FilledButton.icon(
                onPressed: _rename,
                icon: const Icon(Icons.edit),
                label: const ZhText('修改稱呼'),
                style: FilledButton.styleFrom(
                  minimumSize:
                      const Size.fromHeight(A11yDimens.primaryActionTarget),
                ),
              ),
            ),
            const SizedBox(height: 12),
            A11yTap(
              label: '刪除${_g.displayName}',
              onTap: _delete,
              child: FilledButton.icon(
                onPressed: _delete,
                icon: const Icon(Icons.delete),
                label: const ZhText('刪除'),
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  minimumSize:
                      const Size.fromHeight(A11yDimens.primaryActionTarget),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
