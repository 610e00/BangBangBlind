from pathlib import Path
import hashlib

import cv2
import numpy as np
import torch
from torch import nn


EXPECTED_SHA = (
    "3ca668a3d4e4849cdae166e5a54d1b9858e5"
    "ebd0322b8070b11c68dbd2c329ea"
)


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


class DigitCNNv3(nn.Module):
    def __init__(self):
        super().__init__()

        self.features = nn.Sequential(
            nn.Conv2d(3, 32, 3, padding=1),
            nn.BatchNorm2d(32),
            nn.ReLU(),
            nn.MaxPool2d(2),

            nn.Conv2d(32, 64, 3, padding=1),
            nn.BatchNorm2d(64),
            nn.ReLU(),
            nn.MaxPool2d(2),

            nn.Conv2d(64, 128, 3, padding=1),
            nn.BatchNorm2d(128),
            nn.ReLU(),
            nn.MaxPool2d(2),
        )

        self.pool = nn.AdaptiveAvgPool2d((1, 1))

        self.classifier = nn.Sequential(
            nn.Dropout(0.3),
            nn.Linear(128, 10),
        )

    def forward(self, x):
        x = self.features(x)
        x = self.pool(x)
        x = torch.flatten(x, 1)
        return self.classifier(x)


def preprocess_digit_crop_bgr(image_bgr):
    if (
        not isinstance(image_bgr, np.ndarray)
        or image_bgr.dtype != np.uint8
        or image_bgr.ndim != 3
        or image_bgr.shape[2] != 3
        or 0 in image_bgr.shape[:2]
    ):
        raise ValueError("Expected nonempty uint8 HWC BGR crop")

    # 完全對齊 Colab ResizeWithPadding((48, 96))
    # 注意：PIL 的 size 順序是 (width, height)
    from PIL import Image

    image_rgb = cv2.cvtColor(
        image_bgr, cv2.COLOR_BGR2RGB
    )
    image = Image.fromarray(image_rgb)

    target_w, target_h = 48, 96

    width, height = image.size
    scale = min(
        target_w / width,
        target_h / height
    )

    new_w = max(1, round(width * scale))
    new_h = max(1, round(height * scale))

    image = image.resize(
        (new_w, new_h),
        Image.Resampling.BILINEAR
    )

    canvas = Image.new(
        "RGB",
        (target_w, target_h),
        (0, 0, 0)
    )

    canvas.paste(
        image,
        (
            (target_w - new_w) // 2,
            (target_h - new_h) // 2
        )
    )

    array = (
        np.asarray(canvas, dtype=np.float32)
        / 255.0
    )

    chw = np.ascontiguousarray(
        array.transpose(2, 0, 1)
    )

    return torch.from_numpy(chw)


class DigitRecognizerV6:
    def __init__(self, model_path, device="cpu"):
        path = Path(model_path)

        if not path.is_file():
            raise FileNotFoundError(path)

        if sha256_file(path) != EXPECTED_SHA:
            raise RuntimeError("CNN v6 SHA-256 mismatch")

        # 只載入自己已驗證的 checkpoint
        checkpoint = torch.load(
            path,
            map_location="cpu",
            weights_only=True
        )

        if not isinstance(checkpoint, dict):
            raise RuntimeError("Invalid CNN checkpoint")

        state = checkpoint.get("model_state_dict")

        if not isinstance(state, dict):
            raise RuntimeError("Missing model_state_dict")

        # 預期類別順序為數字0至9
        class_names = checkpoint.get("class_names")
        if class_names is not None:
            if isinstance(class_names, dict):
                labels = [
                    str(class_names.get(
                        i, class_names.get(str(i))
                    ))
                    for i in range(10)
                ]
            else:
                labels = [str(x) for x in class_names]

            if labels != [str(i) for i in range(10)]:
                raise RuntimeError(
                    f"Unexpected CNN class order: {labels}"
                )

        self.device = torch.device(device)
        self.model = DigitCNNv3().to(self.device)

        self.model.load_state_dict(state, strict=True)
        self.model.eval()

    @torch.inference_mode()
    def recognize_digit_bgr(self, image_bgr):
        x = preprocess_digit_crop_bgr(
            image_bgr
        ).unsqueeze(0).to(self.device)

        logits = self.model(x)
        probs = torch.softmax(logits, dim=1)[0]

        digit = int(torch.argmax(probs).item())
        confidence = float(probs[digit].item())

        return {
            "digit": digit,
            "confidence": confidence,
            "probabilities": [
                float(p) for p in probs.cpu().tolist()
            ],
        }

    def recognize_countdown_crops(self, crops):
        if len(crops) not in (1, 2):
            raise ValueError("Expected 1 or 2 digit crops")

        results = [
            self.recognize_digit_bgr(crop)
            for crop in crops
        ]

        digits = [r["digit"] for r in results]

        value = int("".join(str(d) for d in digits))

        return {
            "raw_seconds": value,
            "digits": digits,
            "digit_predictions": results,
            "min_digit_confidence": min(
                r["confidence"] for r in results
            ),
        }
