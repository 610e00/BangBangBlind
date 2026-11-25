"""
BangBangBlind Traffic v7 - Live diagnostic API

Mac-based prototype for Android emulator camera tests.
This is NOT Android on-device LiteRT inference.

Run:
python -m uvicorn python_backend.traffic_v7.live_api:app \
  --host 127.0.0.1 --port 8005
"""

from contextlib import asynccontextmanager
from pathlib import Path
from threading import Lock
from time import perf_counter
import io
import logging

import cv2
import numpy as np
from fastapi import FastAPI, UploadFile, File, HTTPException
from fastapi.concurrency import run_in_threadpool

from .traffic_pipeline import TrafficPipelineV7


logging.basicConfig(level=logging.INFO)
logger = logging.getLogger("traffic_v7.live")

pipeline = None
inference_lock = Lock()
frame_number = 0

MAX_BYTES = 8 * 1024 * 1024
MAX_PIXELS = 3840 * 2160


@asynccontextmanager
async def lifespan(app: FastAPI):
    global pipeline

    logger.info("Loading TrafficPipelineV7...")
    pipeline = TrafficPipelineV7()
    logger.info("TrafficPipelineV7 loaded")

    yield
    pipeline = None


app = FastAPI(
    title="BangBangBlind Traffic v7 Live Test",
    lifespan=lifespan,
)


@app.get("/")
def health():
    return {
        "status": "ok",
        "version": "traffic_v7",
        "mode": "mac_python_diagnostic",
        "models_loaded": pipeline is not None,
        "safe_to_cross_enabled": False,
    }


def run_inference(image):
    global frame_number

    with inference_lock:
        started = perf_counter()

        # 使用實際存在的 Python Pipeline 介面。
        result = pipeline.predict_bgr(
            image,
            conf=0.10,
            imgsz=960,
        )

        inference_ms = round(
            (perf_counter() - started) * 1000, 1
        )

        frame_number += 1
        current_frame = frame_number

    return result, inference_ms, current_frame


@app.post("/traffic/detect")
async def traffic_detect(file: UploadFile = File(...)):
    if pipeline is None:
        raise HTTPException(
            status_code=503,
            detail="Model not loaded",
        )

    request_started = perf_counter()

    content = await file.read(MAX_BYTES + 1)

    if not content:
        raise HTTPException(400, "沒有收到圖片")

    if len(content) > MAX_BYTES:
        raise HTTPException(413, "圖片超過 8 MB")

    image = cv2.imdecode(
        np.frombuffer(content, dtype=np.uint8),
        cv2.IMREAD_COLOR,
    )

    if image is None:
        raise HTTPException(400, "無法解碼圖片")

    height, width = image.shape[:2]

    if width * height > MAX_PIXELS:
        raise HTTPException(413, "圖片解析度過高")

    try:
        result, inference_ms, index = (
            await run_in_threadpool(
                run_inference, image
            )
        )
    except Exception:
        logger.exception("Frame inference failed")
        raise HTTPException(
            status_code=500,
            detail="新版辨識流程執行失敗",
        )

    # TRAFFIC_V7_DIAGNOSTIC_CAPTURE
    # 僅保存倒數 ROI，不儲存完整街景。
    try:
        from pathlib import Path
        import json
        from .digit_cnn_v6 import preprocess_digit_crop_bgr

        diagnostic_dir = (
            Path(__file__).resolve().parent
            / "diagnostics"
            / "cnn_capture_48x96"
        )
        diagnostic_dir.mkdir(parents=True, exist_ok=True)

        completed = list(diagnostic_dir.glob("frame_*/result.json"))

        if (
            len(completed) < 30
            and result.get("countdown_detected")
            and result.get("countdown_box_xyxy")
        ):
            x1, y1, x2, y2 = (
                int(v)
                for v in result["countdown_box_xyxy"]
            )

            if x1 < x2 and y1 < y2:
                frame_dir = diagnostic_dir / f"frame_{index:05d}"
                frame_dir.mkdir(parents=True, exist_ok=True)

                roi = image[y1:y2, x1:x2].copy()

                def save_image(name, image_data):
                    target = frame_dir / name
                    if not cv2.imwrite(str(target), image_data):
                        raise RuntimeError(
                            f"Failed to save {target}"
                        )

                save_image("01_yolo_countdown.png", roi)

                info = {
                    "frame": index,
                    "countdown_box_xyxy": [x1, y1, x2, y2],
                    "roi_shape": list(roi.shape),
                    "light_color": result.get("light_color"),
                    "raw_seconds": result.get("raw_seconds"),
                    "digit_count": result.get("digit_count"),
                    "recognition_status": result.get(
                        "recognition_status"
                    ),
                    "recognition_error": result.get(
                        "recognition_error"
                    ),
                    "segmentation_strategy": result.get(
                        "segmentation_strategy"
                    ),
                    "digit_predictions": result.get(
                        "digit_predictions", []
                    ),
                }

                try:
                    segmentation = pipeline.segmenter.segment(roi)
                    crops = segmentation["crops_bgr"]

                    info["diagnostic_digit_count"] = (
                        segmentation["digit_count"]
                    )
                    info["diagnostic_boxes_xyxy"] = (
                        segmentation["boxes_xyxy"]
                    )
                    info["diagnostic_strategy"] = (
                        segmentation["strategy"]
                    )

                    for digit_index, crop in enumerate(crops):
                        save_image(
                            f"02_digit_{digit_index}.png",
                            crop
                        )

                        tensor = preprocess_digit_crop_bgr(crop)

                        rgb = (
                            tensor.permute(1, 2, 0)
                            .numpy() * 255
                        ).clip(0, 255).astype("uint8")

                        cnn_bgr = cv2.cvtColor(
                            rgb, cv2.COLOR_RGB2BGR
                        )

                        save_image(
                            f"03_cnn_input_{digit_index}.png",
                            cnn_bgr
                        )

                except Exception as segment_error:
                    info["diagnostic_error"] = (
                        f"{type(segment_error).__name__}: "
                        f"{segment_error}"
                    )

                (frame_dir / "result.json").write_text(
                    json.dumps(
                        info,
                        indent=2,
                        ensure_ascii=False
                    ),
                    encoding="utf-8"
                )

                logger.info(
                    "Diagnostic saved frame=%s raw=%s",
                    index,
                    result.get("raw_seconds")
                )

    except Exception:
        logger.exception(
            "Diagnostic capture failed frame=%s",
            index
        )

    raw = result.get("raw_seconds")
    light = result.get("light_color")

    digit_predictions = result.get(
        "digit_predictions", []
    )

    digit_confidences = [
        float(p["confidence"])
        for p in digit_predictions
        if isinstance(p, dict)
        and isinstance(p.get("confidence"), (float, int))
    ]

    confidence = (
        min(digit_confidences)
        if digit_confidences else None
    )

    total_ms = round(
        (perf_counter() - request_started) * 1000,
        1,
    )

    logger.info(
        "frame=%s light=%s countdown=%s raw=%s "
        "inference_ms=%.1f api_ms=%.1f",
        index,
        light,
        result.get("countdown_detected"),
        raw,
        inference_ms,
        total_ms,
    )

    # 與上一版 Flutter JSON 外層格式相容。
    # 刻意不將未驗證秒數送入倒數追蹤。
    return {
        "status": "success",
        "message": "Traffic v7 diagnostic frame completed",
        "data": {
            "light_detected": result.get(
                "light_detected", False
            ),
            "light_color": None,
            "diagnostic_light_color": light,
            "countdown_detected": result.get(
                "countdown_detected", False
            ),
            "seconds_remaining": None,
            "raw_seconds": None,
            "diagnostic_raw_seconds": raw,
            "raw_seconds_unverified": raw is not None,
            "cnn_confidence": confidence,
            "digit_count": result.get("digit_count"),
            "digit_predictions": digit_predictions,
            "recognition_status": result.get(
                "recognition_status"
            ),
            "detections": result.get("detections", []),
            "inference_ms": inference_ms,
            "api_ms": total_ms,
            "frame_number": index,
            "is_safe_to_cross": False,
            "demo_only": True,
            "tracking_disabled": True,
        },
    }
