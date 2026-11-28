"""FurniSmart AI backend: FastAPI application entry point.

Run locally:   uvicorn app.main:app --reload --port 8000   (from backend/)
API docs:      http://localhost:8000/docs   (disabled in production)
"""

import asyncio
import logging
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI
from fastapi.responses import FileResponse
from fastapi.middleware.cors import CORSMiddleware

from app import __version__
from app.ai.furniture_detection import FurnitureDetector
from app.ai.inpainting import Inpainter, RemoteInpainter
from app.ai.segmenter import ItemSegmenter, free_memory_mb
from app.core.config import get_settings
from app.core.errors import register_exception_handlers
from app.db.supabase_rest import create_http_client
from app.routers import compatibility, edits, history, profile, rooms
from app.schemas import HealthResponse

settings = get_settings()
logging.basicConfig(level=settings.log_level, format="%(asctime)s %(levelname)s %(name)s: %(message)s")

# Free tier has 512 MB RAM; one AI job at a time keeps memory predictable.
MAX_CONCURRENT_AI_JOBS = 1


@asynccontextmanager
async def lifespan(app: FastAPI):
    app.state.http = create_http_client()
    app.state.ai_slots = asyncio.Semaphore(MAX_CONCURRENT_AI_JOBS)
    app.state.detector = FurnitureDetector(
        settings.yolo_model_path, settings.yolo_confidence_threshold, settings.yolo_iou_threshold,
    )
    # Loaded on the first colour preview only, to keep start-up memory low.
    # When memory is short it unloads the detector for a moment (reloaded on the next analysis).
    app.state.segmenter = ItemSegmenter(settings.sam_encoder_path, settings.sam_decoder_path,
                                        make_room=app.state.detector.unload)

    def make_room_for_inpainting() -> None:
        app.state.segmenter.unload()
        app.state.detector.unload()

    # Loaded only for the moment it erases something (photo view of the plan).
    app.state.inpainter = Inpainter(settings.inpaint_model_path, make_room=make_room_for_inpainting)
    if settings.staging_ai_url and settings.staging_ai_key:
        # Only app versions before v1.27 use the photo view: the helper is woken when one asks
        # for it (rooms.staged_photo), not at start-up, so it does not use free hours for nothing.
        app.state.inpainter = RemoteInpainter(settings.staging_ai_url, settings.staging_ai_key,
                                              fallback=app.state.inpainter)
    if settings.app_env != "test":
        # Load the model during startup so the first user request is not slow.
        await asyncio.to_thread(app.state.detector.warm_up)
    yield
    await app.state.http.aclose()


is_prod = settings.app_env == "production"
app = FastAPI(
    title="FurniSmart API",
    version=__version__,
    lifespan=lifespan,
    docs_url=None if is_prod else "/docs",
    redoc_url=None,
    openapi_url=None if is_prod else "/openapi.json",
)

if settings.cors_origins:
    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_origins,
        allow_methods=["GET", "POST", "PATCH", "DELETE"],
        allow_headers=["Authorization", "Content-Type"],
    )

register_exception_handlers(app)
app.include_router(rooms.router)
app.include_router(edits.router)
app.include_router(compatibility.router)
app.include_router(history.router)
app.include_router(profile.router)


# Public home page and privacy policy (needed to publish Google sign-in).
_SITE = Path(__file__).parent / "site"


@app.get("/", include_in_schema=False)
async def home_page() -> FileResponse:
    return FileResponse(_SITE / "index.html", media_type="text/html")


@app.get("/privacy", include_in_schema=False)
async def privacy_page() -> FileResponse:
    return FileResponse(_SITE / "privacy.html", media_type="text/html")


@app.get("/style.css", include_in_schema=False)
async def site_style() -> FileResponse:
    return FileResponse(_SITE / "style.css", media_type="text/css")


@app.get("/health", response_model=HealthResponse, tags=["System"])
async def health() -> HealthResponse:
    """Used by Render's health check and by the app to wake a sleeping free instance."""
    free = free_memory_mb()
    helper = isinstance(app.state.inpainter, RemoteInpainter)
    return HealthResponse(status="ok", model_loaded=app.state.detector.is_loaded, version=__version__,
                          free_memory_mb=None if free is None else round(free), ai_helper=helper)
