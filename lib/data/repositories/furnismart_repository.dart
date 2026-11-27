import 'dart:typed_data';

import '../../core/network/api_client.dart';
import '../models/colour_sets.dart';
import '../models/compatibility_result.dart';
import '../models/history.dart';
import '../models/profile.dart';
import '../models/recommendations.dart';
import '../models/room_analysis.dart';
import '../models/style.dart';

/// The only place the app talks to the FastAPI backend. Endpoints are
/// defined in backend/app/routers/.
class FurniSmartRepository {
  FurniSmartRepository(this._api);

  final ApiClient _api;

  Future<bool> wakeUpServer() => _api.wakeUp();

  // UD1 ----------------------------------------------------------------------
  /// [emptyRoom]: the user says there is no furniture, so only doors and windows are looked for.
  Future<RoomAnalysis> analyseRoom(Uint8List imageBytes,
      {required String filename, String? title, bool emptyRoom = false, bool correctLighting = true,
      ({double x, double y})? whitePoint}) async {
    final json = await _api.postImage(
      '/v1/rooms/analyze',
      bytes: imageBytes,
      filename: filename,
      fields: {
        if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
        if (emptyRoom) 'empty_room': 'true',
        if (!correctLighting) 'lighting': 'off',
        if (whitePoint != null) ...{
          'white_x': whitePoint.x.toStringAsFixed(4),
          'white_y': whitePoint.y.toStringAsFixed(4),
        },
      },
    );
    return RoomAnalysis.fromJson(json);
  }

  /// Optional photo of another wall: 'left', 'right' or 'bottom'. Replaces an earlier one.
  Future<RoomAnalysis> addWallPhoto(String analysisId, String wall, Uint8List imageBytes,
          {required String filename}) async =>
      RoomAnalysis.fromJson(await _api.postImage('/v1/rooms/$analysisId/photos/$wall',
          bytes: imageBytes, filename: filename, put: true));

  Future<RoomAnalysis> removeWallPhoto(String analysisId, String wall) async =>
      RoomAnalysis.fromJson(await _api.deleteJson('/v1/rooms/$analysisId/photos/$wall'));

  // UD2 ----------------------------------------------------------------------
  /// Pass both dimensions, or neither (the backend then estimates the size).
  /// [keepEdits]: keep the user's own layout and only add or remove the pieces that corrected
  /// detections changed. Without it the layout starts again from a fresh suggestion.
  Future<Recommendations> generateRecommendations(String analysisId,
      {double? lengthM, double? widthM, bool keepEdits = false, String? referenceFurnitureId, double? referenceWidthM}) async {
    final json = await _api.postJson('/v1/rooms/$analysisId/recommendations', {
      if (lengthM != null && widthM != null) ...{'room_length_m': lengthM, 'room_width_m': widthM},
      if (keepEdits) 'keep_edits': true,
      // Measured piece: sets the scale of the photo (ignored when a room size is typed).
      if (referenceFurnitureId != null && referenceWidthM != null) ...{
        'reference_furniture_id': referenceFurnitureId,
        'reference_width_m': referenceWidthM,
      },
    });
    return Recommendations.fromJson(json);
  }

  /// JPEG of the room photo with one item repainted.
  /// The room photo with every item in [colours] (furniture id -> #RRGGBB) repainted at once.
  Future<Uint8List> recolourPreview(String analysisId, Map<String, String> colours) =>
      _api.postForBytes('/v1/rooms/$analysisId/recolour', {
        'items': [for (final e in colours.entries) {'furniture_id': e.key, 'target_hex': e.value}],
      });

  /// The room photo showing [plan] (v1.20): real pieces kept, moved or erased, new ones drawn.
  /// [moves] false: the real furniture stays as the photo shows it; only new pieces are added.
  Future<(Uint8List, StagingCounts)> stagedPhoto(String analysisId, LayoutPlan plan, {bool moves = true}) async {
    final (bytes, header) = await _api.postForBytesWithHeader(
        '/v1/rooms/$analysisId/staged-photo', {'layout': plan.toJson(), 'moves': moves}, 'x-staging',
        timeout: const Duration(seconds: 90));
    return (bytes, StagingCounts.parse(header));
  }

  /// The plan drawn as a 3D room (v1.23) from [view]: 'front', 'left' or 'right'.
  Future<Uint8List> roomView(String analysisId, LayoutPlan plan, String view) =>
      _api.postForBytes('/v1/rooms/$analysisId/room-view', {'layout': plan.toJson(), 'view': view});

  /// The plan as a 3D scene the app draws itself (room size, colours, doors and windows, and
  /// every piece as coloured parts); see assets/room3d.
  Future<Map<String, dynamic>> roomScene(String analysisId, LayoutPlan plan) =>
      _api.postJson('/v1/rooms/$analysisId/room-scene', {'layout': plan.toJson()});

  /// Replaces the room's colour sets (at most 3) and which one is in use; returns what was stored.
  Future<ColourSets> saveColourSets(String analysisId, ColourSets sets) async =>
      ColourSets.fromJson(await _api.putJson('/v1/rooms/$analysisId/colour-sets', sets.toJson()));

  Future<StyleOverview> styleOverview(String analysisId) async =>
      StyleOverview.fromJson(await _api.getJson('/v1/rooms/$analysisId/styles'));

  Future<StyleRecommendation> styleRecommendation(String analysisId, String style) async =>
      StyleRecommendation.fromJson(await _api.getJson('/v1/rooms/$analysisId/styles/$style'));

  // Editing (v1.2) -------------------------------------------------------------
  /// Returns the stored plan and the floor usage recomputed from the pieces' sizes.
  Future<(LayoutPlan, SpaceSummary)> saveLayout(String analysisId, LayoutPlan plan) async {
    final json = await _api.putJson('/v1/rooms/$analysisId/layout', {'layout': plan.toJson()});
    return (
      LayoutPlan.fromJson(json['layout'] as Map<String, dynamic>),
      SpaceSummary.fromJson(json['space_summary'] as Map<String, dynamic>),
    );
  }

  Future<List<SavedPlan>> saveSavedPlans(String analysisId, List<SavedPlan> plans) async {
    final json = await _api.putJson('/v1/rooms/$analysisId/saved-plans', {
      'plans': [for (final p in plans) p.toJson()],
    });
    return [for (final p in json['plans'] as List) SavedPlan.fromJson(p as Map<String, dynamic>)];
  }

  /// `null` clears the choice.
  Future<void> saveStyle(String analysisId, String? style) =>
      _api.putEmpty('/v1/rooms/$analysisId/style', {'style': style});

  /// Pass null to go back to the automatic guess.
  Future<void> saveRoomType(String analysisId, String? roomType) =>
      _api.putEmpty('/v1/rooms/$analysisId/room-type', {'room_type': roomType});

  Future<DetectedFurniture> addFurniture(
    String analysisId, {
    required String className,
    required double x,
    required double y,
    required double width,
    required double height,
  }) async =>
      DetectedFurniture.fromJson(await _api.postJson('/v1/rooms/$analysisId/furniture', {
        'class_name': className,
        'bbox_x': x,
        'bbox_y': y,
        'bbox_width': width,
        'bbox_height': height,
      }));

  Future<DetectedFurniture> relabelFurniture(String analysisId, String furnitureId, String className) async =>
      DetectedFurniture.fromJson(
          await _api.patchJson('/v1/rooms/$analysisId/furniture/$furnitureId', {'class_name': className}));

  /// "Yes, that is right" for an item the app was unsure about.
  Future<void> confirmFurniture(String analysisId, String furnitureId) =>
      _api.postEmpty('/v1/rooms/$analysisId/furniture/$furnitureId/confirm', const {});

  Future<void> deleteFurniture(String analysisId, String furnitureId) =>
      _api.delete('/v1/rooms/$analysisId/furniture/$furnitureId');

  /// "This room is empty": removes every detected piece of furniture (doors and windows stay).
  Future<void> deleteAllFurniture(String analysisId) => _api.delete('/v1/rooms/$analysisId/furniture');

  // UD3 ----------------------------------------------------------------------
  Future<void> deleteCompatibilityCheck(String checkId) => _api.delete('/v1/compatibility/$checkId');

  Future<CompatibilityResult> checkCompatibility(String analysisId, Uint8List imageBytes,
      {required String filename}) async {
    final json = await _api.postImage(
      '/v1/compatibility',
      bytes: imageBytes,
      filename: filename,
      fields: {'analysis_id': analysisId},
    );
    return CompatibilityResult.fromJson(json);
  }

  // UD4 ----------------------------------------------------------------------
  Future<void> saveAnalysis(String analysisId, {String? title}) => _api.postEmpty(
        '/v1/history/$analysisId/save',
        {if (title != null && title.trim().isNotEmpty) 'title': title.trim()},
      );

  Future<HistoryPage> history({int limit = 20, int offset = 0}) async =>
      HistoryPage.fromJson(await _api.getJson('/v1/history', query: {'limit': limit, 'offset': offset}));

  Future<AnalysisDetail> analysisDetail(String analysisId) async =>
      AnalysisDetail.fromJson(await _api.getJson('/v1/history/$analysisId'));

  Future<void> deleteAnalysis(String analysisId) => _api.delete('/v1/history/$analysisId');

  // Profile -------------------------------------------------------------------
  Future<Profile> profile() async => Profile.fromJson(await _api.getJson('/v1/profile'));

  Future<Profile> updateDisplayName(String name) async =>
      Profile.fromJson(await _api.patchJson('/v1/profile', {'display_name': name}));

  Future<Profile> uploadAvatar(Uint8List bytes, {required String filename}) async =>
      Profile.fromJson(await _api.postImage('/v1/profile/avatar', bytes: bytes, filename: filename));

  Future<void> deleteAccount() => _api.delete('/v1/profile/account');
}
