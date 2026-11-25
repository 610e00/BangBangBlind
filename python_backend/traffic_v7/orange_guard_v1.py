
from pathlib import Path
import importlib.util
import hashlib

import cv2
import numpy as np

EXPECTED_V4_SHA = (
    "c153f0402857e2dff773bb6ca89213dcba03969998631d95b52b17bd5e47591b"
)

ORANGE_LOWER = (5, 90, 160)
ORANGE_UPPER = (40, 255, 255)

AR_THRESHOLD = 0.62
MIN_WIDTH_RATIO = 0.35
MIN_ROI_WIDTH_FRACTION = 0.20


def _hash_file(path):
    return hashlib.sha256(
        Path(path).read_bytes()
    ).hexdigest()


def _load_module(path, name):
    spec = importlib.util.spec_from_file_location(
        name, str(path)
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class OrangeGuardSegmenter:

    def __init__(self, v4_path):

        self.v4_path = Path(v4_path)

        if _hash_file(self.v4_path) != EXPECTED_V4_SHA:
            raise RuntimeError(
                "Original v4 SHA-256 mismatch"
            )

        # 分開載入，避免實驗修改正式版
        self.official = _load_module(
            self.v4_path,
            "orange_guard_official_v4"
        )
        self.guarded = _load_module(
            self.v4_path,
            "orange_guard_isolated_v4"
        )

        choose_original = (
            self.guarded._choose_two_digit_candidates
        )

        def guarded_choose(candidates, w):
            selected, valid = choose_original(
                candidates, w
            )

            if selected is None:
                return selected, valid

            # 使用 v4 原始候選框轉換方式
            boxes = [
                self.guarded._candidate_to_box(
                    candidate, w, 100
                )
                for candidate in selected
            ]

            widths = [
                int(box[2] - box[0])
                for box in boxes
            ]

            if len(widths) != 2 or min(widths) <= 0:
                return None, valid

            ratio = min(widths) / max(widths)
            fraction = min(widths) / w

            if (
                ratio < MIN_WIDTH_RATIO
                or fraction < MIN_ROI_WIDTH_FRACTION
            ):
                return None, valid

            return selected, valid

        self.guarded._choose_two_digit_candidates = (
            guarded_choose
        )

    def segment(self, image_bgr):

        self.official._validate_bgr(image_bgr)

        h, w = image_bgr.shape[:2]

        hsv = cv2.cvtColor(
            image_bgr, cv2.COLOR_BGR2HSV
        )

        mask = cv2.inRange(
            hsv,
            np.array(ORANGE_LOWER, dtype=np.uint8),
            np.array(ORANGE_UPPER, dtype=np.uint8)
        )

        bbox = self.official._foreground_bbox(mask)

        if bbox is None:
            raise RuntimeError(
                "No Orange HSV foreground"
            )

        count, ratio = (
            self.official._estimate_digit_count(
                mask, bbox
            )
        )

        if count == 1:

            x1, y1, x2, y2 = map(int, bbox)

            px = max(2, round(w * 0.018))
            py = max(2, round(h * 0.030))

            boxes = [[
                max(0, x1 - px),
                max(0, y1 - py),
                min(w, x2 + px),
                min(h, y2 + py)
            ]]

            strategy = "orange_single"

        else:

            result = (
                self.guarded.segment_countdown_digits(
                    image_bgr
                )
            )

            if (
                int(result["digit_count"]) != 2
                or len(result["boxes_xyxy"]) != 2
            ):
                raise RuntimeError(
                    "Orange expects two digits, "
                    "but guarded v4 returned "
                    "a different count"
                )

            boxes = [
                list(map(int, box))
                for box in result["boxes_xyxy"]
            ]

            strategy = (
                "orange_double_"
                + result["strategy"]
            )

        crops = []

        for x1, y1, x2, y2 in boxes:

            if not (
                0 <= x1 < x2 <= w
                and 0 <= y1 < y2 <= h
            ):
                raise RuntimeError(
                    "Invalid digit bounding box"
                )

            crop = image_bgr[
                y1:y2, x1:x2
            ].copy()

            if crop.size == 0:
                raise RuntimeError("Empty digit crop")

            crops.append(crop)

        return {
            "digit_count": int(count),
            "boxes_xyxy": boxes,
            "crops_bgr": crops,
            "strategy": strategy,
            "orange_ratio": float(ratio)
        }
