import 'countdown_recognition_service.dart';
import 'countdown_segmenter_service.dart';
import 'countdown_v6_service.dart';

class CountdownV6RecognitionService {
  final CountdownV6Service _cnn = CountdownV6Service();

  Future<CountdownRecognition> recognize(
    CountdownSegmentation segmentation,
  ) async {
    if (segmentation.crops.isEmpty ||
        segmentation.crops.length > 2 ||
        segmentation.crops.length != segmentation.digitCount) {
      throw StateError('CNN v6 數字切割結果異常');
    }

    final digits = <int>[];
    final confidences = <double>[];

    for (final crop in segmentation.crops) {
      final prediction = await _cnn.predictDigit(crop);

      digits.add(prediction.digit);
      confidences.add(prediction.confidence);
    }

    return CountdownRecognition(
      digits: digits,
      confidences: confidences,
      seconds: digits.fold<int>(
        0,
        (value, digit) => value * 10 + digit,
      ),
    );
  }
}
