import 'dart:typed_data';

import '../../core/network/api_client.dart';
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

  Future<void> wakeUpServer() => _api.wakeUp();

  // UD1 ----------------------------------------------------------------------
  /// [emptyRoom]: the user says there is no furniture, so only doors and windows are looked for.
  Future<RoomAnalysis> analyseRoom(Uint8List imageBytes,
      {required String filename, String? title, bool emptyRoom = false}) async {
    final json = await _api.postImage(
      '/v1/rooms/analyze',
      bytes: imageBytes,
      filename: filename,
      fields: {
        if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
        if (emptyRoom) 'empty_room': 'true',
      },
    );
    return RoomAnalysis.fromJson(json);
  }

  // UD2 ----------------------------------------------------------------------
  /// Pass both dimensions, or neither (the backend then estimates the size).
  Future<Recommendations> generateRecommendations(String analysisId, {double? lengthM, double? widthM}) async {
    final json = await _api.postJson('/v1/rooms/$analysisId/recommendations', {
      if (lengthM != null && widthM != null) ...{'room_length_m': lengthM, 'room_width_m': widthM},
    });
    return Recommendations.fromJson(json);
  }

  /// JPEG of the room photo with one item repainted.
  Future<Uint8List> recolourPreview(String analysisId, {required String furnitureId, required String hex}) =>
      _api.postForBytes('/v1/rooms/$analysisId/recolour', {'furniture_id': furnitureId, 'target_hex': hex});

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

  Future<void> deleteFurniture(String analysisId, String furnitureId) =>
      _api.delete('/v1/rooms/$analysisId/furniture/$furnitureId');

  /// "This room is empty": removes every detected piece of furniture (doors and windows stay).
  Future<void> deleteAllFurniture(String analysisId) => _api.delete('/v1/rooms/$analysisId/furniture');

  // UD3 ----------------------------------------------------------------------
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
