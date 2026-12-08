import 'place_search_service.dart';

/// 候選地點的語音選擇判斷（v21 新增，整合負責人）。
/// 純文字比對，沒有 AI。使用者可以說：
///  - 「第二個」「二」
///  - 「最近的」「最遠的」「第二近的」
///  - 「大約三百公尺的」「一公里外的」（選距離最接近的）
///  - 店名（「大樹藥局」，只說「大樹」也行）
///  - 「都不是」
///  - 其他（例如「帶我去全家」）→ 視為新的目的地，重新搜尋
class ChoiceResult {
  /// 選中的候選（在原清單中的位置，從 0 開始）；沒選中為 null
  final int? index;

  /// 使用者說「都不是」
  final bool noneOfThese;

  /// 使用者說了清單以外的地點，要重新搜尋
  final String? newQuery;

  const ChoiceResult({this.index, this.noneOfThese = false, this.newQuery});

  bool get understood => index != null || noneOfThese || newQuery != null;
}

class ChoiceParser {
  ChoiceParser._();

  static const _cn = {
    '零': 0, '〇': 0, '一': 1, '二': 2, '兩': 2, '三': 3, '四': 4,
    '五': 5, '六': 6, '七': 7, '八': 8, '九': 9,
  };

  /// 候選的距離（公尺）。優先用後端給的數字，沒有就從「350公尺」「1.2公里」這種文字解析。
  static double? distanceMeters(PlaceCandidate c) {
    if (c.distanceM != null) return c.distanceM;
    final t = c.distanceText;
    if (t == null) return null;
    final m = RegExp(r'(\d+(?:\.\d+)?)\s*(公里|km|KM|公尺|米|m)').firstMatch(t);
    if (m == null) return null;
    final v = double.tryParse(m.group(1)!);
    if (v == null) return null;
    final u = m.group(2)!;
    return (u == '公里' || u.toLowerCase() == 'km') ? v * 1000 : v;
  }

  /// 把「三百」「一點五」「350」變成數字；看不懂回傳 null
  static double? _num(String s) {
    final d = double.tryParse(s);
    if (d != null) return d;
    if (s.contains('點')) {
      final parts = s.split('點');
      if (parts.length != 2) return null;
      final a = parts[0].isEmpty ? 0.0 : _num(parts[0]);
      if (a == null) return null;
      var frac = 0.0, base = 0.1;
      for (final ch in parts[1].split('')) {
        final v = _cn[ch];
        if (v == null) return null;
        frac += v * base;
        base /= 10;
      }
      return a + frac;
    }
    var total = 0.0, cur = 0.0;
    var any = false;
    var lastUnit = 0;
    for (final ch in s.split('')) {
      if (_cn.containsKey(ch)) {
        cur = _cn[ch]!.toDouble();
        any = true;
      } else if (ch == '十' || ch == '百' || ch == '千') {
        final unit = ch == '十' ? 10 : (ch == '百' ? 100 : 1000);
        total += (cur == 0 ? 1 : cur) * unit;
        cur = 0;
        lastUnit = unit;
        any = true;
      } else {
        return null;
      }
    }
    // 口語「三百五」＝350
    if (lastUnit == 100 && cur > 0 && cur < 10) {
      total += cur * 10;
    } else {
      total += cur;
    }
    return any ? total : null;
  }

  static List<int> _orderByDistance(List<PlaceCandidate> cs) {
    final idx = List<int>.generate(cs.length, (i) => i);
    idx.sort((a, b) {
      final da = distanceMeters(cs[a]);
      final db = distanceMeters(cs[b]);
      if (da == null && db == null) return a.compareTo(b);
      if (da == null) return 1;
      if (db == null) return -1;
      return da.compareTo(db);
    });
    return idx;
  }

  static String _clean(String s) =>
      s.replaceAll(RegExp(r'[\s，。！？、,.!?]'), '');

  /// [current]：App 剛唸完的那一個候選（從 0 開始）。使用者說「這個／這間／就這個／好」就是選它。
  static ChoiceResult parse(String heard, List<PlaceCandidate> cs, {int? current}) {
    final t = _clean(heard);
    if (t.isEmpty || cs.isEmpty) return const ChoiceResult();

    // 1) 都不是
    if (RegExp(r'都不是|都不要|不是這些|重來|重新|取消').hasMatch(t) ||
        t == '不是' || t == '不要') {
      return const ChoiceResult(noneOfThese: true);
    }

    final order = _orderByDistance(cs);

    // 2) 第N近／最近／最遠
    final rank = RegExp(r'第([一二兩三四五1-5])近').firstMatch(t);
    if (rank != null) {
      final r = _num(rank.group(1)!)?.round();
      if (r != null && r >= 1 && r <= order.length) {
        return ChoiceResult(index: order[r - 1]);
      }
    }
    if (t.contains('最近') || t.contains('離我最近') || t.contains('近一點')) {
      return ChoiceResult(index: order.first);
    }
    if (t.contains('最遠')) {
      return ChoiceResult(index: order.last);
    }

    // 3) 約幾公尺／幾公里（選距離最接近的）
    final dist = RegExp(
      r'(\d+(?:\.\d+)?|[零〇一二兩三四五六七八九十百千點]+)\s*(公里|公尺|米)',
    ).firstMatch(t);
    if (dist != null) {
      final n = _num(dist.group(1)!);
      if (n != null) {
        final meters = dist.group(2) == '公里' ? n * 1000 : n;
        int? best;
        double bestDiff = double.infinity;
        for (var i = 0; i < cs.length; i++) {
          final d = distanceMeters(cs[i]);
          if (d == null) continue;
          final diff = (d - meters).abs();
          if (diff < bestDiff) {
            bestDiff = diff;
            best = i;
          }
        }
        if (best != null) return ChoiceResult(index: best);
      }
    }

    // 3.5) 「這個」「這間」「就這個」「好」「可以」：選剛唸完的那一個
    final demonstrative = RegExp(r'這個|這間|這家|這一個|這裡|這邊').hasMatch(t) ||
        const ['好', '好的', '可以', '對', '是', '要', '嗯', '選這個'].contains(t);
    if (demonstrative && !RegExp(r'第[一二兩三四五1-5]').hasMatch(t)) {
      if (current != null && current >= 0 && current < cs.length) {
        return ChoiceResult(index: current);
      }
      // 還沒開始唸候選就說「這個」：聽不出指誰，不要當成新目的地去搜尋
      return const ChoiceResult();
    }

    // 4) 店名（只說前幾個字也可以）。全部候選都符合（例如只說「藥局」）就不算
    final h = t.replaceAll(RegExp(r'^(請)?(帶我去|我要去|我想去|導航到|前往|去|到|選|要)'), '');
    if (h.length >= 2) {
      final hits = <int>[];
      for (var i = 0; i < cs.length; i++) {
        final name = _clean(cs[i].name);
        final core = name.replaceAll(RegExp(r'[（(].*$'), '');
        final brand = core.replaceAll(RegExp(r'(藥局|藥房|藥妝店|店|分店|門市)+$'), '');
        final ok = name.contains(h) ||
            (core.length >= 2 && h.contains(core)) ||
            (brand.length >= 2 && h.contains(brand));
        if (ok) hits.add(i);
      }
      if (hits.isNotEmpty && hits.length < cs.length) {
        // 同一家有多間分店時，選最近的
        hits.sort((a, b) {
          final da = distanceMeters(cs[a]) ?? double.infinity;
          final db = distanceMeters(cs[b]) ?? double.infinity;
          return da.compareTo(db);
        });
        return ChoiceResult(index: hits.first);
      }
    }

    // 5) 第N個／單獨的數字（很短的句子才算，避免店名裡的數字誤判）
    final nth = RegExp(r'第([一二兩三四五1-5])').firstMatch(t);
    if (nth != null) {
      final n = _num(nth.group(1)!)?.round();
      if (n != null && n >= 1 && n <= cs.length) {
        return ChoiceResult(index: n - 1);
      }
    }
    if (t.length <= 4) {
      final m = RegExp(r'([一二兩三四五1-5])').firstMatch(t);
      if (m != null) {
        final n = _num(m.group(1)!)?.round();
        if (n != null && n >= 1 && n <= cs.length) {
          return ChoiceResult(index: n - 1);
        }
      }
    }

    // 6) 清單以外的地點 → 重新搜尋
    if (h.length >= 2) return ChoiceResult(newQuery: h);

    return const ChoiceResult();
  }
}
