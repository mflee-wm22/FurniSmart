import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../data/models/profile.dart';

/// The signed-in user's profile (name + avatar). Reloads on account switch.
class ProfileController extends AsyncNotifier<Profile> {
  @override
  Future<Profile> build() {
    ref.watch(currentSessionProvider.select((s) => s?.user.id));
    return ref.read(furniSmartRepositoryProvider).profile();
  }

  /// Throws ApiException on failure so the screen can show the message.
  Future<void> setName(String name) async {
    state = AsyncData(await ref.read(furniSmartRepositoryProvider).updateDisplayName(name));
  }

  Future<void> setAvatar(Uint8List bytes, String filename) async {
    state = AsyncData(await ref.read(furniSmartRepositoryProvider).uploadAvatar(bytes, filename: filename));
  }
}

final profileProvider = AsyncNotifierProvider<ProfileController, Profile>(ProfileController.new);
