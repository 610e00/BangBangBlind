import 'dart:async';

import '../models/feature_models.dart';
import 'place_search_service.dart';

/// 導航服務層的抽象介面。
/// 對應 API_SPEC.md：POST /navigation/start，使用者說「帶我去＿＿」時觸發。
///
/// 目前用 [MockNavigationService] 模擬逐步導航更新，
/// 之後組員的後端網址確定後，新增一個 HttpNavigationService 實作同一個介面，
/// 呼叫真正的 POST /navigation/start，畫面完全不用改。
abstract class NavigationService {
  /// 開始導航到 [destination]，回傳持續更新的導航指引串流。
  Stream<NavigationModel> startNavigation(String destination, {PlaceCandidate? place});

  /// 回報使用者已抵達目的地。
  /// ⚠️ 目前組員後端的設計是「由前端主動告知是否抵達」，
  /// 正常情況應該是後端依 GPS 座標自行判斷，這點已回報給組員，之後可能會改介面。
  Future<NavigationModel> reportArrived();

  void stopNavigation();
  void dispose();
}

class MockNavigationService implements NavigationService {
  StreamController<NavigationModel>? _controller;
  Timer? _timer;

  @override
  Stream<NavigationModel> startNavigation(String destination, {PlaceCandidate? place}) {
    _timer?.cancel();
    _controller?.close();
    _controller = StreamController<NavigationModel>();

    // 模擬一段假的逐步導航流程：距離逐漸縮短，最後抵達。
    final steps = <NavigationModel>[
      const NavigationModel(
        instruction: '直走50公尺後左轉',
        distanceToNextCm: 5000,
        arrived: false,
      ),
      const NavigationModel(
        instruction: '繼續直走30公尺',
        distanceToNextCm: 3000,
        arrived: false,
      ),
      const NavigationModel(
        instruction: '前方右轉後直走10公尺',
        distanceToNextCm: 1000,
        arrived: false,
      ),
      const NavigationModel(
        instruction: '您已抵達目的地',
        distanceToNextCm: 0,
        arrived: true,
      ),
    ];

    var index = 0;
    _controller!.add(steps[index]);
    _timer = Timer.periodic(const Duration(seconds: 4), (timer) {
      index++;
      if (index >= steps.length) {
        timer.cancel();
        return;
      }
      _controller?.add(steps[index]);
      if (steps[index].arrived) {
        timer.cancel();
      }
    });

    return _controller!.stream;
  }

  @override
  Future<NavigationModel> reportArrived() async {
    const arrivedStep = NavigationModel(
      instruction: '您已抵達目的地',
      distanceToNextCm: 0,
      arrived: true,
    );
    _controller?.add(arrivedStep);
    stopNavigation();
    return arrivedStep;
  }

  @override
  void stopNavigation() {
    _timer?.cancel();
    _controller?.close();
    _controller = null;
  }

  @override
  void dispose() {
    stopNavigation();
  }
}
