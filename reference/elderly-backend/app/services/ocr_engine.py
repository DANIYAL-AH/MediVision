"""Medicine OCR component (interface IOcr, INT-06, Table 4.22).

The Design Document PROPOSES TrOCR (handwritten) + the PaddleOCR text detector, to be confirmed at MS-05.
So the engine sits behind a small interface: the rest of the backend never changes when the model does (DD-08).
"""
import re
from dataclasses import dataclass, field
from functools import lru_cache
from io import BytesIO
from typing import Protocol

from app.core.config import settings


@dataclass
class OcrResult:
    lines: list[str]
    fields: dict[str, str | None] = field(default_factory=dict)  # name, strength, instructions


class OcrEngine(Protocol):
    def extract(self, image_bytes: bytes) -> OcrResult: ...


_STRENGTH = re.compile(r"\b\d+(?:\.\d+)?\s?(?:mg|mcg|g|ml|iu|%)\b", re.IGNORECASE)


def parse_fields(lines: list[str]) -> dict[str, str | None]:
    """PLACEHOLDER (decision D-19). The design says fields are 'identified' but does not define how.
    This simple rule only pre-fills the review screen; everything stays Unreviewed (FR-23)."""
    lines = [ln.strip() for ln in lines if ln.strip()]
    if not lines:
        return {"name": None, "strength": None, "instructions": None}
    strength = None
    for ln in lines:
        m = _STRENGTH.search(ln)
        if m:
            strength = m.group(0)
            break
    rest = [ln for ln in lines[1:]]
    return {"name": lines[0], "strength": strength, "instructions": " ".join(rest) or None}


class StubOcrEngine:
    """Development engine: returns fixed text so the whole flow can be built and tested
    without any model. It does NOT read the image."""

    def extract(self, image_bytes: bytes) -> OcrResult:
        lines = ["Paracetamol 500 mg", "1 tablet twice a day after meals"]
        return OcrResult(lines=lines, fields=parse_fields(lines))


class TrOcrEngine:
    """PROPOSED engine: PaddleOCR finds the text lines, TrOCR reads each line (Figure 4.42).
    Check the PaddleOCR calls against the version you install: its API changed between releases."""

    def __init__(self, model_path: str):
        import torch
        from paddleocr import PaddleOCR
        from transformers import TrOCRProcessor, VisionEncoderDecoderModel

        self.torch = torch
        self.detector = PaddleOCR(lang="en", use_angle_cls=False, show_log=False)
        self.processor = TrOCRProcessor.from_pretrained(model_path)
        self.model = VisionEncoderDecoderModel.from_pretrained(model_path).eval()

    def extract(self, image_bytes: bytes) -> OcrResult:
        import numpy as np
        from PIL import Image

        image = Image.open(BytesIO(image_bytes)).convert("RGB")
        boxes = self.detector.ocr(np.array(image), rec=False, cls=False)[0] or []
        crops = []
        for box in sorted(boxes, key=lambda b: (min(p[1] for p in b), min(p[0] for p in b))):
            xs, ys = [p[0] for p in box], [p[1] for p in box]
            crops.append(image.crop((int(min(xs)), int(min(ys)), int(max(xs)), int(max(ys)))))
        lines: list[str] = []
        for crop in crops:
            pixels = self.processor(images=crop, return_tensors="pt").pixel_values
            with self.torch.no_grad():
                ids = self.model.generate(pixels, max_new_tokens=64)
            text = self.processor.batch_decode(ids, skip_special_tokens=True)[0].strip()
            if text:
                lines.append(text)
        return OcrResult(lines=lines, fields=parse_fields(lines))


@lru_cache
def get_ocr_engine() -> OcrEngine:
    if settings.ocr_engine == "trocr":
        return TrOcrEngine(settings.trocr_model_path)  # loaded once, then reused
    return StubOcrEngine()
