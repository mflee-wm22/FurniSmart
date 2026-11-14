"""Pydantic request/response models: the API contract with the Flutter app.

Field names here match the Dart models in lib/data/models/ one-to-one.
"""

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field


class DominantColour(BaseModel):
    hex_code: str
    proportion_pct: float
    hue: float
    saturation_pct: float
    value_pct: float


class DetectedFurniture(BaseModel):
    class_name: str
    bbox_x: float
    bbox_y: float
    bbox_width: float
    bbox_height: float
    confidence_score: float


class ColourRecommendation(BaseModel):
    rule_type: Literal["complementary", "analogous", "neutral"]
    recommended_hex: str
    source_hex: str
    harmony_score: float


class ArrangementSuggestion(BaseModel):
    scenario: Literal["empty", "furnished"]
    message: str


class SizeSuggestion(BaseModel):
    furniture_type: str
    size_label: str | None
    max_length_m: float | None
    max_width_m: float | None
    fits: bool
    message: str


class SpaceSummary(BaseModel):
    room_area_m2: float
    occupied_area_m2: float
    remaining_area_m2: float
    occupancy_pct: float
    high_occupancy: bool


# --- Room analysis (UD1) ----------------------------------------------------

class RoomAnalysisResponse(BaseModel):
    id: str
    title: str
    image_url: str
    image_width: int
    image_height: int
    is_empty_room: bool
    is_saved: bool
    dominant_colours: list[DominantColour]
    detected_furniture: list[DetectedFurniture]
    created_at: datetime


# --- Recommendations (UD2) --------------------------------------------------

class RecommendationRequest(BaseModel):
    # 0.1-50 m; anything else is rejected with INVALID_DIMENSIONS (UD2 A1).
    # The 0.1 m floor keeps values representable in numeric(5,2) and rejects
    # typos such as 0.001; no real room is narrower than 10 cm.
    room_length_m: float = Field(ge=0.1, le=50)
    room_width_m: float = Field(ge=0.1, le=50)


class RecommendationResponse(BaseModel):
    analysis_id: str
    room_length_m: float
    room_width_m: float
    space_summary: SpaceSummary
    colour_recommendations: list[ColourRecommendation]
    arrangement_suggestions: list[ArrangementSuggestion]
    size_suggestions: list[SizeSuggestion]


# --- Compatibility (UD3) ----------------------------------------------------

class CompatibilityResponse(BaseModel):
    id: str
    analysis_id: str
    product_image_url: str
    product_colour: DominantColour
    matched_room_hex: str
    compatibility_score_pct: float
    has_colour_clash: bool
    created_at: datetime


# --- History (UD4) ----------------------------------------------------------

class SaveAnalysisRequest(BaseModel):
    title: str | None = Field(default=None, min_length=1, max_length=100)


class HistoryItem(BaseModel):
    id: str
    title: str
    image_url: str
    is_empty_room: bool
    created_at: datetime
    palette: list[str]                 # hex codes, for the list thumbnail
    furniture_count: int
    has_recommendations: bool
    compatibility_check_count: int


class HistoryPage(BaseModel):
    items: list[HistoryItem]
    next_offset: int | None


class AnalysisDetail(BaseModel):
    analysis: RoomAnalysisResponse
    recommendations: RecommendationResponse | None
    compatibility_checks: list[CompatibilityResponse]


class HealthResponse(BaseModel):
    status: Literal["ok"]
    model_loaded: bool
    version: str
