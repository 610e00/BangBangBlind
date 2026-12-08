import 'dart:async';
import 'dart:math';

import '../models/obstacle_model.dart';

/// 避障服務層的抽象介面。
/// 目前功能組員還沒做好後端，所以先用 [MockObstacleService] 產生假資料，
/// 之後只要新增一個實作真的 WebSocket 連線的 class（例如 WsObstacleService，
/// 連到 ws://localhost:8000/ws/obstacle），畫面完全不用改。
abstract class ObstacleService {
  Stream<ObstacleModel> get obstacleStream;
  void dispose();
}

/// 假資料版本：每 2 秒隨機產生一筆避障狀態，方便先把 UI 串起來測試。
class MockObstacleService implements ObstacleService {
  final _controller = StreamController<ObstacleModel>.broadcast();
  Timer? _timer;
  final _random = Random();

  static const _sampleObjectTypes = ['機車', '變電箱', '電線桿', '廣告立牌'];

  MockObstacleService() {
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _emitSample());
  }

  void _emitSample() {
    final hasObstacle = _random.nextBool();
    if (!hasObstacle) {
      _controller.add(ObstacleModel.empty());
      return;
    }

    final directions = ObstacleDirection.values;
    _controller.add(
      ObstacleModel(
        hasObstacle: true,
        objectType: _sampleObjectTypes[_random.nextInt(_sampleObjectTypes.length)],
        direction: directions[_random.nextInt(directions.length)],
        distanceCm: 50 + _random.nextInt(250),
      ),
    );
  }

  @override
  Stream<ObstacleModel> get obstacleStream => _controller.stream;

  @override
  void dispose() {
    _timer?.cancel();
    _controller.close();
  }
}
