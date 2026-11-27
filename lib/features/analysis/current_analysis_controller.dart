import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/settings/app_settings.dart';
import '../../data/furniture_types.dart';
import '../../data/models/colour_sets.dart';
import '../../data/models/compatibility_result.dart';
import '../../data/models/history.dart';
import '../../data/models/recommendations.dart';
import '../../data/models/room_analysis.dart';
import '../../data/repositories/furnismart_repository.dart';

/// The room the user is working on right now: either a fresh analysis or one
/// reopened from History. Recommendations and Compatibility screens read the
/// room palette and detections from here (RSW3 UD2/UD3 pre-conditions).
class CurrentAnalysis {
  const CurrentAnalysis({
    required this.analysis,
    this.recommendations,
    this.checks = const [],
  });

  final RoomAnalysis analysis;
  final Recommendations? recommendations;
  final List<CompatibilityResult> checks;

  CurrentAnalysis copyWith({
    RoomAnalysis? analysis,
    Recommendations? recommendations,
    List<CompatibilityResult>? checks,
  }) =>
      CurrentAnalysis(
        analysis: analysis ?? this.analysis,
        recommendations: recommendations ?? this.recommendations,
        checks: checks ?? this.checks,
      );
}

class CurrentAnalysisController extends Notifier<CurrentAnalysis?> {
  @override
  CurrentAnalysis? build() {
    // Forget the working room when the user logs out or switches account.
    ref.watch(currentSessionProvider.select((s) => s?.user.id));
    return null;
  }

  FurniSmartRepository get _repo => ref.read(furniSmartRepositoryProvider);

  void setAnalysis(RoomAnalysis analysis) {
    state = CurrentAnalysis(analysis: analysis);
    _remember(analysis.id);
  }

  void loadFromDetail(AnalysisDetail detail) {
    state = CurrentAnalysis(
      analysis: detail.analysis,
      recommendations: detail.recommendations,
      checks: detail.compatibilityChecks,
    );
    _remember(detail.analysis.id);
  }

  static const _lastKey = 'room.last';

  void _remember(String? id) {
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      id == null ? prefs.remove(_lastKey) : prefs.setString(_lastKey, id);
    } catch (_) {
      // No preferences (tests): nothing to remember.
    }
  }

  /// On start: reopen the room the user was working on, with its plan and checks.
  /// A room deleted meanwhile is simply forgotten.
  Future<void> restoreLast() async {
    if (state != null) return;
    String? id;
    try {
      id = ref.read(sharedPreferencesProvider).getString(_lastKey);
    } catch (_) {
      return;
    }
    if (id == null) return;
    try {
      final detail = await _repo.analysisDetail(id);
      if (state == null) loadFromDetail(detail);
    } on ApiException catch (e) {
      if (e.code == ApiErrorCode.notFound) _remember(null);
    }
  }

  void setRecommendations(Recommendations recs) {
    final current = state;
    if (current != null && current.analysis.id == recs.analysisId) {
      // Fresh recommendations are never out of date.
      state = current.copyWith(
        recommendations: recs,
        analysis: current.analysis.copyWith(recommendationsStale: false),
      );
    }
  }

  /// Regenerate the recommendations (after detections were corrected, or to get a fresh
  /// layout). Keeps the room size the user typed; if it was estimated, it is estimated again.
  ///
  /// [keepEdits]: the user's own layout stays; only the pieces that detections added or removed change.
  Future<void> refreshRecommendations({bool keepEdits = false}) async {
    final current = state;
    if (current == null) return;
    final recs = current.recommendations;
    final typed = recs != null && !recs.dimensionsEstimated;
    final fresh = await _repo.generateRecommendations(
      current.analysis.id,
      lengthM: typed ? recs.roomLengthM : null,
      widthM: typed ? recs.roomWidthM : null,
      keepEdits: keepEdits,
    );
    setRecommendations(fresh);
  }

  /// Add (or replace) the photo of another wall. The plan then needs updating, so the
  /// recommendations are marked out of date (the Ideas tab refreshes them, keeping edits).
  /// Returns the server's warning, e.g. 'different_room' (null = fine).
  Future<String?> addWallPhoto(String wall, Uint8List bytes, String filename) async {
    final current = state;
    if (current == null) return null;
    final fresh = await _repo.addWallPhoto(current.analysis.id, wall, bytes, filename: filename);
    _setPhotos(fresh);
    return fresh.photoWarning;
  }

  Future<void> removeWallPhoto(String wall) async {
    final current = state;
    if (current == null) return;
    _setPhotos(await _repo.removeWallPhoto(current.analysis.id, wall));
  }

  void _setPhotos(RoomAnalysis fresh) {
    final now = state;
    if (now == null || now.analysis.id != fresh.id) return;
    state = now.copyWith(
      analysis: now.analysis.withExtraPhotos(fresh.extraPhotos).copyWith(
            recommendationsStale: now.recommendations != null ? true : null,
          ),
    );
  }

  /// Keep the current 2D plan as "Plan A/B/C" (at most 3; the caller checks there is room).
  Future<void> savePlanForCompare(String name) async {
    final current = state;
    final plan = current?.recommendations?.layout;
    if (current == null || plan == null) return;
    await _setSavedPlans([...current.analysis.savedPlans, SavedPlan(name: name, plan: plan, savedAt: DateTime.now())]);
  }

  Future<void> deleteSavedPlan(int index) async {
    final current = state;
    if (current == null) return;
    await _setSavedPlans([...current.analysis.savedPlans]..removeAt(index));
  }

  /// Make a saved plan the room's plan again (the current one is replaced, so save it first if wanted).
  Future<void> useSavedPlan(int index) async {
    final saved = state?.analysis.savedPlans[index];
    if (saved != null) await saveLayout(saved.plan);
  }

  /// Stores the room's colour sets on the server (so every phone has them), then here.
  Future<void> saveColourSets(ColourSets sets) async {
    final current = state;
    if (current == null) return;
    final stored = await _repo.saveColourSets(current.analysis.id, sets);
    final now = state;
    if (now != null && now.analysis.id == current.analysis.id) {
      state = now.copyWith(analysis: now.analysis.withColourSets(stored));
    }
  }

  Future<void> _setSavedPlans(List<SavedPlan> plans) async {
    final current = state;
    if (current == null) return;
    final stored = await _repo.saveSavedPlans(current.analysis.id, plans);
    final now = state;
    if (now != null && now.analysis.id == current.analysis.id) {
      state = now.copyWith(analysis: now.analysis.withSavedPlans(stored));
    }
  }

  // Editing (v1.2): every call talks to the server first, then updates local state. -----

  /// Store the 2D layout as the user arranged it. Throws ApiException on failure.
  Future<void> saveLayout(LayoutPlan plan) async {
    final current = state;
    final recs = current?.recommendations;
    if (current == null || recs == null) return;
    final (saved, summary) = await _repo.saveLayout(current.analysis.id, plan);
    state = current.copyWith(recommendations: recs.withLayout(saved, edited: true, summary: summary));
  }

  /// Remember the chosen style. Updates the screen first; undone if the server refuses.
  Future<void> chooseStyle(String? style) async {
    final current = state;
    if (current == null) return;
    state = current.copyWith(analysis: current.analysis.withStyle(style));
    try {
      await _repo.saveStyle(current.analysis.id, style);
    } catch (_) {
      state = state?.copyWith(analysis: state!.analysis.withStyle(current.analysis.selectedStyle));
      rethrow;
    }
  }

  /// "This is a bedroom": the user's own answer beats the guess. null goes back to guessing.
  Future<void> chooseRoomType(String? roomType) async {
    final current = state;
    if (current == null) return;
    await _repo.saveRoomType(current.analysis.id, roomType);
    if (roomType != null) {
      state = state?.copyWith(
          analysis: state!.analysis.withRoomType(roomType, chosen: true).copyWith(recommendationsStale: true));
    } else {
      await _syncRoomType(markStale: true);
    }
  }

  /// The guess depends on the furniture, so ask the server again after the furniture changed.
  /// Failure is harmless: the old guess just stays on screen.
  Future<void> _syncRoomType({bool markStale = false}) async {
    final current = state;
    if (current == null) return;
    try {
      final fresh = (await _repo.analysisDetail(current.analysis.id)).analysis;
      final now = state;
      if (now == null || now.analysis.id != fresh.id) return;
      var next = now.analysis.withRoomType(fresh.roomType, chosen: fresh.roomTypeChosen);
      if (markStale) next = next.copyWith(recommendationsStale: true);
      state = now.copyWith(analysis: next);
    } catch (_) {}
  }

  void _setFurniture(List<DetectedFurniture> furniture) {
    final current = state;
    if (current == null) return;
    state = current.copyWith(analysis: current.analysis.copyWith(detectedFurniture: furniture, recommendationsStale: true));
    if (!current.analysis.roomTypeChosen) unawaited(_syncRoomType());
  }

  Future<void> addFurniture({
    required String className,
    required double x,
    required double y,
    required double width,
    required double height,
  }) async {
    final current = state;
    if (current == null) return;
    final created = await _repo.addFurniture(current.analysis.id,
        className: className, x: x, y: y, width: width, height: height);
    _setFurniture([...state!.analysis.detectedFurniture, created]);
  }

  Future<void> relabelFurniture(String furnitureId, String className) async {
    final current = state;
    if (current == null) return;
    final updated = await _repo.relabelFurniture(current.analysis.id, furnitureId, className);
    _setFurniture([
      for (final f in state!.analysis.detectedFurniture) f.id == furnitureId ? updated : f,
    ]);
  }

  /// "Yes, that is right": the item stops being unsure. Nothing else changes, so the
  /// recommendations stay valid.
  Future<void> confirmFurniture(String furnitureId) async {
    final current = state;
    if (current == null) return;
    await _repo.confirmFurniture(current.analysis.id, furnitureId);
    final now = state!;
    state = now.copyWith(
      analysis: now.analysis.copyWith(detectedFurniture: [
        for (final f in now.analysis.detectedFurniture) f.id == furnitureId ? f.asConfirmed() : f,
      ]),
    );
  }

  /// "This room is empty": drop every piece of furniture, keep doors and windows.
  Future<void> deleteAllFurniture() async {
    final current = state;
    if (current == null) return;
    await _repo.deleteAllFurniture(current.analysis.id);
    _setFurniture([for (final f in state!.analysis.detectedFurniture) if (openingTypes.contains(f.className)) f]);
  }

  Future<void> deleteFurniture(String furnitureId) async {
    final current = state;
    if (current == null) return;
    await _repo.deleteFurniture(current.analysis.id, furnitureId);
    _setFurniture([for (final f in state!.analysis.detectedFurniture) if (f.id != furnitureId) f]);
  }

  void addCheck(CompatibilityResult result) {
    final current = state;
    if (current != null && current.analysis.id == result.analysisId) {
      state = current.copyWith(checks: [result, ...current.checks]);
    }
  }

  void removeCheck(String checkId) {
    final current = state;
    if (current != null) state = current.copyWith(checks: [for (final c in current.checks) if (c.id != checkId) c]);
  }

  /// UD4 step 3-4: "Save" keeps the analysis and everything attached to it.
  Future<void> save({String? title}) async {
    final current = state;
    if (current == null) return;
    await _repo.saveAnalysis(current.analysis.id, title: title);
    final trimmed = title?.trim();
    state = current.copyWith(
      analysis: current.analysis.copyWith(
        title: (trimmed != null && trimmed.isNotEmpty) ? trimmed : null,
        isSaved: true,
      ),
    );
  }

  void clearIfMatches(String analysisId) {
    if (state?.analysis.id == analysisId) {
      state = null;
      _remember(null);
    }
  }
}

final currentAnalysisProvider =
    NotifierProvider<CurrentAnalysisController, CurrentAnalysis?>(CurrentAnalysisController.new);
