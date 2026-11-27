class ObstacleConfig {
  const ObstacleConfig._();

  // 是否開啟 TTC 避障警示
  // false：只計算 TTC，不播放避障語音或提示音
  // true：根據 TTC 判斷危險程度，播放語音或提示音
  static const bool enableTtcAlerts = false;

  // 是否顯示每張影格的測試紀錄
  // true：輸出辨識類別、信心值、TTC 秒數等資料，方便檢查
  static const bool enableFrameCsvLog = false;

  // ========== YOLO / 信心值 ==========
  static const double yoloConfidence = 0.25;
  static const double yoloIou = 0.45;
  static const double trackingMinConfidence = 0.40;
  static const double poleMinConfidence = 0.45;
  static const double overhangMinConfidence = 0.50;
  static const double boxMinConfidence = 0.55;

  // 四個類別的正規化名稱
  static const Set<String> knownKinds = {
    'pole',
    'transformer box',
    'ground billboard',
    'rear overhang',
  };

  // 統一類別字串
  static String normalizeKind(String raw) {
    return raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[_\-]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ');
  }

  static bool isKnownKind(String raw) =>
      knownKinds.contains(normalizeKind(raw));

  static double minConfidence(String kind) {
    switch (normalizeKind(kind)) {
      case 'pole':
        return poleMinConfidence;
      case 'rear overhang':
        return overhangMinConfidence;
      case 'transformer box':
      case 'ground billboard':
        return boxMinConfidence;
      default:
        return 1.0;
    }
  }

  // ========== 同影格重複框 ==========
  static const bool enableCrossClassDedup = true;
  static const double duplicateIou = 0.60;
  static const double duplicateCenterDistance = 0.06;
  static const double duplicateAreaRatio = 0.55;
  static const Duration dedupLogEvery = Duration(seconds: 2);

  // ========== Tracker ==========
  static const Duration trackerNormalMatch =
      Duration(milliseconds: 700);
  static const Duration trackerDormantRecovery =
      Duration(milliseconds: 2500);
  static const double trackerMinIou = 0.15;
  static const double trackerMaxCenterDistance = 0.10;
  static const double trackerMinAreaRatio = 0.30;
  static const double trackerDormantMaxDistance = 0.07;
  static const double trackerDormantMinAreaRatio = 0.55;
  static const double trackerMaxPredictionShift = 0.12;
  static const Duration trackerVelocityMaxGap =
      Duration(milliseconds: 500);
  static const Duration trackerHitsResetGap =
      Duration(milliseconds: 800);
  static const int minTrackHits = 3;
  static const int classVoteWindow = 5;
  static const int classVoteMin = 4;
  static const double trackerReliableCenterMaxWidth = 0.75;
  static const Duration trackerReliableCenterAge =
      Duration(milliseconds: 1200);

  // ========== TTC Estimator ==========
  static const Duration ttcWindow =
      Duration(milliseconds: 1500);
  static const Duration ttcMinSpan =
      Duration(milliseconds: 650);
  static const Duration ttcMaxSampleGap =
      Duration(milliseconds: 450);
  static const int ttcMinSamples = 6;
  static const double ttcMinR2 = 0.78;
  static const double ttcMinFittedGrowth = 0.06;
  static const double ttcMaxWidthJump = 0.35;
  static const double ttcClassChangeJump = 0.15;
  static const double ttcMaxCenterJump = 0.14;
  static const double ttcMaxCenterSpeed = 0.65;
  static const double ttcEdgeMargin = 0.012;
  static const double ttcMaxSeconds = 20.0;

  // ========== Decision：位置 ==========
  static const double centralLeft = 0.30;
  static const double centralRight = 0.70;
  static const double centralOverlapRatio = 0.35;
  static const int centralOverlapHits = 3;
  static const double sideBoundaryMargin = 0.05;
  static const double largeBoxReferenceWidth = 0.85;

  // ========== Decision：警示秒數 ==========
  static const double firstTtc = 3.5;
  static const double urgentTtc = 2.0;
  static const double sideTtc = 2.0;
  static const double urgentReleaseTtc = 2.8;
  static const double firstReleaseTtc = 4.5;
  static const double sideReleaseTtc = 2.5;

  static const Duration releaseConfirm =
      Duration(milliseconds: 700);

  // ========== HOLD 與解除 ==========
  // 短暫漏框，仍保留原警示狀態的時間。
  static const Duration missingAudioHold =
      Duration(milliseconds: 700);

  // 第二階段遇到 TTC 失效或漏框時
  static const Duration holdUrgentBeepMax =
      Duration(milliseconds: 1200);

  // 側邊 TTC 失效時，保留側邊狀態的時間
  static const Duration sideHoldMax =
      Duration(seconds: 1);

  static const Duration outsideConfirm =
      Duration(seconds: 1);

  // Decision 記憶超過此時間沒看到，才回收並允許重播語音
  static const Duration staleTrackCleanup =
      Duration(seconds: 7);

  // ========== 多物體 ==========
  static const double ttcTieSeconds = 0.30;
  static const double multiObjectTtcGap = 0.30;
  static const bool enableLargeCentralFallback = false;

  // ========== 聲音 ==========
  static const Duration fastBeepEvery =
      Duration(milliseconds: 600);
  static const Duration speechGap =
      Duration(milliseconds: 1200);
  static const Duration speechQueueMaxAge =
      Duration(seconds: 4);

  static const Duration toneProtect =
      Duration(milliseconds: 300);

  // 音效回呼超過此時間未完成，允許送新短音。
  static const Duration toneBusyTimeout =
      Duration(seconds: 1);

  // ========== 鏡頭與 Log ==========
  static const Duration cameraTimeout =
      Duration(seconds: 5);
  static const Duration maxCaptureAge =
      Duration(seconds: 5);
  static const Duration diagnosticLogEvery =
      Duration(seconds: 2);
}
