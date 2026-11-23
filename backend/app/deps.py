"""FastAPI dependencies shared by the routers."""

import asyncio
from typing import Annotated

from fastapi import Depends, Request

from app.ai.furniture_detection import FurnitureDetector
from app.ai.inpainting import Inpainter
from app.ai.segmenter import ItemSegmenter
from app.core.config import Settings, get_settings
from app.core.security import CurrentUserDep
from app.db.supabase_rest import SupabaseRest

SettingsDep = Annotated[Settings, Depends(get_settings)]


def get_db(request: Request, user: CurrentUserDep, settings: SettingsDep) -> SupabaseRest:
    return SupabaseRest(request.app.state.http, settings, user.access_token)


def get_detector(request: Request) -> FurnitureDetector:
    return request.app.state.detector


def get_segmenter(request: Request) -> ItemSegmenter:
    return request.app.state.segmenter


def get_inpainter(request: Request) -> Inpainter:
    return request.app.state.inpainter


def get_ai_slots(request: Request) -> asyncio.Semaphore:
    """Limits concurrent AI jobs so the 512 MB free-tier instance is not OOM-killed."""
    return request.app.state.ai_slots


DbDep = Annotated[SupabaseRest, Depends(get_db)]
DetectorDep = Annotated[FurnitureDetector, Depends(get_detector)]
AiSlotsDep = Annotated[asyncio.Semaphore, Depends(get_ai_slots)]
SegmenterDep = Annotated[ItemSegmenter, Depends(get_segmenter)]
InpainterDep = Annotated[Inpainter, Depends(get_inpainter)]
