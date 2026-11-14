"""Convert database rows (dicts from PostgREST) into API schemas and AI types."""

from typing import Any

from app.ai.colour_extraction import ColourResult
from app.ai.furniture_detection import Detection
from app.schemas import (
    ArrangementSuggestion, ColourRecommendation, CompatibilityResponse, DetectedFurniture,
    DominantColour, RecommendationResponse, RoomAnalysisResponse, SizeSuggestion, SpaceSummary,
)


def colour_from_row(row: dict[str, Any]) -> ColourResult:
    return ColourResult(
        hex_code=row["hex_code"],
        proportion_pct=float(row["proportion_pct"]),
        hue=float(row["hue"]),
        saturation_pct=float(row["saturation_pct"]),
        value_pct=float(row["value_pct"]),
        rgb=tuple(int(row["hex_code"][i:i + 2], 16) for i in (1, 3, 5)),  # type: ignore[arg-type]
    )


def detection_from_row(row: dict[str, Any]) -> Detection:
    return Detection(
        class_name=row["class_name"],
        bbox_x=float(row["bbox_x"]),
        bbox_y=float(row["bbox_y"]),
        bbox_width=float(row["bbox_width"]),
        bbox_height=float(row["bbox_height"]),
        confidence_score=float(row["confidence_score"]),
    )


def dominant_colour_schema(c: ColourResult) -> DominantColour:
    return DominantColour(hex_code=c.hex_code, proportion_pct=c.proportion_pct, hue=c.hue,
                          saturation_pct=c.saturation_pct, value_pct=c.value_pct)


def detection_schema(d: Detection) -> DetectedFurniture:
    return DetectedFurniture(**d.__dict__)


def analysis_schema(row: dict[str, Any], image_url: str) -> RoomAnalysisResponse:
    return RoomAnalysisResponse(
        id=row["id"],
        title=row["title"],
        image_url=image_url,
        image_width=row["image_width"],
        image_height=row["image_height"],
        is_empty_room=row["is_empty_room"],
        is_saved=row["is_saved"],
        dominant_colours=[dominant_colour_schema(colour_from_row(c)) for c in row.get("dominant_colours") or []],
        detected_furniture=[detection_schema(detection_from_row(d)) for d in row.get("detected_furniture") or []],
        created_at=row["created_at"],
    )


def recommendations_schema(row: dict[str, Any]) -> RecommendationResponse | None:
    """Rebuild a saved recommendation set; None if never generated."""
    if row.get("room_length_m") is None:
        return None
    length, width = float(row["room_length_m"]), float(row["room_width_m"])
    area = length * width
    occupied = float(row["occupied_area_m2"] or 0)
    suggestions = row.get("suggestions") or []
    return RecommendationResponse(
        analysis_id=row["id"],
        room_length_m=length,
        room_width_m=width,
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
            ArrangementSuggestion(scenario=s["scenario"], message=s["message"])
            for s in suggestions if s["kind"] == "arrangement"
        ],
        size_suggestions=[
            SizeSuggestion(
                furniture_type=s["furniture_type"], size_label=s["size_label"],
                max_length_m=None if s["max_length_m"] is None else float(s["max_length_m"]),
                max_width_m=None if s["max_width_m"] is None else float(s["max_width_m"]),
                fits=s["fits"], message=s["message"],
            )
            for s in suggestions if s["kind"] == "size"
        ],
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
        matched_room_hex=row["matched_room_hex"],
        compatibility_score_pct=float(row["compatibility_score_pct"]),
        has_colour_clash=row["has_colour_clash"],
        created_at=row["created_at"],
    )
