# Face Recognition Model Sources & Licenses

This document records the verified ONNX model provenance, metadata, and licenses for the files in `models/` and `frontend/assets/models/`.

## 1. Active Models (Bundled in Backend & Flutter Android)

### A. Face Detector & 5-Point Landmarks — `face_detection_yunet_2023mar.onnx`
- **Source:** OpenCV Zoo (`opencv/opencv_zoo`, `models/face_detection_yunet`)
- **License:** MIT License (permits commercial and non-commercial use, modification, and redistribution with copyright and permission notice)
- **Format & Compatibility:**
  - File size: `232,589` bytes (self-contained, no external `.data` file)
  - Producer: `pytorch 1.7`, IR version `6`, Opset `11`
  - Input: `input` — `float32[1, 3, 640, 640]`, BGR in `[0.0, 255.0]` (letterboxed)
  - Outputs: 12 tensors (`cls_8/16/32`, `obj_8/16/32`, `bbox_8/16/32`, `kps_8/16/32`)

### B. Face Embedding Recognizer — `face_recognizer.onnx` + `face_recognizer.data`
- **Source:** Qualcomm AI Hub Workbench (`qai_hub_models.models.mobile_facenet`, MobileFaceNet architecture)
- **License:**
  - `qai_hub_models` recipe/framework: BSD-3-Clause
  - MobileFaceNet model structure: Apache-2.0
  - Pre-trained weights note (`LR-01`/`LR-02`): Upstream MobileFaceNet checkpoints are trained with ArcFace loss on MS-Celeb-1M; verify research/commercial deployment terms during `LR-01`/`LR-02` governance sign-off (`docs/RELEASE_CHECKLIST.md`).
- **Format & Compatibility:**
  - File sizes: `377,461` bytes (`.onnx`) + `3,947,008` bytes (external weights `.data`)
  - Producer: `Qualcomm AI Hub Workbench` (`aihub-2026.11.20.0`), IR version `10`, Opset `21` (requires ONNX Runtime >= 1.18; Android uses `com.microsoft.onnxruntime:onnxruntime-android:1.22.0`)
  - Inputs: `img1` — `float32[1, 3, 112, 112]`, `img2` — `float32[1, 3, 112, 112]`, RGB in `[0.0, 1.0]`
  - Internal graph operations: subtracts ImageNet mean `(0.485, 0.456, 0.406)` and divides by std `(0.229, 0.224, 0.225)` internally, horizontally flips each input, and sums original + flipped embeddings
  - Output: `embeddings` — `float32[2, 128]` unnormalized vectors (externally L2-normalized to 128 floats)

## 2. Unused Model in `models/` (Not Bundled in Flutter)

### `face_detector.onnx` + `face_detector.data`
- **Source:** Qualcomm AI Hub Workbench (`aihub-2026.11.20.0`, RetinaFace-style MobileNet0.25 detector)
- **Format:** IR version `10`, Opset `21`; input `image` `float32[1, 3, 640, 640]`; outputs `bbox_regressions [1, 16800, 4]`, `classifications [1, 16800, 2]`, `landmark_regressions [1, 16800, 10]`.
- **Status:** Unused. The active backend (`app/services/face_engine.py`) and Flutter Android app both use `face_detection_yunet_2023mar.onnx` (MIT, self-contained, verified 5-landmark decoding).
