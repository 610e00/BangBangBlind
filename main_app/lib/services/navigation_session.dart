import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/feature_models.dart';
import 'announcer.dart';
import 'audio_priority_service.dart';
import 'http_navigation_service.dart';
import 'keep_alive.dart';
import 'navigation_service.dart';
import 'place_search_service.dart';

/// 全 App 共用的「導航進行中」狀態（v16 新增）。
///
/// 為什麼需要：原本導航的狀態放在「帶我去」那一頁裡，離開那一頁就會被銷毀、
/// 導航跟著停止。現在狀態放在這裡，離開頁面、切到別的功能導航都會繼續，
/// 只有「停止導航」（按鈕或說「停止導航」）、或抵達目的地才會結束。
class NavigationSession extends ChangeNotifier {
  NavigationSession._();
  static final NavigationSession instance = NavigationSession._();

  final NavigationService _service = HttpNavigationService();
  StreamSubscription<NavigationModel>? _sub;

  NavigationModel? currentStep;
  bool isNavigating = false;
  String? errorMessage;
  String? etaText;
  String? destinationName;
  String? destinationText;
  String? lastGuidance;

  /// 只有「指示內容真的變了」才重新播報，避免後端每 5 秒回報一次就打斷上一句
  String? _lastSpoken;

  void begin(String destination, PlaceCandidate? place) {
    _sub?.cancel();
    isNavigating = true;
    currentStep = null;
    errorMessage = null;
    etaText = null;
    destinationName = null;
    destinationText = destination;
    lastGuidance = null;
    _lastSpoken = null;
    notifyListeners();
    // v19：導航期間螢幕變黑也要繼續
    BgKeepAlive.start('location', '導航中：$destination');

    _sub = _service.startNavigation(destination, place: place).listen(
      (step) {
        currentStep = step;
        errorMessage = null;
        if (step.etaText != null) etaText = step.etaText;
        if (step.destinationName != null) destinationName = step.destinationName;
        notifyListeners();

        if (step.guidance != null) {
          lastGuidance = step.guidance;
          Announcer.say(step.guidance!, priority: 5);
        }

        if (step.instruction != _lastSpoken) {
          _lastSpoken = step.instruction;
          final parts = <String>[];
          if (step.destinationName != null) {
            parts.add('正在為您導航至${step.destinationName}');
          }
          if (step.distanceText != null) parts.add('全程約${step.distanceText}');
          if (step.etaText != null) parts.add('預計${step.etaText}後抵達');
          parts.add(step.instruction);
          Announcer.say(parts.join('。'), priority: 5);
        }

        if (step.arrived) {
          isNavigating = false;
          BgKeepAlive.stop('location');
          notifyListeners();
        }
      },
      onError: (error) {
        // 偶發的定位錯誤不中斷導航，下一次成功會自動清掉
        errorMessage = error.toString();
        notifyListeners();
      },
    );
  }

  Future<void> markArrived() async {
    final step = await _service.reportArrived();
    currentStep = step;
    isNavigating = false;
    errorMessage = null;
    BgKeepAlive.stop('location');
    notifyListeners();
    Announcer.say(step.instruction, priority: 5);
  }

  /// 停止導航。[announce]＝true 時會說「已停止導航」。
  void stop({bool announce = false}) {
    _sub?.cancel();
    _sub = null;
    _service.stopNavigation();
    final was = isNavigating;
    BgKeepAlive.stop('location');
    isNavigating = false;
    currentStep = null;
    etaText = null;
    destinationName = null;
    lastGuidance = null;
    _lastSpoken = null;
    notifyListeners();
    // 停止導航＝立刻把還在唸的導航語音停掉（不然會繼續唸完那一句）
    AudioPriorityService().stop().whenComplete(() {
      if (announce) {
        Announcer.say(was ? '已停止導航' : '目前沒有在導航', priority: 3);
      }
    });
  }
}
