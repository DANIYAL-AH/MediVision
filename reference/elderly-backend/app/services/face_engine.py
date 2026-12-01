"""Face signature service (interface IFaceSignature, INT-07, Table 4.23).

The backend creates the face signature at enrolment, then DISCARDS the photo (DD-07).
MobileFaceNet is PROPOSED and the face-detection method is NOT decided (MS-05), so the engine is
replaceable. The phone must use the same model and the same preprocessing, or signatures will not match.
"""
import hashlib
import struct
from functools import lru_cache
from typing import Protocol

from app.core.config import settings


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


class OnnxFaceEngine:
    """PROPOSED: MobileFaceNet exported to ONNX. Two parts are intentionally left for MS-05:
    the model file (check its licence, LR-01) and the face detection / alignment method."""

    def __init__(self, model_path: str):
        import onnxruntime as ort

        self.session = ort.InferenceSession(model_path)

    def detect_and_crop(self, image_bytes: bytes):
        raise NotImplementedError("Choose the face detection method at MS-05 and implement it here.")

    def signature(self, image_bytes: bytes) -> list[float] | None:
        import numpy as np

        face = self.detect_and_crop(image_bytes)  # must return a 112x112 RGB face as float32 array
        if face is None:
            return None
        x = ((face.astype("float32") - 127.5) / 128.0).transpose(2, 0, 1)[None]
        vec = self.session.run(None, {self.session.get_inputs()[0].name: x})[0][0]
        vec = vec / np.linalg.norm(vec)
        return [float(v) for v in vec]


def pack(signature: list[float]) -> bytes:
    return struct.pack(f"<{len(signature)}f", *signature)


def unpack(raw: bytes) -> list[float]:
    return list(struct.unpack(f"<{len(raw) // 4}f", raw))


@lru_cache
def get_face_engine() -> FaceEngine:
    if settings.face_engine == "onnx":
        return OnnxFaceEngine(settings.face_model_path)
    return StubFaceEngine()
