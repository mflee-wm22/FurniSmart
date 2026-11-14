"""User Account & History (UD4) endpoints. Login/register are done by the app
directly against Supabase Auth; the backend only verifies the resulting JWT."""

from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Query, Response

from app.deps import DbDep, SettingsDep
from app.schemas import AnalysisDetail, HistoryPage, SaveAnalysisRequest
from app.services import history_service

router = APIRouter(prefix="/v1/history", tags=["History"])


@router.get("", response_model=HistoryPage)
async def list_history(
    db: DbDep,
    settings: SettingsDep,
    limit: Annotated[int, Query(ge=1, le=50)] = 20,
    offset: Annotated[int, Query(ge=0)] = 0,
) -> HistoryPage:
    """FR12: saved analyses, most recent first."""
    return await history_service.list_page(db, settings, limit, offset)


@router.get("/{analysis_id}", response_model=AnalysisDetail)
async def get_detail(analysis_id: UUID, db: DbDep, settings: SettingsDep) -> AnalysisDetail:
    return await history_service.detail(db, settings, analysis_id)


@router.post("/{analysis_id}/save", status_code=204)
async def save(analysis_id: UUID, body: SaveAnalysisRequest, db: DbDep) -> Response:
    """FR9: keep the analysis (and its recommendations/checks) in History."""
    await history_service.save(db, analysis_id, body.title)
    return Response(status_code=204)


@router.delete("/{analysis_id}", status_code=204)
async def delete(analysis_id: UUID, db: DbDep) -> Response:
    """FR13: permanently delete an analysis, its child records and its images."""
    await history_service.delete(db, analysis_id)
    return Response(status_code=204)
