"""Face signature service (interface IFaceSignature, INT-07, Table 4.23).

The backend creates the face signature at enrolment, then DISCARDS the photo (DD-07).
Production engine uses YuNet (face_detection_yunet_2023mar.onnx) for 5-landmark detection,
2D Procrustes similarity alignment to 112x112 RGB, and MobileFaceNet (face_recognizer.onnx)
for 128-float L2-normalized embeddings. The Flutter Android app runs the exact same models
and math offline on-device.
"""
import hashlib
import math
import struct
from functools import lru_cache
from io import BytesIO
from pathlib import Path
from typing import Protocol

from PIL import Image, ImageOps

from app.core.config import settings
from app.core.errors import api_error

# Standard ArcFace 112x112 reference coordinates for 5 facial landmarks:
# right eye, left eye, nose tip, right mouth corner, left mouth corner.
ARCFACE_DST = (
    (38.2946, 51.6963),
    (73.5318, 51.5014),
    (56.0252, 71.7366),
    (41.5493, 92.3655),
    (70.7299, 92.2041),
)

YUNET_INPUT_SIZE = 640
YUNET_STRIDES = (8, 16, 32)
YUNET_SCORE_THRESHOLD = 0.65
YUNET_NMS_THRESHOLD = 0.30
ALIGNED_SIZE = 112
MODEL_VERSION_PREFIX = "yunet-mobilefacenet-v1:"
FACE_UNAVAILABLE = "Face enrolment is temporarily unavailable."


class FaceEngine(Protocol):
    def signature(self, image_bytes: bytes) -> list[float] | None:
        """Returns the face signature, or None when no usable face is found."""
        ...


class StubFaceEngine:
    """DEVELOPMENT ONLY. Makes a fake 128-number vector from the image bytes so the enrolment flow can
    be built and tested. It does NOT detect or recognise faces."""

    def signature(self, image_bytes: bytes) -> list[float] | None:
        digest = hashlib.sha512(image_bytes).digest() * 4  # 256 bytes
        return [(b - 127.5) / 127.5 for b in digest[:128]]


def _resolve_model_path(path_str: str, default_rel: str) -> str:
    candidate = Path(path_str or default_rel)
    if candidate.is_file():
        return str(candidate)
    repo_root = Path(__file__).resolve().parents[2]
    rooted = repo_root / (path_str or default_rel)
    if rooted.is_file():
        return str(rooted)
    raise FileNotFoundError(f"Face model file not found: {candidate}")


def nms_boxes_xywh(boxes: list[list[float]], scores: list[float], iou_thresh: float) -> list[int]:
    """Greedy NMS over [x, y, w, h] boxes sorted by descending score."""
    if not boxes:
        return []
    order = sorted(range(len(boxes)), key=lambda i: scores[i], reverse=True)
    keep: list[int] = []
    while order:
        i = order[0]
        keep.append(i)
        bx, by, bw, bh = boxes[i]
        x1, y1, x2, y2 = bx, by, bx + max(0.0, bw), by + max(0.0, bh)
        area_i = max(0.0, bw) * max(0.0, bh)
        remaining: list[int] = []
        for j in order[1:]:
            ox, oy, ow, oh = boxes[j]
            ox1, oy1, ox2, oy2 = ox, oy, ox + max(0.0, ow), oy + max(0.0, oh)
            ix1 = max(x1, ox1)
            iy1 = max(y1, oy1)
            ix2 = min(x2, ox2)
            iy2 = min(y2, oy2)
            inter = max(0.0, ix2 - ix1) * max(0.0, iy2 - iy1)
            area_j = max(0.0, ow) * max(0.0, oh)
            iou = inter / max(1e-9, area_i + area_j - inter)
            if iou <= iou_thresh:
                remaining.append(j)
        order = remaining
    return keep


def procrustes_similarity_2d(src_pts, dst_pts):
    """Closed-form 2D similarity transform (rotation + uniform scale + translation, no reflection).

    Produces identical results to 2x2 SVD Umeyama alignment without requiring OpenCV,
    allowing exact floating-point parity with the Flutter Dart implementation.
    """
    import numpy as np

    src = np.asarray(src_pts, dtype=np.float64)
    dst = np.asarray(dst_pts, dtype=np.float64)
    n = src.shape[0]
    src_mean = src.mean(axis=0)
    dst_mean = dst.mean(axis=0)
    src_c = src - src_mean
    dst_c = dst - dst_mean
    src_var = float(np.sum(src_c ** 2)) / n
    cov = (dst_c.T @ src_c) / n
    a = float(cov[0, 0] + cov[1, 1])
    b = float(cov[1, 0] - cov[0, 1])
    theta = math.atan2(b, a)
    c, s = math.cos(theta), math.sin(theta)
    rot = np.array([[c, -s], [s, c]], dtype=np.float64)
    scale = math.hypot(a, b) / max(src_var, 1e-12)
    t = dst_mean - scale * (rot @ src_mean)
    mat = np.zeros((2, 3), dtype=np.float64)
    mat[:, :2] = scale * rot
    mat[:, 2] = t
    return mat


def warp_affine_bilinear_rgb(img_rgb, mat_2x3, out_size: int = ALIGNED_SIZE):
    """Bilinear RGB affine warp matching the Flutter Dart warper."""
    import numpy as np

    a_mat = mat_2x3[:, :2]
    t_vec = mat_2x3[:, 2]
    a_inv = np.linalg.inv(a_mat)
    xs, ys = np.meshgrid(
        np.arange(out_size, dtype=np.float64),
        np.arange(out_size, dtype=np.float64),
    )
    dx = xs - t_vec[0]
    dy = ys - t_vec[1]
    sx = a_inv[0, 0] * dx + a_inv[0, 1] * dy
    sy = a_inv[1, 0] * dx + a_inv[1, 1] * dy

    h, w, _ = img_rgb.shape
    x0 = np.floor(sx).astype(np.int64)
    y0 = np.floor(sy).astype(np.int64)
    wx = (sx - x0)[..., None]
    wy = (sy - y0)[..., None]

    def sample(ix, iy):
        valid = (ix >= 0) & (ix < w) & (iy >= 0) & (iy < h)
        cx = np.clip(ix, 0, w - 1)
        cy = np.clip(iy, 0, h - 1)
        px = img_rgb[cy, cx].astype(np.float32)
        px[~valid] = 0.0
        return px

    v00 = sample(x0, y0)
    v10 = sample(x0 + 1, y0)
    v01 = sample(x0, y0 + 1)
    v11 = sample(x0 + 1, y0 + 1)
    out = (1.0 - wy) * ((1.0 - wx) * v00 + wx * v10) + wy * ((1.0 - wx) * v01 + wx * v11)
    return out.astype(np.float32)


class OnnxFaceEngine:
    """YuNet 5-landmark face detector + MobileFaceNet ONNX recognizer (128-d L2-normalized)."""

    def __init__(self, model_path: str = "", detector_path: str = ""):
        import onnxruntime as ort

        rec_path = _resolve_model_path(model_path, "models/face_recognizer.onnx")
        det_path = _resolve_model_path(detector_path, "models/face_detection_yunet_2023mar.onnx")
        paths = (Path(det_path), Path(rec_path), Path(rec_path).with_name("face_recognizer.data"))
        digest = hashlib.sha256(b"".join(hashlib.sha256(path.read_bytes()).digest() for path in paths))
        self.model_version = MODEL_VERSION_PREFIX + digest.hexdigest()
        options = ort.SessionOptions()
        options.intra_op_num_threads = 2
        self.session = ort.InferenceSession(rec_path, sess_options=options, providers=["CPUExecutionProvider"])
        self.detector_session = ort.InferenceSession(
            det_path, sess_options=options, providers=["CPUExecutionProvider"],
        )
        self._detector_input_name = self.detector_session.get_inputs()[0].name
        self._recognizer_inputs = [inp.name for inp in self.session.get_inputs()]

    def detect_faces(self, rgb_pil: Image.Image) -> list[tuple[float, list[float], list[list[float]]]]:
        """Runs YuNet ONNX detection on a 640x640 letterboxed BGR frame.

        Returns list of (score, [x, y, w, h], 5x2 landmarks) in original image pixel coordinates.
        """
        import numpy as np

        w, h = rgb_pil.size
        if w < 16 or h < 16:
            return []
        scale = min(float(YUNET_INPUT_SIZE) / w, float(YUNET_INPUT_SIZE) / h)
        nw = max(1, int(round(w * scale)))
        nh = max(1, int(round(h * scale)))
        resized_rgb = np.asarray(rgb_pil.resize((nw, nh), Image.Resampling.BILINEAR), dtype=np.uint8)
        canvas_bgr = np.zeros((YUNET_INPUT_SIZE, YUNET_INPUT_SIZE, 3), dtype=np.float32)
        canvas_bgr[:nh, :nw] = resized_rgb[:, :, ::-1]  # YuNet expects BGR in [0, 255]
        inp = canvas_bgr.transpose(2, 0, 1)[None]
        outs = _run_model(self.detector_session, {self._detector_input_name: inp})

        boxes: list[list[float]] = []
        kps_list: list[list[list[float]]] = []
        scores: list[float] = []
        for idx, stride in enumerate(YUNET_STRIDES):
            cls_map = outs[idx][0, :, 0]
            obj_map = outs[idx + 3][0, :, 0]
            bbox_map = outs[idx + 6][0]
            kps_map = outs[idx + 9][0]
            sc = np.sqrt(np.clip(cls_map, 0.0, 1.0) * np.clip(obj_map, 0.0, 1.0))
            cols = YUNET_INPUT_SIZE // stride
            for k in np.where(sc >= YUNET_SCORE_THRESHOLD)[0]:
                row, col = divmod(int(k), cols)
                bx = float((col + bbox_map[k, 0]) * stride / scale)
                by = float((row + bbox_map[k, 1]) * stride / scale)
                bw = float(math.exp(float(bbox_map[k, 2])) * stride / scale)
                bh = float(math.exp(float(bbox_map[k, 3])) * stride / scale)
                if bw < 20.0 or bh < 20.0:
                    continue
                kp = [
                    [
                        float((col + kps_map[k, 2 * p]) * stride / scale),
                        float((row + kps_map[k, 2 * p + 1]) * stride / scale),
                    ]
                    for p in range(5)
                ]
                boxes.append([bx, by, bw, bh])
                kps_list.append(kp)
                scores.append(float(sc[k]))

        keep = nms_boxes_xywh(boxes, scores, YUNET_NMS_THRESHOLD)
        return [(scores[i], boxes[i], kps_list[i]) for i in keep]

    def detect_and_crop(self, image_bytes: bytes):
        """Detects and aligns a single face to 112x112 RGB float32 ([0, 255]), or returns None.

        Enforces the single-face rule from FYP_Face_Recognition/enroll_user.py:
        returns None if 0 faces or >1 faces are present so enrolment is never ambiguous.
        """
        import numpy as np

        try:
            with Image.open(BytesIO(image_bytes)) as opened:
                rgb_pil = ImageOps.exif_transpose(opened).convert("RGB")
        except Exception:
            return None

        faces = self.detect_faces(rgb_pil)
        if len(faces) != 1:
            return None

        _, _, landmarks = faces[0]
        mat = procrustes_similarity_2d(landmarks, ARCFACE_DST)
        rgb_full = np.asarray(rgb_pil, dtype=np.uint8)
        return warp_affine_bilinear_rgb(rgb_full, mat, ALIGNED_SIZE)

    def signature(self, image_bytes: bytes) -> list[float] | None:
        import numpy as np

        face = self.detect_and_crop(image_bytes)
        if face is None:
            return None
        # Qualcomm AI Hub MobileFaceNet (face_recognizer.onnx) applies torchvision ImageNet
        # normalization internally and expects NCHW float32 RGB in [0.0, 1.0].
        x = (face.astype("float32") / 255.0).transpose(2, 0, 1)[None]
        if len(self._recognizer_inputs) >= 2:
            feed = {self._recognizer_inputs[0]: x, self._recognizer_inputs[1]: x}
        else:
            feed = {self._recognizer_inputs[0]: x}
        vec = _run_model(self.session, feed)[0][0]
        if vec.shape != (128,):
            return None
        norm = float(np.linalg.norm(vec))
        if norm <= 0.0 or not math.isfinite(norm):
            return None
        vec = vec / norm
        return [float(v) for v in vec]


def pack(signature: list[float]) -> bytes:
    return struct.pack(f"<{len(signature)}f", *signature)


def unpack(raw: bytes) -> list[float]:
    return list(struct.unpack(f"<{len(raw) // 4}f", raw))


def is_stub_signature(signature: list[float]) -> bool:
    # The stub repeated the 64-byte SHA-512 digest to fill 128 values.
    return len(signature) == 128 and signature[:64] == signature[64:]


def validate_signature(signature: list[float], *, unit: bool = False) -> bool:
    if len(signature) != 128 or not all(math.isfinite(value) for value in signature):
        return False
    squared_norm = sum(value * value for value in signature)
    return math.isfinite(squared_norm) and squared_norm > 0 and (
        not unit or math.isclose(squared_norm, 1.0, abs_tol=1e-4)
    )


def _run_model(session, inputs):
    try:
        return session.run(None, inputs)
    except Exception as error:
        # ONNX Runtime's native exceptions do not derive from RuntimeError.
        raise api_error(503, "face_engine_unavailable", FACE_UNAVAILABLE) from error


@lru_cache
def get_face_engine() -> FaceEngine:
    if settings.face_engine == "onnx":
        try:
            return OnnxFaceEngine(settings.face_model_path, settings.face_detector_model_path)
        except Exception as error:
            raise api_error(503, "face_engine_unavailable", FACE_UNAVAILABLE) from error
    if settings.env == "test" and settings.face_engine == "stub":
        return StubFaceEngine()
    raise api_error(503, "face_engine_unavailable", "Face enrolment requires the ONNX face engine.")
