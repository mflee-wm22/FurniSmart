"""Application settings, loaded from environment variables (or backend/.env)."""

import json
from functools import lru_cache
from typing import Annotated

from pydantic import Field, field_validator
from pydantic_settings import BaseSettings, NoDecode, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    app_env: str = Field(default="development", pattern="^(development|test|production)$")
    log_level: str = "INFO"

    # --- Supabase -----------------------------------------------------------
    supabase_url: str
    # Publishable (or legacy anon) key. Not secret, but required as the `apikey`
    # header. Every DB/Storage call also carries the *user's* JWT, so RLS applies.
    supabase_publishable_key: str
    # Only needed if the project still signs JWTs with the legacy HS256 secret.
    # New projects use asymmetric keys, verified through the public JWKS endpoint.
    supabase_jwt_secret: str | None = None
    supabase_storage_bucket: str = "furnismart-images"
    supabase_avatar_bucket: str = "avatars"
    signed_url_ttl_seconds: int = Field(default=3600, ge=60, le=86400)

    # --- AI engine ----------------------------------------------------------
    yolo_model_path: str = "models/yolo_world_furniture.onnx"
    # 0.25 suits YOLO-World: its scores are lower than COCO YOLOv8 for the same object.
    yolo_confidence_threshold: float = Field(default=0.25, ge=0.05, le=0.95)
    yolo_iou_threshold: float = Field(default=0.45, ge=0.1, le=0.9)
    # MobileSAM for the colour preview cut-out (GrabCut is used when these files are missing).
    sam_encoder_path: str = "models/mobile_sam_encoder_512.onnx"
    sam_decoder_path: str = "models/mobile_sam_decoder_512.onnx"
    inpaint_model_path: str = "models/migan_pipeline_v2.onnx"
    # The FurniSmart AI helper (a second free Render service, ai_helper/): LaMa for erasing furniture.
    # Empty = not used (the local fill instead).
    staging_ai_url: str = ""
    staging_ai_key: str = ""
    colour_clash_threshold: float = Field(default=50.0, ge=0, le=100)
    high_occupancy_threshold: float = Field(default=60.0, ge=10, le=100)

    # --- HTTP ---------------------------------------------------------------
    max_upload_mb: int = Field(default=10, ge=1, le=20)
    # Only matters for Flutter web builds; mobile apps do not use CORS.
    cors_origins: Annotated[list[str], NoDecode] = []

    @field_validator("supabase_url")
    @classmethod
    def _strip_trailing_slash(cls, value: str) -> str:
        value = value.strip().rstrip("/")
        if not value.startswith("https://") and not value.startswith("http://"):
            raise ValueError("SUPABASE_URL must start with https:// (or http:// for local dev)")
        return value

    @field_validator("cors_origins", mode="before")
    @classmethod
    def _split_origins(cls, value: object) -> object:
        # Accept "a,b,c" as well as a JSON list.
        if isinstance(value, str):
            value = value.strip()
            if value.startswith("["):
                return json.loads(value)
            return [v.strip() for v in value.split(",") if v.strip()]
        return value

    @property
    def max_upload_bytes(self) -> int:
        return self.max_upload_mb * 1024 * 1024

    @property
    def supabase_jwks_url(self) -> str:
        return f"{self.supabase_url}/auth/v1/.well-known/jwks.json"

    @property
    def supabase_issuer(self) -> str:
        return f"{self.supabase_url}/auth/v1"


@lru_cache
def get_settings() -> Settings:
    return Settings()  # type: ignore[call-arg]  (values come from the environment)
