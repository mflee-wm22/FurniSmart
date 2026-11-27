"""Convert database rows (dicts from PostgREST) into API schemas and AI types."""

from typing import Any

from app.ai.colour_extraction import ColourResult
from app.ai.furniture_classes import CLASS_NAMES, FURNITURE, RECOLORABLE
from app.ai.furniture_detection import Detection
from app.ai.room_type import infer_room_type
from app.schemas import (
    ArrangementSuggestion, ColourRecommendation, ColourSets, CompatibilityResponse, DetectedFurniture,
    DominantColour, LayoutPlan, Message, ProductColourScore, RecommendationResponse, RoomEffect,
    RoomAnalysisResponse, RoomPhotoResponse, SavedPlan, SizeSuggestion, SpaceSummary,
)

# Records saved before v1.1 may use COCO names that YOLO-World does not
# produce. Anything unknown is treated like a free-standing chair-sized item.
_KNOWN = set(CLASS_NAMES)


def colour_from_row(row: dict[str, Any]) -> ColourResult:
    return ColourResult(
        hex_code=row["hex_code"],
        proportion_pct=float(row["proportion_pct"]),
        hue=float(row["hue"]),
        saturation_pct=float(row["saturation_pct"]),
        value_pct=float(row["value_pct"]),
        rgb=tuple(int(row["hex_code"][i:i + 2], 16) for i in (1, 3, 5)),  # type: ignore[arg-type]
    )


def surfaces_from_row(row: dict[str, Any]) -> tuple[ColourResult | None, ColourResult | None]:
    wall, floor = row.get("wall_colour"), row.get("floor_colour")
    return (colour_from_row(wall) if wall else None, colour_from_row(floor) if floor else None)


def detection_from_row(row: dict[str, Any]) -> Detection:
    name = row["class_name"] if row["class_name"] in _KNOWN else "chair"
    return Detection(
        class_name=name,
        bbox_x=float(row["bbox_x"]),
        bbox_y=float(row["bbox_y"]),
        bbox_width=float(row["bbox_width"]),
        bbox_height=float(row["bbox_height"]),
        confidence_score=float(row["confidence_score"]),
        source_id=str(row["id"]) if row.get("id") is not None else None,
    )


def dominant_colour_schema(c: ColourResult) -> DominantColour:
    return DominantColour(hex_code=c.hex_code, proportion_pct=c.proportion_pct, hue=c.hue,
                          saturation_pct=c.saturation_pct, value_pct=c.value_pct)


def detection_schema(row: dict[str, Any]) -> DetectedFurniture:
    return DetectedFurniture(
        id=row["id"],
        class_name=row["class_name"],
        bbox_x=float(row["bbox_x"]),
        bbox_y=float(row["bbox_y"]),
        bbox_width=float(row["bbox_width"]),
        bbox_height=float(row["bbox_height"]),
        confidence_score=float(row["confidence_score"]),
        recolorable=row["class_name"] in RECOLORABLE,
        user_added=bool(row.get("user_added")),
        confirmed=bool(row.get("confirmed")),
        alt_class_name=row.get("alt_class_name"),
        needs_check=needs_check(row),
    )


# Measured with eval/evaluate.py (Open Images + COCO): detections under 0.45 are right only
# about half the time; above it, two out of three or better.
UNSURE_BELOW = 0.45
# The runner-up is "nearly as likely" when its score is at least this share of the winner's.
CLOSE_RUNNER_UP = 0.75


def needs_check(row: dict[str, Any]) -> bool:
    if row.get("user_added") or row.get("confirmed"):
        return False
    conf = float(row["confidence_score"])
    alt = row.get("alt_confidence")
    return conf < UNSURE_BELOW or (alt is not None and float(alt) >= CLOSE_RUNNER_UP * conf)


def room_type_of(row: dict[str, Any]) -> tuple[str, bool, float]:
    """(room type, chosen by the user?, confidence). Re-guessed every time, so fixing the
    detections also fixes the guess."""
    chosen = row.get("room_type")
    if chosen:
        return chosen, True, 1.0
    names = [d["class_name"] for d in row.get("detected_furniture") or [] if d["class_name"] in FURNITURE]
    guess = infer_room_type(names)
    return guess.room_type, False, guess.confidence


def room_photo_schema(p: dict[str, Any], image_url: str) -> RoomPhotoResponse:
    return RoomPhotoResponse(
        id=p["id"], wall=p["wall"], image_url=image_url, image_width=p["image_width"],
        image_height=p["image_height"], detected_furniture=[d["class_name"] for d in p.get("detections") or []],
        created_at=p["created_at"],
    )


def wall_views(row: dict[str, Any]):
    """The extra wall photos of a stored analysis, as the planner's own type."""
    from app.ai.space_planning import WallView
    return [WallView(p["wall"], [Detection(d["class_name"], float(d["bbox_x"]), float(d["bbox_y"]),
                                           float(d["bbox_width"]), float(d["bbox_height"]),
                                           float(d["confidence_score"])) for d in p.get("detections") or []],
                     int(p["image_width"]), int(p["image_height"]))
            for p in sorted(row.get("room_photos") or [], key=lambda p: p["wall"])]


def analysis_schema(row: dict[str, Any], image_url: str, photo_urls: dict[str, str] | None = None
                    ) -> RoomAnalysisResponse:
    wall, floor = surfaces_from_row(row)
    room_type, chosen, confidence = room_type_of(row)
    furniture = sorted(row.get("detected_furniture") or [], key=lambda d: -float(d["confidence_score"]))
    return RoomAnalysisResponse(
        id=row["id"],
        title=row["title"],
        image_url=image_url,
        image_width=row["image_width"],
        image_height=row["image_height"],
        is_empty_room=row["is_empty_room"],
        is_saved=row["is_saved"],
        selected_style=row.get("selected_style"),
        room_type=room_type,
        room_type_chosen=chosen,
        room_type_confidence=confidence,
        recommendations_stale=bool(row.get("recommendations_stale")),
        dominant_colours=[dominant_colour_schema(colour_from_row(c)) for c in row.get("dominant_colours") or []],
        wall_colour=dominant_colour_schema(wall) if wall else None,
        floor_colour=dominant_colour_schema(floor) if floor else None,
        detected_furniture=[detection_schema(d) for d in furniture],
        created_at=row["created_at"],
        extra_photos=[room_photo_schema(p, (photo_urls or {}).get(p["image_path"], ""))
                      for p in sorted(row.get("room_photos") or [], key=lambda p: p["wall"])],
        saved_plans=[SavedPlan.model_validate(p) for p in row.get("saved_plans") or []],
        colour_sets=_colour_sets(row.get("colour_sets")),
    )


def _message(s: dict[str, Any]) -> Message:
    return Message(code=s["message_code"], params=s.get("message_params") or {})


def recommendations_schema(row: dict[str, Any]) -> RecommendationResponse | None:
    """Rebuild a saved recommendation set; None if never generated."""
    if row.get("room_length_m") is None:
        return None
    length, width = float(row["room_length_m"]), float(row["room_width_m"])
    area = length * width
    occupied = float(row["occupied_area_m2"] or 0)
    suggestions = row.get("suggestions") or []
    layout = row.get("layout")
    return RecommendationResponse(
        analysis_id=row["id"],
        room_length_m=length,
        room_width_m=width,
        dimensions_estimated=bool(row.get("dimensions_estimated")),
        space_summary=SpaceSummary(
            room_area_m2=round(area, 2),
            occupied_area_m2=occupied,
            remaining_area_m2=round(max(area - occupied, 0.0), 2),
            occupancy_pct=float(row["occupancy_pct"] or 0),
            high_occupancy=bool(row["high_occupancy"]),
        ),
        colour_recommendations=[
            ColourRecommendation(rule_type=r["rule_type"], recommended_hex=r["recommended_hex"],
                                 source_hex=r["source_hex"], harmony_score=float(r["harmony_score"]))
            for r in row.get("colour_recommendations") or []
        ],
        arrangement_suggestions=[
            ArrangementSuggestion(scenario=s["scenario"], message=_message(s))
            for s in suggestions if s["kind"] == "arrangement"
        ],
        size_suggestions=[
            SizeSuggestion(
                furniture_type=s["furniture_type"], size_label=s["size_label"],
                max_length_m=None if s["max_length_m"] is None else float(s["max_length_m"]),
                max_width_m=None if s["max_width_m"] is None else float(s["max_width_m"]),
                fits=s["fits"], message=_message(s),
            )
            for s in suggestions if s["kind"] == "size"
        ],
        layout=LayoutPlan.model_validate(layout) if layout else None,
        layout_edited=bool(row.get("layout_edited")),
    )


def compatibility_schema(row: dict[str, Any], image_url: str) -> CompatibilityResponse:
    return CompatibilityResponse(
        id=row["id"],
        analysis_id=row["analysis_id"],
        product_image_url=image_url,
        product_colour=DominantColour(
            hex_code=row["product_hex"],
            proportion_pct=100.0,
            hue=float(row["product_hue"]),
            saturation_pct=float(row["product_saturation_pct"]),
            value_pct=float(row["product_value_pct"]),
        ),
        product_colours=[ProductColourScore(**c) for c in row.get("product_colours") or []],
        room_effect=RoomEffect(**row["room_effect"]) if row.get("room_effect") else None,
        matched_room_hex=row["matched_room_hex"],
        compatibility_score_pct=float(row["compatibility_score_pct"]),
        has_colour_clash=row["has_colour_clash"],
        created_at=row["created_at"],
    )


def _colour_sets(raw: Any) -> ColourSets:
    """The stored colour sets; anything unreadable counts as none (never breaks loading a room)."""
    try:
        return ColourSets.model_validate(raw or {})
    except ValueError:
        return ColourSets()
