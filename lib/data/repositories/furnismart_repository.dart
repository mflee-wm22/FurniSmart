import 'dart:typed_data';

import '../../core/network/api_client.dart';
import '../models/compatibility_result.dart';
import '../models/history.dart';
import '../models/recommendations.dart';
import '../models/room_analysis.dart';

/// The only place the app talks to the FastAPI backend. Endpoints are
/// defined in backend/app/routers/.
class FurniSmartRepository {
  FurniSmartRepository(this._api);

  final ApiClient _api;

  Future<void> wakeUpServer() => _api.wakeUp();

  // UD1 ----------------------------------------------------------------------
  Future<RoomAnalysis> analyseRoom(Uint8List imageBytes, {required String filename, String? title}) async {
    final json = await _api.postImage(
      '/v1/rooms/analyze',
      bytes: imageBytes,
      filename: filename,
      fields: {if (title != null && title.trim().isNotEmpty) 'title': title.trim()},
    );
    return RoomAnalysis.fromJson(json);
  }

  // UD2 ----------------------------------------------------------------------
  Future<Recommendations> generateRecommendations(String analysisId, double lengthM, double widthM) async {
    final json = await _api.postJson('/v1/rooms/$analysisId/recommendations', {
      'room_length_m': lengthM,
      'room_width_m': widthM,
    });
    return Recommendations.fromJson(json);
  }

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
}
