from pathlib import Path
import argparse
import hashlib
import json

import cv2
import numpy as np
from ultralytics import YOLO

from .orange_guard_v1 import OrangeGuardSegmenter
from .digit_cnn_v6 import DigitRecognizerV6


ROOT = Path(__file__).resolve().parent

EXPECTED = {
    "models/yolo_v7_best.pt":
        "fa6594960a3d18bafc4c01a3fd558f55d9d4b369ebfe034511cee4b703ba1f7d",
    "models/digit_cnn_v6.pt":
        "3ca668a3d4e4849cdae166e5a54d1b9858e5ebd0322b8070b11c68dbd2c329ea",
    "orange_guard_v1.py":
        "b4bb52d6212ba77e48cd7aeadfa5b351f93c760b377dfc5d625af9acdd0be645",
    "countdown_segmenter_v4.py":
        "c153f0402857e2dff773bb6ca89213dcba03969998631d95b52b17bd5e47591b",
}

EXPECTED_CLASSES = {
    0: "countdown_timer",
    1: "pedestrian_green",
    2: "pedestrian_red",
}


def check_assets():
    results = {}

    for name, expected_hash in EXPECTED.items():
        path = ROOT / name

        if not path.is_file():
            raise FileNotFoundError(path)

        h = hashlib.sha256()
        with path.open("rb") as f:
            for chunk in iter(
                lambda: f.read(1024 * 1024), b""
            ):
                h.update(chunk)

        digest = h.hexdigest()

        if digest != expected_hash:
            raise RuntimeError(
                f"SHA-256 mismatch: {name}"
            )

        results[name] = digest

    return results


class TrafficPipelineV7:
    def __init__(self):
        check_assets()

        self.yolo = YOLO(
            str(ROOT / "models/yolo_v7_best.pt")
        )

        names = self.yolo.names

        actual = {
            int(k): str(v)
            for k, v in names.items()
        } if isinstance(names, dict) else {
            i: str(v) for i, v in enumerate(names)
        }

        if actual != EXPECTED_CLASSES:
            raise RuntimeError(
                f"Unexpected YOLO classes: {actual}"
            )

        self.segmenter = OrangeGuardSegmenter(
            ROOT / "countdown_segmenter_v4.py"
        )

        self.recognizer = DigitRecognizerV6(
            ROOT / "models/digit_cnn_v6.pt"
        )

    def predict_bgr(self, image_bgr, conf=0.25, imgsz=640):
        if (
            not isinstance(image_bgr, np.ndarray)
            or image_bgr.dtype != np.uint8
            or image_bgr.ndim != 3
            or image_bgr.shape[2] != 3
            or 0 in image_bgr.shape[:2]
        ):
            raise ValueError(
                "Expected nonempty uint8 HWC BGR image"
            )

        height, width = image_bgr.shape[:2]

        prediction = self.yolo.predict(
            source=image_bgr,
            imgsz=imgsz,
            conf=conf,
            iou=0.5,
            verbose=False
        )[0]

        detections = []

        for box in prediction.boxes:
            cls_id = int(box.cls[0])
            cls_name = EXPECTED_CLASSES[cls_id]

            xyxy = [
                float(v)
                for v in box.xyxy[0].tolist()
            ]

            detections.append({
                "name": cls_name,
                "confidence": float(box.conf[0]),
                "xyxy": xyxy
            })

        red = [
            d for d in detections
            if d["name"] == "pedestrian_red"
        ]
        green = [
            d for d in detections
            if d["name"] == "pedestrian_green"
        ]
        countdowns = [
            d for d in detections
            if d["name"] == "countdown_timer"
        ]

        # 單張影格的保守燈號判斷：
        # 偵測到紅燈優先；多組號誌配對尚未完成。
        light = None

        if red:
            light = "red"
        elif green:
            light = "green"

        result = {
            "model_version": "yolov8n_v7_orange_guard_v1_cnn_v6",
            "light_detected": light is not None,
            "light_color": light,
            "countdown_detected": bool(countdowns),
            "seconds_remaining": None,
            "raw_seconds": None,
            "raw_seconds_unverified": False,
            "digit_count": None,
            "digit_predictions": [],
            "segmentation_strategy": None,
            "countdown_box_xyxy": None,
            "recognition_status": "NO_COUNTDOWN",
            "recognition_error": None,
            "is_safe_to_cross": False,
            "demo_only": True,
            "detections": detections
        }

        if not countdowns:
            return result

        # 暫時使用信心最高的倒數框。
        # 若同畫面有多組號誌，仍需做燈號配對。
        countdown = max(
            countdowns,
            key=lambda d: d["confidence"]
        )

        x1, y1, x2, y2 = (
            int(round(v))
            for v in countdown["xyxy"]
        )

        x1 = max(0, min(width, x1))
        x2 = max(0, min(width, x2))
        y1 = max(0, min(height, y1))
        y2 = max(0, min(height, y2))

        result["countdown_box_xyxy"] = [
            x1, y1, x2, y2
        ]

        if x1 >= x2 or y1 >= y2:
            result["recognition_status"] = "INVALID_ROI"
            return result

        countdown_crop = image_bgr[y1:y2, x1:x2]

        try:
            segmentation = self.segmenter.segment(
                countdown_crop
            )

            crops = segmentation["crops_bgr"]

            result["digit_count"] = int(
                segmentation["digit_count"]
            )
            result["segmentation_strategy"] = (
                segmentation["strategy"]
            )

            recognition = (
                self.recognizer.recognize_countdown_crops(
                    crops
                )
            )

            result["raw_seconds"] = recognition[
                "raw_seconds"
            ]

            result["raw_seconds_unverified"] = True

            result["digit_predictions"] = recognition[
                "digit_predictions"
            ]

            result["recognition_status"] = (
                "RAW_PREDICTION_UNVERIFIED"
            )

        except (RuntimeError, ValueError, KeyError) as e:
            result["recognition_status"] = (
                "RECOGNITION_FAILED"
            )
            result["recognition_error"] = (
                f"{type(e).__name__}: {e}"
            )

        return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--image", type=str)

    args = parser.parse_args()

    hashes = check_assets()

    if args.check:
        print(json.dumps(
            {"asset_integrity": "PASS", "hashes": hashes},
            indent=2,
            ensure_ascii=False
        ))
        return

    if not args.image:
        parser.error("Specify --check or --image PATH")

    pipeline = TrafficPipelineV7()

    image = cv2.imread(args.image)

    if image is None:
        raise FileNotFoundError(args.image)

    result = pipeline.predict_bgr(image)

    print(json.dumps(
        result,
        ensure_ascii=False,
        indent=2
    ))


if __name__ == "__main__":
    main()
