# BangBangBlind — Traffic v7

## 模組概述

本模組負責辨識台灣行人號誌的紅燈、綠燈與倒數秒數。

辨識流程：

YOLOv8n v7 → Orange Guard v1 → CNN v6

## 模型與設定

- YOLOv8n v7：行人號誌及倒數區域偵測
- Orange Guard v1：倒數數字切割
- CNN v6：數字 0–9 分類
- CNN 架構：DigitCNNv3
- CNN 前處理：PIL ResizeWithPadding
- CNN 輸入尺寸：寬 48 × 高 96
- CNN Tensor：3 × 96 × 48
- 即時測試 YOLO 參數：imgsz=960、conf=0.10

## 即時測試架構

iPhone Continuity Camera
→ Android Emulator
→ Flutter Demo
→ Mac FastAPI
→ TrafficPipelineV7

目前推論由 Mac Python 執行，尚未完成 Android
裝置端的 LiteRT 推論整合。

## 測試結果

CNN v6 checkpoint 記錄的最佳驗證準確率：
80.82%，驗證樣本 73 張。

真實路口診斷集：29 組成功分割的倒數影像，
共 58 個數字。人工標籤仍需覆核。

| 前處理 | 單一數字準確率 | 完整秒數準確率 |
|---|---|---|
| 64×64 OpenCV | 32/58 (55.2%) | 9/29 (31.0%) |
| 96×48 OpenCV | 22/58 (37.9%) | 4/29 (13.8%) |
| 48×96 PIL | 28/58 (48.3%) | 7/29 (24.1%) |

此為同一測試片段的小型診斷集，
不能代表整體道路辨識準確率。

## 已知限制

1. CNN 對部分 LED 數字仍有明顯誤判。
2. YOLO 可能漏框或包含非倒數區域。
3. Orange Guard 部分影格切割失敗。
4. 原始秒數缺乏可靠時序穩定與號誌配對。
5. Android 端尚未完成完整 LiteRT 部署。
6. 現有 64×64 CNN TFLite 模型尚未同步目前
   Mac 端的 48×96 PIL 前處理。

## 安全限制

本版本僅供研究、測試與展示。
原始秒數尚未通過通行安全驗證。

is_safe_to_cross = false

不得直接作為視障者實際過馬路的安全依據。

## 啟動方式

從專案根目錄執行：

```bash
python -m uvicorn python_backend.traffic_v7.live_api:app --host 127.0.0.1 --port 8005
```

模型完整性檢查：

```bash
python -m python_backend.traffic_v7.traffic_pipeline --check
```

## 後續改善

- 補充真實路口數字資料，改善 CNN v7
- 分析混淆數字與分割失敗案例
- 使用獨立場景測試泛化能力
- 完成 Android LiteRT 推論整合
