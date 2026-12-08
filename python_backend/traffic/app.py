import os
import shutil
import tempfile
from pathlib import Path

from fastapi import FastAPI, File, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from traffic_detector import TrafficDetector

YOLO_MODEL_PATH = os.environ.get("YOLO_MODEL_PATH", "models/best.pt")

app = FastAPI(title="紅綠燈辨識模組")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

detector: TrafficDetector | None = None
model_load_error: str | None = None


@app.on_event("startup")
def load_model():
    global detector, model_load_error
    try:
        detector = TrafficDetector(yolo_model_path=YOLO_MODEL_PATH)
    except Exception as error:
        model_load_error = str(error)


@app.get("/health")
def health():
    return {
        "status": "success" if detector else "error",
        "message": "紅綠燈模組運作中" if detector else f"模型未載入：{model_load_error}",
        "data": None,
    }


@app.post("/traffic/detect")
async def detect_traffic_light(image: UploadFile = File(...)):
    if detector is None:
        return JSONResponse(
            status_code=500,
            content={
                "status": "error",
                "message": f"模型未載入，請確認 YOLO_MODEL_PATH 設定正確：{model_load_error}",
                "data": None,
            },
        )

    suffix = Path(image.filename or "upload.jpg").suffix or ".jpg"
    with tempfile.NamedTemporaryFile(suffix=suffix, delete=False) as tmp_file:
        shutil.copyfileobj(image.file, tmp_file)
        tmp_path = tmp_file.name

    try:
        result = detector.detect(tmp_path)
        return JSONResponse(content=result)
    finally:
        Path(tmp_path).unlink(missing_ok=True)