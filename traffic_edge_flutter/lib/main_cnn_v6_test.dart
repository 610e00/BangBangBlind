import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import 'countdown_v6_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(
    debugShowCheckedModeBanner: false,
    home: CnnV6TestPage(),
  ));
}

class CnnV6TestPage extends StatefulWidget {
  const CnnV6TestPage({super.key});

  @override
  State<CnnV6TestPage> createState() => _CnnV6TestPageState();
}

class _CnnV6TestPageState extends State<CnnV6TestPage> {
  late final Future<DigitV6Prediction> _test;

  @override
  void initState() {
    super.initState();
    _test = _runTest();
  }

  Future<DigitV6Prediction> _runTest() async {
    final image = img.Image(width: 48, height: 96);

    for (var y = 0; y < 96; y++) {
      for (var x = 0; x < 48; x++) {
        final foreground =
            x >= 17 && x < 31 && y >= 15 && y < 81;

        image.setPixelRgb(
          x,
          y,
          foreground ? 255 : 0,
          foreground ? 120 : 0,
          0,
        );
      }
    }

    final bytes = Uint8List.fromList(img.encodePng(image));
    debugPrint('CNN V6 TEST: PNG bytes=${bytes.length}');

    final result = await CountdownV6Service()
        .predictDigit(bytes);

    debugPrint(
      'CNN V6 ANDROID PASS: '
      'digit=${result.digit}, '
      'confidence=${result.confidence}, '
      'logits=${result.logits}',
    );

    return result;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('CNN v6 Android 離線測試'),
      ),
      body: Center(
        child: FutureBuilder<DigitV6Prediction>(
          future: _test,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Padding(
                padding: const EdgeInsets.all(20),
                child: SelectableText(
                  '測試失敗：\n${snapshot.error}',
                ),
              );
            }

            if (!snapshot.hasData) {
              return const CircularProgressIndicator();
            }

            final result = snapshot.data!;

            return Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.check_circle,
                    color: Colors.green,
                    size: 64,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Android LiteRT 推論成功',
                    style: TextStyle(fontSize: 20),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '預測數字：${result.digit}',
                    style: const TextStyle(fontSize: 24),
                  ),
                  Text(
                    '信心值：'
                    '${(result.confidence * 100).toStringAsFixed(2)}%',
                  ),
                  const SizedBox(height: 16),
                  SelectableText(
                    'Logits:\n${result.logits}',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    '僅驗證模型執行，不代表數字辨識正確或可安全通行。',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
