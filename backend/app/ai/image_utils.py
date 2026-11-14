"""Image decoding and validation shared by every AI module.

Validation is done on the real bytes (magic numbers via Pillow), never on the
file extension or the client-supplied content type (RSW3 UD1 A2 / UD3 A1).
"""

import io
from dataclasses import dataclass

from PIL import Image, ImageOps, UnidentifiedImageError

from app.core.errors import AppError, ErrorCode

ALLOWED_FORMATS = {"JPEG", "PNG"}
MAX_PIXELS = 40_000_000  # guards against decompression bombs
Image.MAX_IMAGE_PIXELS = MAX_PIXELS


@dataclass(frozen=True)
class DecodedImage:
    image: Image.Image  # RGB, EXIF orientation already applied
    width: int
    height: int
    jpeg_bytes: bytes   # normalised copy that is stored in Supabase Storage


def decode_image(data: bytes, max_bytes: int) -> DecodedImage:
    if not data:
        raise AppError(ErrorCode.INVALID_IMAGE, 400)
    if len(data) > max_bytes:
        raise AppError(ErrorCode.IMAGE_TOO_LARGE, 413)

    try:
        with Image.open(io.BytesIO(data)) as probe:
            if probe.format not in ALLOWED_FORMATS:
                raise AppError(ErrorCode.INVALID_IMAGE, 400)
            probe.verify()  # detects truncated/corrupted files
        image = Image.open(io.BytesIO(data))
        image = ImageOps.exif_transpose(image)  # phone photos are often rotated via EXIF
        image = _to_rgb(image)
    except AppError:
        raise
    except (UnidentifiedImageError, OSError, Image.DecompressionBombError, SyntaxError) as exc:
        raise AppError(ErrorCode.INVALID_IMAGE, 400) from exc

    buffer = io.BytesIO()
    image.save(buffer, format="JPEG", quality=88, optimize=True)  # also strips EXIF/GPS metadata
    return DecodedImage(image=image, width=image.width, height=image.height, jpeg_bytes=buffer.getvalue())


def _to_rgb(image: Image.Image) -> Image.Image:
    """Flatten transparency onto white so PNG screenshots do not turn black."""
    if image.mode in ("RGBA", "LA") or (image.mode == "P" and "transparency" in image.info):
        rgba = image.convert("RGBA")
        background = Image.new("RGB", rgba.size, (255, 255, 255))
        background.paste(rgba, mask=rgba.split()[-1])
        return background
    return image.convert("RGB")
