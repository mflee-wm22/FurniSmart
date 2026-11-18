/// All route paths in one place, so screens never hard-code strings.
class Routes {
  Routes._();
  static const welcome = '/welcome'; // first-run tutorial
  static const auth = '/auth';
  static const forgotPassword = '/auth/forgot';
  static const verifyEmail = '/auth/verify'; // ?email=...
  static const analysis = '/analysis';
  static const recommendations = '/recommendations';

  /// The Ideas tab opened on its Layout page (e.g. after "Get recommendations"). The time makes
  /// every request new, so it works again when the tab is already open.
  static String recommendationsLayout() =>
      '$recommendations?tab=layout&at=${DateTime.now().millisecondsSinceEpoch}';
  static const compatibility = '/compatibility';
  static const history = '/history';
  static const settings = '/settings';
}
