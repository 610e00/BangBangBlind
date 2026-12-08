import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/contact_model.dart';
import 'api_config.dart';
import 'user_settings.dart';

/// 緊急聯絡人管理服務層。
///
/// 2026-10-31 改版：聯絡人改存在「手機」（SharedPreferences），不再存在後端。
/// 原因：後端搬到雲端後，雲端重啟會清掉檔案，聯絡人會消失；
/// 另外聯絡人是個資，不該長期放在別人的主機上。
/// 按 SOS 時，App 會把要通知的聯絡人一起送給後端（見 emergency_service.dart），
/// 後端用完就丟。
///
/// 對外的方法名稱與回傳都和舊版一樣，所以設定頁、語音指令不用改。
/// 第一次使用時，會嘗試把後端資料庫裡原有的聯絡人搬進手機（只做一次）。
class ContactService {
  static const int demoUserId = 1;
  static const int maxContacts = 5;

  static const String _kList = 'contacts_v1';
  static const String _kNextId = 'contacts_next_id_v1';

  /// 這次開 App 是否已經嘗試過從後端匯入（避免離線時每次都等）
  static bool _importTried = false;

  String get _baseEndpoint =>
      '${ApiConfig.baseUrl}${ApiConfig.apiPrefix}/contact';

  // ---------------- 讀 ----------------

  Future<List<ContactModel>> fetchContacts() async {
    final p = await SharedPreferences.getInstance();
    if (!p.containsKey(_kList)) {
      await _importFromBackend(p);
    }
    return _read(p);
  }

  List<ContactModel> _read(SharedPreferences p) {
    final raw = p.getString(_kList);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => ContactModel.fromJson(e as Map<String, dynamic>))
          .toList();
      list.sort((a, b) {
        final c = a.priority.compareTo(b.priority);
        return c != 0 ? c : (a.id ?? 0).compareTo(b.id ?? 0);
      });
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<void> _write(SharedPreferences p, List<ContactModel> list) async {
    final out = list
        .map((c) => {
              ...c.toJson(userId: demoUserId),
              'contact_id': c.id,
            })
        .toList();
    await p.setString(_kList, jsonEncode(out));
  }

  Future<int> _newId(SharedPreferences p, List<ContactModel> list) async {
    var next = p.getInt(_kNextId) ?? 1;
    for (final c in list) {
      if ((c.id ?? 0) >= next) next = (c.id ?? 0) + 1;
    }
    await p.setInt(_kNextId, next + 1);
    return next;
  }

  /// 只做一次：把後端資料庫原有的聯絡人搬進手機。連不上就略過，下次開 App 再試。
  Future<void> _importFromBackend(SharedPreferences p) async {
    if (_importTried) return;
    _importTried = true;
    try {
      final response = await http
          .get(Uri.parse('$_baseEndpoint/$demoUserId'),
              headers: ApiConfig.headers())
          .timeout(const Duration(seconds: 2));
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      if (json['status'] != 'success') return;
      final list = (json['data'] as List<dynamic>)
          .map((e) => ContactModel.fromJson(e as Map<String, dynamic>))
          .toList();
      await _write(p, list);
    } catch (_) {
      // 連不上：不寫入，保持「還沒匯入過」，下次再試
    }
  }

  // ---------------- 寫 ----------------

  static final RegExp _emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  /// 回傳：是否有寄出確認信給這位聯絡人
  Future<bool> addContact(ContactModel contact) async {
    if (contact.contactName.trim().isEmpty) {
      throw Exception('姓名不可為空');
    }
    if (contact.email.isNotEmpty && !_emailRe.hasMatch(contact.email)) {
      throw Exception('Email 格式不正確');
    }
    final p = await SharedPreferences.getInstance();
    if (!p.containsKey(_kList)) await _importFromBackend(p);
    final list = _read(p);
    if (list.length >= maxContacts) {
      throw Exception('緊急聯絡人最多 $maxContacts 位');
    }
    final id = await _newId(p, list);
    list.add(ContactModel(
      id: id,
      contactName: contact.contactName.trim(),
      phone: contact.phone,
      relationship: contact.relationship,
      priority: contact.priority,
      email: contact.email,
      notifyOnSos: contact.notifyOnSos,
    ));
    await _write(p, list);
    if (contact.email.isEmpty) return false;
    return _sendConfirmation(contact.email, contact.contactName);
  }

  /// 修改聯絡人。只有「Email 換成不同的信箱」才再寄確認信。
  Future<bool> updateContact(ContactModel contact) async {
    final id = contact.id;
    if (id == null) throw Exception('這位聯絡人沒有編號，無法修改');
    if (contact.contactName.trim().isEmpty) {
      throw Exception('姓名不可為空');
    }
    if (contact.email.isNotEmpty && !_emailRe.hasMatch(contact.email)) {
      throw Exception('Email 格式不正確');
    }
    final p = await SharedPreferences.getInstance();
    final list = _read(p);
    final i = list.indexWhere((c) => c.id == id);
    if (i < 0) throw Exception('找不到這位聯絡人');
    final emailChanged =
        contact.email.isNotEmpty && list[i].email != contact.email;
    list[i] = ContactModel(
      id: id,
      contactName: contact.contactName.trim(),
      phone: contact.phone,
      relationship: contact.relationship,
      priority: contact.priority,
      email: contact.email,
      notifyOnSos: contact.notifyOnSos,
    );
    await _write(p, list);
    if (!emailChanged) return false;
    return _sendConfirmation(contact.email, contact.contactName);
  }

  Future<void> deleteContact(int id) async {
    final p = await SharedPreferences.getInstance();
    final list = _read(p);
    final before = list.length;
    list.removeWhere((c) => c.id == id);
    if (list.length == before) throw Exception('找不到這位聯絡人');
    await _write(p, list);
  }

  /// 請後端寄確認信（後端不存任何資料）。失敗只回 false，不影響儲存。
  Future<bool> _sendConfirmation(String email, String name) async {
    try {
      final response = await http
          .post(
            Uri.parse('$_baseEndpoint/confirm'),
            headers: ApiConfig.headers(),
            body: jsonEncode({
              'email': email,
              'contact_name': name,
              'user_name': UserSettings.instance.userName,
            }),
          )
          .timeout(const Duration(seconds: 10));
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final data = json['data'];
      return json['status'] == 'success' &&
          data is Map &&
          data['confirmation_sent'] == true;
    } catch (_) {
      return false;
    }
  }
}
