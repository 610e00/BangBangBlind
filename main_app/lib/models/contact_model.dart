/// 緊急聯絡人模型。
/// 對應後端 db/contactModel.js 的欄位（POST/GET /api/contact）
class ContactModel {
  final int? id;
  final String contactName;
  final String phone;
  final String relationship;
  final int priority;

  /// 收 SOS 通知的 Email（選填；沒填時後端會退回備用信箱）
  final String email;

  /// 按 SOS 時是否通知這位（預設開）
  final bool notifyOnSos;

  const ContactModel({
    this.id,
    required this.contactName,
    required this.phone,
    required this.relationship,
    required this.priority,
    this.email = '',
    this.notifyOnSos = true,
  });

  factory ContactModel.fromJson(Map<String, dynamic> json) {
    return ContactModel(
      // 後端資料表主鍵欄位叫 contact_id（舊程式讀 id 永遠是 null，編輯/刪除需要它）
      id: (json['contact_id'] ?? json['id']) as int?,
      contactName: json['contact_name'] as String,
      phone: (json['phone'] as String?) ?? '',
      relationship: json['relationship'] as String? ?? '',
      priority: json['priority'] as int? ?? 99,
      email: json['email'] as String? ?? '',
      // 後端用 0/1 存；舊資料沒有這欄位時視為開
      notifyOnSos: (json['notify_on_sos'] ?? 1) != 0,
    );
  }

  Map<String, dynamic> toJson({required int userId}) {
    return {
      'user_id': userId,
      'contact_name': contactName,
      'phone': phone,
      'relationship': relationship,
      'priority': priority,
      'email': email,
      'notify_on_sos': notifyOnSos ? 1 : 0,
    };
  }
}
