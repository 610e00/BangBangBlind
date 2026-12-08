import 'package:lpinyin/lpinyin.dart';

import '../models/contact_model.dart';

/// v23：語音點名的「聽起來像」比對（整合負責人新增）。
///
/// 為什麼需要：語音辨識常把名字寫成同音字（欣柔→心柔、屁屁→皮皮），
/// 原本要求「字完全一樣」太嚴格。這裡改成比對「拼音（不分聲調）」，
/// 三個字以上的名字可以有一個字不一樣。
class ContactMatcher {
  ContactMatcher._();

  /// 讓台灣口音常混的音視為相同：zh=z、ch=c、sh=s、結尾 ng=n
  static String _norm(String s) {
    var t = s;
    if (t.startsWith('zh')) t = 'z${t.substring(2)}';
    if (t.startsWith('ch')) t = 'c${t.substring(2)}';
    if (t.startsWith('sh')) t = 's${t.substring(2)}';
    if (t.length > 2 && t.endsWith('ng')) t = t.substring(0, t.length - 1);
    return t;
  }

  /// 每個字一個拼音（不含聲調）；不是中文的字原樣保留
  static List<String> _syllables(String text) {
    String simp;
    try {
      simp = ChineseHelper.convertToSimplifiedChinese(text);
    } catch (_) {
      simp = text;
    }
    final out = <String>[];
    for (final ch in simp.split('')) {
      var p = ch;
      try {
        if (ChineseHelper.isChinese(ch)) {
          p = PinyinHelper.getPinyinE(
            ch,
            defPinyin: ch,
            format: PinyinFormat.WITHOUT_TONE,
          );
        }
      } catch (_) {}
      out.add(_norm(p.toLowerCase()));
    }
    return out;
  }

  static String _clean(String s) => s.replaceAll(RegExp(r'\s'), '');

  /// 這個說法（[candidate] 是聯絡人的姓名或關係）有多像出現在 [heard] 裡。
  /// 回傳 0～1；1＝完全一樣或同音；0＝不像。
  static double _score(String heard, String candidate) {
    final c = _clean(candidate);
    final h = _clean(heard);
    if (c.length < 2 || h.isEmpty) return 0;
    if (h.contains(c)) return 1;

    final cs = _syllables(c);
    final hs = _syllables(h);
    final n = cs.length;
    if (hs.length < n) return 0;
    final allowedMiss = n >= 3 ? 1 : 0;
    var best = 0.0;
    for (var i = 0; i + n <= hs.length; i++) {
      var same = 0;
      for (var j = 0; j < n; j++) {
        if (hs[i + j] == cs[j]) same++;
      }
      if (same >= n - allowedMiss) {
        final sc = same / n;
        if (sc > best) best = sc;
      }
    }
    return best;
  }

  /// 在 [contacts] 裡找出你說的是誰。可能回傳多位（分數一樣高）；都不像回傳空清單。
  static List<ContactModel> match(String heard, List<ContactModel> contacts) {
    var best = 0.0;
    final scored = <ContactModel, double>{};
    for (final c in contacts) {
      final s1 = _score(heard, c.contactName);
      final s2 = _score(heard, c.relationship);
      final s = s1 > s2 ? s1 : s2;
      if (s > 0) scored[c] = s;
      if (s > best) best = s;
    }
    if (best <= 0) return const [];
    return scored.entries.where((e) => e.value >= best).map((e) => e.key).toList();
  }
}
