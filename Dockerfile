FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /srv

COPY requirements.txt .
RUN pip install --no-cache-dir --upgrade pip \
    && pip install --no-cache-dir -r requirements.txt

COPY alembic.ini .
COPY alembic ./alembic
COPY app ./app
COPY models/face_detection_yunet_2023mar.onnx ./models/
COPY models/face_recognizer.onnx ./models/
COPY models/face_recognizer.data ./models/
COPY licenses/FACE_MODELS.md ./licenses/FACE_MODELS.md

RUN useradd --create-home appuser \
    && mkdir -p /data/private_storage \
    && chown -R appuser:appuser /data /srv

USER appuser

EXPOSE 8000

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers", "--forwarded-allow-ips=*"]
