import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';

/// The analysis server runs on Render's free tier, which sleeps after 15 idle
/// minutes and takes 30-60 s to start. The app wakes it on launch and when it
/// comes back to the foreground, and tells the user while it is starting.
enum ServerState {
  /// Asking; no banner yet (a server that is awake answers within a second or two).
  checking,

  /// Still no answer after [ServerStatus.slowAfter]: show "Starting the server".
  waking,

  /// Answered after a slow start: "Server ready" is shown for a moment.
  wokeUp,

  /// Answered.
  ready,

  /// No answer at all (no internet or server down).
  offline,
}

class ServerStatus extends Notifier<ServerState> {
  static const slowAfter = Duration(milliseconds: 2500);

  /// After this long in the background the server may have gone to sleep again.
  static const sleepAfter = Duration(minutes: 10);

  DateTime? _pausedAt;
  int _run = 0;
  AppLifecycleListener? _lifecycle;

  @override
  ServerState build() {
    _lifecycle = AppLifecycleListener(
      onPause: () => _pausedAt = DateTime.now(),
      onResume: () {
        final paused = _pausedAt;
        if (paused != null && DateTime.now().difference(paused) > sleepAfter) check();
      },
    );
    ref.onDispose(() => _lifecycle?.dispose());
    Future.microtask(check);
    return ServerState.checking;
  }

  Future<void> check() async {
    final run = ++_run;
    state = ServerState.checking;
    final slow = Timer(slowAfter, () {
      if (run == _run && state == ServerState.checking) state = ServerState.waking;
    });
    final ok = await ref.read(furniSmartRepositoryProvider).wakeUpServer();
    slow.cancel();
    if (run != _run) return;
    if (!ok) {
      state = ServerState.offline;
      return;
    }
    if (state != ServerState.waking) {
      state = ServerState.ready;
      return;
    }
    state = ServerState.wokeUp;
    Timer(const Duration(seconds: 3), () {
      if (run == _run && state == ServerState.wokeUp) state = ServerState.ready;
    });
  }
}

final serverStatusProvider = NotifierProvider<ServerStatus, ServerState>(ServerStatus.new);
