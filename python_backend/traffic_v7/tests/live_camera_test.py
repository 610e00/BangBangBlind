import argparse
import time
from collections import deque

import cv2
import numpy as np

from python_backend.traffic_v7.traffic_pipeline import TrafficPipelineV7


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--camera", type=int, default=0)
    parser.add_argument("--imgsz", type=int, default=640)
    parser.add_argument("--conf", type=float, default=0.25)
    args = parser.parse_args()

    pipeline = TrafficPipelineV7()

    cap = cv2.VideoCapture(args.camera, cv2.CAP_AVFOUNDATION)

    if not cap.isOpened():
        raise RuntimeError(
            f"無法開啟 Camera {args.camera}，"
            "請確認 macOS 相機權限及鏡頭連接"
        )

    cap.set(cv2.CAP_PROP_FRAME_WIDTH, 640)
    cap.set(cv2.CAP_PROP_FRAME_HEIGHT, 480)
    cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)

    durations = deque(maxlen=30)
    statuses = deque(maxlen=30)

    total_frames = 0
    detected_frames = 0

    print("===== Traffic v7 Live Camera Test =====")
    print("Camera:", args.camera)
    print("YOLO imgsz:", args.imgsz)
    print("YOLO conf:", args.conf)
    print("Press Q to exit")

    try:
        while True:
            ok, frame = cap.read()
            if not ok:
                print("Camera frame read failed")
                break

            started = time.perf_counter()

            # YOLO：每幀推論
            yolo_result = pipeline.yolo.predict(
                source=frame,
                imgsz=args.imgsz,
                conf=args.conf,
                iou=0.5,
                verbose=False
            )[0]

            countdown_candidates = []
            has_green = False
            has_red = False

            for box in yolo_result.boxes:
                cls_id = int(box.cls[0])
                confidence = float(box.conf[0])
                xyxy = [
                    int(v) for v in box.xyxy[0].tolist()
                ]

                label = pipeline.yolo.names[cls_id]

                if label == "countdown_timer":
                    countdown_candidates.append(
                        (confidence, xyxy)
                    )
                elif label == "pedestrian_green":
                    has_green = True
                elif label == "pedestrian_red":
                    has_red = True

                x1, y1, x2, y2 = xyxy
                cv2.rectangle(
                    frame, (x1, y1), (x2, y2),
                    (0, 220, 255), 2
                )
                cv2.putText(
                    frame,
                    f"{label} {confidence:.2f}",
                    (x1, max(20, y1 - 7)),
                    cv2.FONT_HERSHEY_SIMPLEX,
                    0.45, (255, 255, 255), 1
                )

            raw_seconds = None
            status = "NO_COUNTDOWN"

            if countdown_candidates:
                detected_frames += 1

                _, (x1, y1, x2, y2) = max(
                    countdown_candidates,
                    key=lambda item: item[0]
                )

                h, w = frame.shape[:2]
                x1 = max(0, min(w, x1))
                x2 = max(0, min(w, x2))
                y1 = max(0, min(h, y1))
                y2 = max(0, min(h, y2))

                roi = frame[y1:y2, x1:x2].copy()

                if roi.size:
                    try:
                        segmented = pipeline.segmenter.segment(roi)

                        crops = segmented["crops_bgr"]

                        if len(crops) not in (1, 2):
                            raise ValueError(
                                "Unexpected digit count"
                            )

                        recognized = (
                            pipeline.recognizer
                            .recognize_countdown_crops(crops)
                        )

                        raw_seconds = recognized["raw_seconds"]
                        status = "RAW_UNVERIFIED"

                    except (
                        ValueError,
                        RuntimeError,
                        KeyError,
                        TypeError
                    ):
                        status = "RECOGNITION_FAILED"

            elapsed = time.perf_counter() - started
            durations.append(elapsed)
            statuses.append(raw_seconds)

            total_frames += 1

            fps = 1.0 / (
                sum(durations) / len(durations)
            )

            # 未做同組燈號配對，僅顯示偵測到的類別
            light_text = (
                "RED DETECTED" if has_red
                else "GREEN DETECTED" if has_green
                else "UNKNOWN"
            )

            lines = [
                f"Inference FPS: {fps:.1f}",
                f"Light: {light_text}",
                f"Raw countdown: {raw_seconds}",
                f"Status: {status}",
                "Safe to cross: NOT VERIFIED",
                "Press Q to exit"
            ]

            for i, line in enumerate(lines):
                cv2.putText(
                    frame, line,
                    (12, 28 + i * 26),
                    cv2.FONT_HERSHEY_SIMPLEX,
                    0.6, (0, 255, 255), 2
                )

            cv2.imshow(
                "BangBangBlind Traffic v7 - Live Test",
                frame
            )

            if cv2.waitKey(1) & 0xFF == ord("q"):
                break

    finally:
        cap.release()
        cv2.destroyAllWindows()

    print("\n===== Live Test Summary =====")
    print("Processed frames:", total_frames)
    print("Countdown candidate frames:", detected_frames)

    if total_frames:
        print(
            "Candidate detection rate:",
            round(detected_frames / total_frames * 100, 2),
            "%"
        )

    if durations:
        print(
            "Recent inference FPS:",
            round(len(durations) / sum(durations), 2)
        )

    print("Recent raw seconds:", list(statuses))
    print("Safety validation: NOT COMPLETED")


if __name__ == "__main__":
    main()
