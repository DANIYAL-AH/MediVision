"""Private and protected file storage (NFR-07, SEC-05). Files are NEVER served from a public URL:
they are read here and returned only through endpoints that run the permission check."""
import re
import uuid
from functools import lru_cache
from io import BytesIO
from pathlib import Path

from PIL import Image, UnidentifiedImageError

from app.core.config import settings
from app.core.errors import api_error
from app.core.security import fernet_for

_KEY_RE = re.compile(r"^[A-Za-z0-9_\-]+(/[A-Za-z0-9_\-]+)*\.[A-Za-z0-9]+$")


class LocalPrivateStorage:
    """Files on the server's disk, outside any web root, encrypted at rest when a key is set (D-10)."""

    def __init__(self, root: str, encryption_key: str):
        self.root = Path(root).resolve()
        self.root.mkdir(parents=True, exist_ok=True)
        self.fernet = fernet_for(encryption_key)

    def _path(self, key: str) -> Path:
        if not _KEY_RE.match(key):
            raise ValueError("invalid storage key")
        path = (self.root / key).resolve()
        if self.root not in path.parents:
            raise ValueError("invalid storage key")
        return path

    def put(self, key: str, data: bytes) -> None:
        path = self._path(key)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(self.fernet.encrypt(data) if self.fernet else data)
        try:
            path.chmod(0o600)
        except OSError:
            pass

    def get(self, key: str) -> bytes:
        raw = self._path(key).read_bytes()
        return self.fernet.decrypt(raw) if self.fernet else raw

    def delete(self, key: str) -> None:
        self._path(key).unlink(missing_ok=True)


@lru_cache
def get_storage() -> LocalPrivateStorage:
    return LocalPrivateStorage(settings.storage_dir, settings.file_encryption_key)


def new_key(patient_id: uuid.UUID, ext: str) -> str:
    return f"{patient_id}/{uuid.uuid4().hex}.{ext}"


Image.MAX_IMAGE_PIXELS = 50_000_000  # refuse "decompression bomb" images


def read_upload(upload) -> bytes:
    """Reads an UploadFile, refusing files larger than the configured limit."""
    limit = settings.max_upload_mb * 1024 * 1024
    data = upload.file.read(limit + 1)
    if len(data) > limit:
        raise api_error(413, "file_too_large", f"The file is larger than {settings.max_upload_mb} MB.")
    if not data:
        raise api_error(422, "empty_file", "The file is empty.")
    return data


def validate_image(data: bytes) -> tuple[str, str]:
    """Checks the bytes really are a JPEG or PNG image. Returns (extension, content type)."""
    try:
        with Image.open(BytesIO(data)) as img:
            img.verify()
            fmt = img.format
    except (UnidentifiedImageError, Image.DecompressionBombError, OSError, SyntaxError):
        raise api_error(422, "invalid_image", "Please upload a JPEG or PNG image.")
    if fmt == "JPEG":
        return "jpg", "image/jpeg"
    if fmt == "PNG":
        return "png", "image/png"
    raise api_error(422, "invalid_image", "Please upload a JPEG or PNG image.")
