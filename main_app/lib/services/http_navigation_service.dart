import 'dart:async';
import 'dart:convert';

import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

import '../models/feature_models.dart';
import 'api_config.dart';
import 'heading_guide.dart';
import 'navigation_service.dart';
import 'place_search_service.dart';

/// 串接組員 Node.js/Express 後端的真實版本。
/// 對應路由：routes/navigationRoutes.js → POST /api/navigation/start
///
/// 2026-10-03 更新：後端已經真正接上 Google Maps Directions API，
/// 不再是寫死的假資料。這裡改成會：
/// 1. 開始導航時先取得使用者目前 GPS 位置（會跟使用者要定位權限）
/// 2. 之後每隔幾秒自動取得最新位置、回報給後端，
///    後端據此判斷「該換下一句指示了嗎」「抵達了嗎」
/// 3. 「我已抵達」按鈕保留，當備用的手動回報方式
///    （例如 GPS 訊號不準、系統沒自動判定抵達時）
class HttpNavigationService implements NavigationService {
  final String _endpoint =
      '${ApiConfig.baseUrl}${ApiConfig.apiPrefix}/navigation/start';

  /// 每隔幾秒自動回報一次目前位置。
  /// 太頻繁會耗電、太久又會導致指示更新太慢，5 秒是常見的折衷值。
  static const Duration _updateInterval = Duration(seconds: 3);

  StreamController<NavigationModel>? _controller;
  Timer? _positionTimer;
  String? _destination;

  /// 使用者（或系統）已確定的地點；有值時後端直接導航到它，不再自己猜
  PlaceCandidate? _place;
  bool _isRequestInFlight = false;

  /// 2026-10-04 新增：使用者按了「我已抵達」或「停止導航」之後設為 true，
  /// 用來擋掉「正好在那個時間點，前一個定時回報位置的請求還沒回來」的情況。
  ///
  /// 問題情境：計時器每 5 秒送一次「只回報位置」的請求，這個請求送出去、
  /// 還在等後端回應的時候，使用者按了「我已抵達」。「我已抵達」會送出
  /// `{arrived: true}` 讓後端清掉 session；如果這個請求比前面那個「只回報
  /// 位置」的請求先被後端處理完，後端的 session 就已經被清空了，等到前面
  /// 那個「只回報位置」的請求才處理到，後端會因為「沒有進行中的 session、
  /// 這次也沒帶目的地」而回錯誤——這個錯誤會被當成一般的導航錯誤顯示在
  /// 畫面上，跟「已抵達」的結果同時出現，看起來很奇怪。
  /// 設這個旗標之後，_requestStep 收到回應時如果發現已經是「已抵達/停止」
  /// 狀態了，就直接忽略這次的結果（不管成功或失敗），不會再去動 controller。
  bool _isStopped = false;

  /// 起步校正（2026-10-28）：比對實際行走方向與路線方向，提醒向左／向右轉
  final HeadingGuide _headingGuide = HeadingGuide();

  @override
  Stream<NavigationModel> startNavigation(String destination, {PlaceCandidate? place}) {
    _controller?.close();
    _controller = StreamController<NavigationModel>();
    _destination = destination;
    _place = place;
    _isStopped = false;
    _headingGuide.reset();

    _positionTimer?.cancel();
    _positionTimer = null;

    // 重要：一定要先等第一次請求「真的成功建立好導航 session」，
    // 才能開始定時回報位置。之前的寫法是兩者同時開始，
    // 如果第一次取得 GPS 位置花的時間比較久（例如使用者剛同意定位權限），
    // 計時器可能會在 session 還沒建立好之前就先送出一次「只有位置、沒有目的地」
    // 的更新請求，後端會因為找不到進行中的 session 而回 400 錯誤
    // （畫面上會看到一閃而過的「伺服器錯誤：400」，但不影響最終導航結果）。
    _requestStep(isFirstCall: true).then((_) {
      _positionTimer ??= Timer.periodic(_updateInterval, (_) {
        _requestStep(isFirstCall: false);
      });
    });

    return _controller!.stream;
  }

  Future<void> _requestStep({required bool isFirstCall}) async {
    // 避免上一次請求還沒回來、下一次計時器又觸發，兩個請求同時打過去
    // 造成後端的導航進度被互相干擾
    if (_isRequestInFlight) return;
    _isRequestInFlight = true;

    try {
      final position = await _getCurrentPosition();

      final body = <String, dynamic>{
        'latitude': position.latitude,
        'longitude': position.longitude,
        'arrived': false,
      };

      // 只有第一次呼叫需要帶目的地；導航進行中只需要回報最新位置
      if (isFirstCall) {
        body['destination'] = _destination;
        if (_place != null) {
          body['place_id'] = _place!.placeId;
          body['destination_name'] = _place!.name;
          body['destination_address'] = _place!.address;
        }
      }

      final response = await http.post(
        Uri.parse(_endpoint),
        headers: ApiConfig.headers(),
        body: jsonEncode(body),
      );

      // 在等待這次回應的期間，使用者可能已經按了「我已抵達」或「停止導航」，
      // 這次（比較舊）的結果不該再影響畫面，直接丟掉
      if (_isStopped) return;

      if (response.statusCode != 200) {
        // 盡量把後端給的具體錯誤訊息顯示出來，而不是只顯示狀態碼，
        // 方便之後排查問題時一眼看出是「缺目的地」「缺定位」還是其他原因
        String message = '伺服器錯誤：${response.statusCode}';
        try {
          final errorJson = jsonDecode(response.body) as Map<String, dynamic>;
          if (errorJson['message'] != null) {
            message = errorJson['message'] as String;
          }
        } catch (_) {
          // 後端沒回 JSON 格式的錯誤內容，就維持上面的狀態碼訊息
        }
        _controller?.addError(message);
        return;
      }

      final json = jsonDecode(response.body) as Map<String, dynamic>;
      if (json['status'] != 'success') {
        _controller?.addError(json['message'] ?? '導航失敗');
        return;
      }

      var step = NavigationModel.fromJson(
        json['data'] as Map<String, dynamic>,
      );

      // 起步校正：走出約 10 公尺後，若方向不對就提醒向左／向右轉
      if (!step.arrived) {
        final guidance = _headingGuide.feed(
          lat: position.latitude,
          lng: position.longitude,
          accuracy: position.accuracy,
          nextLat: step.nextLat,
          nextLng: step.nextLng,
          stepKey: '${step.instruction}|${step.nextLat}|${step.nextLng}',
        );
        if (guidance != null) step = step.withGuidance(guidance);
      }
      _controller?.add(step);

      // 系統自動判斷已經抵達，就不用再繼續定時回報位置了
      if (step.arrived) {
        _positionTimer?.cancel();
      }
    } catch (e) {
      // 最常見的原因：定位權限沒給、裝置定位服務沒開、
      // 或 ApiConfig.baseUrl 沒設對（Chrome 用 localhost、
      // 模擬器要用 10.0.2.2、真機要用電腦區網 IP）
      _controller?.addError('定位或連線失敗：$e');
    } finally {
      _isRequestInFlight = false;
    }
  }

  /// 取得目前位置，會先確認定位服務和權限都沒問題。
  Future<Position> _getCurrentPosition() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw Exception('請先開啟裝置的定位服務（GPS）');
    }

    var permission = await Geolocator.checkPermission();

    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();

      if (permission == LocationPermission.denied) {
        throw Exception('需要定位權限才能導航，請允許位置存取');
      }
    }

    if (permission == LocationPermission.deniedForever) {
      throw Exception('定位權限已被永久拒絕，請到裝置設定中手動開啟定位權限');
    }

    return Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.high,
    );
  }

  @override
  Future<NavigationModel> reportArrived() async {
    _positionTimer?.cancel();
    _isStopped = true;

    final response = await http.post(
      Uri.parse(_endpoint),
      headers: ApiConfig.headers(),
      body: jsonEncode({'arrived': true}),
    );

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final step = NavigationModel.fromJson(
      json['data'] as Map<String, dynamic>,
    );
    _controller?.add(step);
    return step;
  }

  @override
  void stopNavigation() {
    _isStopped = true;
    _positionTimer?.cancel();
    _controller?.close();
    _controller = null;

    // 2026-10-03 新增：主動通知後端清掉這次導航的 session。
    // 後端現在已經改成「只要下次請求有帶目的地就直接開始新路線」，所以就算
    // 這支請求失敗或還沒送到，也不會導致「搜不到新目的地」的問題；
    // 這裡純粹是把後端的記憶體狀態清乾淨，避免留著用不到的舊資料。
    // 不等待、不處理結果——失敗也不影響使用者接下來的操作。
    http
        .post(
          Uri.parse(_endpoint),
          headers: ApiConfig.headers(),
          body: jsonEncode({'arrived': true}),
        )
        .catchError((_) => http.Response('', 500)); // 2026-10-28：狀態碼 0 不合法，會造成未處理例外
  }

  @override
  void dispose() {
    stopNavigation();
  }
}
