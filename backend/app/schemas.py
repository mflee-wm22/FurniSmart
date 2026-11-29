"""Pydantic request/response models: the API contract with the Flutter app.

Field names here match the Dart models in lib/data/models/ one-to-one.
User-facing advice is sent as `Message` (code + params), never as a sentence,
so the app can show it in the user's language.
"""

from datetime import datetime
from typing import Annotated, Literal
from uuid import UUID

from pydantic import BaseModel, Field, model_validator


class Message(BaseModel):
    code: str
    params: dict[str, str | int | float] = {}


class DominantColour(BaseModel):
    hex_code: str
    proportion_pct: float
    hue: float
    saturation_pct: float
    value_pct: float


class DetectedFurniture(BaseModel):
    id: str
    class_name: str
    bbox_x: float
    bbox_y: float
    bbox_width: float
    bbox_height: float
    confidence_score: float
    recolorable: bool
    user_added: bool = False
    confirmed: bool = False
    alt_class_name: str | None = None
    # The app is not sure: low confidence, or the runner-up class is nearly as likely.
    # The user is asked to confirm (or pick the runner-up / another type, or remove it).
    needs_check: bool = False


class ColourRecommendation(BaseModel):
    rule_type: Literal["complementary", "analogous", "neutral"]
    recommended_hex: str
    source_hex: str
    harmony_score: float


class ArrangementSuggestion(BaseModel):
    scenario: Literal["empty", "furnished"]
    message: Message


class SizeSuggestion(BaseModel):
    furniture_type: str
    size_label: str | None
    max_length_m: float | None
    max_width_m: float | None
    fits: bool
    message: Message


class SpaceSummary(BaseModel):
    room_area_m2: float
    occupied_area_m2: float
    remaining_area_m2: float
    occupancy_pct: float
    high_occupancy: bool


class LayoutItem(BaseModel):
    furniture_type: str
    x_m: float
    y_m: float
    width_m: float
    depth_m: float
    status: Literal["existing", "suggested"]
    colour_hex: str | None = Field(default=None, pattern=r"^#[0-9A-Fa-f]{6}$")
    # A piece seen in the main photo: its detection, and where the plan first put it (photo view).
    photo_id: str | None = Field(default=None, max_length=64)
    photo_x_m: float | None = None
    photo_y_m: float | None = None


class LayoutOpening(BaseModel):
    """A door or window on a wall of the plan (see space_planning.Opening)."""
    kind: Literal["door", "window"]
    wall: Literal["top", "bottom", "left", "right"]
    offset_m: float = Field(ge=0)
    width_m: float = Field(gt=0, le=6)


class LayoutPlan(BaseModel):
    room_length_m: float
    room_width_m: float
    items: list[LayoutItem]
    openings: list[LayoutOpening] = []


class StagedPhotoRequest(BaseModel):
    """The plan as the app shows it now (it may not be saved yet)."""
    layout: LayoutPlan
    # False: leave the real furniture as the photo shows it, only add the plan's new pieces.
    moves: bool = True


class RoomSceneRequest(BaseModel):
    """The plan as the app shows it now (it may not be saved yet), for the 3D view."""
    layout: LayoutPlan


class RoomViewRequest(BaseModel):
    """3D view of the plan as the app shows it now (it may not be saved yet)."""
    layout: LayoutPlan
    view: Literal["front", "left", "right"] = "front"


# --- Room analysis (UD1) ----------------------------------------------------

class LightingFixInfo(BaseModel):
    method: Literal["auto", "manual"]
    warm: bool


class RoomPhotoResponse(BaseModel):
    """An extra photo of one other wall of the room (v1.13)."""
    id: str
    wall: Literal["left", "right", "bottom"]
    image_url: str
    image_width: int
    image_height: int
    detected_furniture: list[str]     # class names seen in it (doors and windows included)
    created_at: datetime


class RoomAnalysisResponse(BaseModel):
    id: str
    title: str
    image_url: str
    image_width: int
    image_height: int
    is_empty_room: bool
    is_saved: bool
    selected_style: str | None = None
    room_type: str = "other"              # the user's choice, else guessed from the furniture
    room_type_chosen: bool = False        # True when the user set it
    room_type_confidence: float = 0.0     # only meaningful for a guess
    recommendations_stale: bool = False
    dominant_colours: list[DominantColour]
    wall_colour: DominantColour | None
    floor_colour: DominantColour | None
    detected_furniture: list[DetectedFurniture]
    created_at: datetime
    # Only in the response to /analyze: how the colours were corrected for the lighting.
    # None = not corrected. method: auto | manual; warm: the light was yellow.
    lighting_fix: LightingFixInfo | None = None
    extra_photos: list[RoomPhotoResponse] = []
    saved_plans: list["SavedPlan"] = []
    colour_sets: "ColourSets" = Field(default_factory=lambda: ColourSets())
    # Only in the answer to adding a wall photo: "different_room" when its wall colour is far
    # from the main photo's, so the app can ask whether it is really the same room.
    photo_warning: str | None = None



# --- Style presets ------------------------------------------------------------

# "room" (v1.29): the colour-harmony advice for this room, used like a style (styles.room_palette).
StyleKey = Literal["room", "muji", "nordic", "modern", "industrial", "cream"]


class StyleMatch(BaseModel):
    style: StyleKey
    score: float                      # 0-100: how close the room already is


class StylePick(BaseModel):
    furniture_type: str               # sofa | armchair | coffee table | tv stand | rug | curtain | decor
    hex_code: str
    role: str                         # base | wood | accent | dark
    score: float                      # 0-100 compatibility with wall + floor


class StyleRecommendation(BaseModel):
    style: StyleKey
    palette: list[str]
    picks: list[StylePick]


class PieceColours(BaseModel):
    """How the 3D view colours a piece the plan gives no colour (v1.29), so the app's 2D plan and
    report colour it the same way: the photo piece's own colour (by detection id), else for a new
    piece the chosen style's colour for its type, else the type's default (else fallback)."""
    photo: dict[str, str]
    style: dict[str, str]
    defaults: dict[str, str]
    fallback: str


class StyleOverview(BaseModel):
    matches: list[StyleMatch]          # best first
    wall_colour: DominantColour | None
    floor_colour: DominantColour | None


# --- Recommendations (UD2) --------------------------------------------------

class RecommendationRequest(BaseModel):
    # Optional: leave both out and the room size is estimated from the photo.
    # 0.1-50 m; anything else is rejected with INVALID_DIMENSIONS (UD2 A1).
    room_length_m: float | None = Field(default=None, ge=0.1, le=50)
    room_width_m: float | None = Field(default=None, ge=0.1, le=50)
    # True: keep the user's own layout (positions, sizes, colours, doors, windows) and only add or
    # remove pieces so it matches the corrected detections. False: start from a fresh layout.
    keep_edits: bool = False
    # Measure instead of guess: the real width of ONE detected piece sets the scale of the photo.
    # Used only when no room size is typed.
    reference_furniture_id: UUID | None = None
    reference_width_m: float | None = Field(default=None, ge=0.2, le=5)

    @model_validator(mode="after")
    def _both_or_neither(self) -> "RecommendationRequest":
        if (self.room_length_m is None) != (self.room_width_m is None):
            raise ValueError("room_length_m and room_width_m must be given together")
        if (self.reference_furniture_id is None) != (self.reference_width_m is None):
            raise ValueError("reference_furniture_id and reference_width_m must be given together")
        return self


class RecommendationResponse(BaseModel):
    analysis_id: str
    room_length_m: float
    room_width_m: float
    dimensions_estimated: bool
    space_summary: SpaceSummary
    colour_recommendations: list[ColourRecommendation]
    arrangement_suggestions: list[ArrangementSuggestion]
    size_suggestions: list[SizeSuggestion]
    layout: LayoutPlan | None  # None only for records saved before v1.1
    layout_edited: bool = False


class LayoutSaveRequest(BaseModel):
    """The whole plan, as edited by the user (at most 40 pieces)."""
    layout: LayoutPlan


class SavedPlan(BaseModel):
    """A 2D plan the user kept to compare with others (v1.14)."""
    name: str = Field(min_length=1, max_length=30)
    layout: LayoutPlan
    saved_at: datetime


class SavedPlansRequest(BaseModel):
    plans: list[SavedPlan] = Field(max_length=3)


Hex = Annotated[str, Field(pattern=r"^#[0-9A-Fa-f]{6}$")]


class ColourSet(BaseModel):
    """A named set of furniture colours for one room (v1.25), made in one style."""
    id: str = Field(min_length=1, max_length=40)
    name: str = Field(min_length=1, max_length=30)
    style: StyleKey
    colours: dict[str, Hex] = Field(default={}, max_length=60)        # detected furniture id -> colour
    by_type: dict[str, Hex] = Field(default={}, max_length=30)        # furniture type -> colour (old plans)
    style_colours: dict[str, Hex] = Field(default={}, max_length=30)  # furniture type -> style's colour


class ColourSets(BaseModel):
    """The room's colour sets (at most 3) and which one is in use."""
    sets: list[ColourSet] = Field(default=[], max_length=3)
    active: str | None = Field(default=None, max_length=40)


class LayoutSaveResponse(BaseModel):
    layout: LayoutPlan
    space_summary: SpaceSummary  # recomputed from the pieces' (possibly resized) footprints


class StyleChoiceRequest(BaseModel):
    style: StyleKey | None


class RoomTypeRequest(BaseModel):
    """null goes back to the automatic guess."""
    room_type: Literal["living_room", "bedroom", "study", "dining_room", "kitchen", "other"] | None


class FurnitureAddRequest(BaseModel):
    class_name: str = Field(min_length=1, max_length=40)
    bbox_x: float = Field(ge=0)
    bbox_y: float = Field(ge=0)
    bbox_width: float = Field(gt=0)
    bbox_height: float = Field(gt=0)


class FurnitureRelabelRequest(BaseModel):
    class_name: str = Field(min_length=1, max_length=40)


class RecolourItem(BaseModel):
    furniture_id: UUID
    target_hex: str = Field(pattern=r"^#[0-9A-Fa-f]{6}$")


class RecolourRequest(BaseModel):
    """One item (furniture_id + target_hex, as before v1.17) or several at once (items): every
    item keeps its own new colour in the same picture."""
    furniture_id: UUID | None = None
    target_hex: str | None = Field(default=None, pattern=r"^#[0-9A-Fa-f]{6}$")
    items: list[RecolourItem] = Field(default_factory=list, max_length=8)

    @model_validator(mode="after")
    def _one_or_many(self) -> "RecolourRequest":
        if self.furniture_id is not None and self.target_hex is not None:
            self.items = [RecolourItem(furniture_id=self.furniture_id, target_hex=self.target_hex), *self.items]
        if not self.items:
            raise ValueError("Give furniture_id and target_hex, or items.")
        ids = [i.furniture_id for i in self.items]
        if len(set(ids)) != len(ids):
            raise ValueError("Each item may appear only once.")
        return self


# --- Compatibility (UD3) ----------------------------------------------------

class ProductColourScore(BaseModel):
    hex_code: str
    proportion_pct: float
    score_pct: float
    matched_room_hex: str
    reason: str | None = None       # close | neutral | analogous | complementary | neutral_room | clash
    against: str | None = None      # wall | floor | room


class RoomEffect(BaseModel):
    harmony_before: float
    harmony_after: float
    main_colours_before: int
    main_colours_after: int


class CompatibilityResponse(BaseModel):
    id: str
    analysis_id: str
    product_image_url: str
    product_colour: DominantColour
    product_colours: list[ProductColourScore] = []
    room_effect: RoomEffect | None = None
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
    selected_style: str | None = None
    layout_edited: bool = False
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


# --- Profile ----------------------------------------------------------------

class ProfileResponse(BaseModel):
    email: str | None
    display_name: str | None
    avatar_url: str | None


class ProfileUpdateRequest(BaseModel):
    # Empty string clears the name.
    display_name: str = Field(max_length=50)


class HealthResponse(BaseModel):
    status: Literal["ok"]
    model_loaded: bool
    version: str
    free_memory_mb: int | None = None   # what the server may still use (Linux cgroup); None = unknown
    ai_helper: bool = False             # erasing furniture goes to the AI helper (STAGING_AI_URL set)
