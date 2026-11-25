import 'dart:math' as math;

import 'package:flutter/services.dart';

class DigitV6Prediction {
  final int digit;
  final double confidence;
  final List<double> logits;

  const DigitV6Prediction({
    required this.digit,
    required this.confidence,
    required this.logits,
  });
}

class CountdownV6Service {
  static const _channel = MethodChannel('bangbangblind/digit_cnn');

  Future<DigitV6Prediction> predictDigit(Uint8List imageBytes) async {
    final logits = await _channel.invokeListMethod<double>(
      'predictDigitV6',
      imageBytes,
    );

    if (logits == null ||
        logits.length != 10 ||
        logits.any((value) => !value.isFinite)) {
      throw StateError('CNN v6 輸出格式異常');
    }

    var bestIndex = 0;
    for (var i = 1; i < logits.length; i++) {
      if (logits[i] > logits[bestIndex]) {
        bestIndex = i;
      }
    }

    final maxLogit = logits.reduce(math.max);
    final expValues = logits.map((v) => math.exp(v - maxLogit));
    final sum = expValues.reduce((a, b) => a + b);

    return DigitV6Prediction(
      digit: bestIndex,
      confidence: math.exp(logits[bestIndex] - maxLogit) / sum,
      logits: logits,
    );
  }
}
