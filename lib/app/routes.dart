/// All route paths in one place, so screens never hard-code strings.
class Routes {
  Routes._();
  static const welcome = '/welcome'; // first-run tutorial
  static const auth = '/auth';
  static const forgotPassword = '/auth/forgot';
  static const verifyEmail = '/auth/verify'; // ?email=...
  static const analysis = '/analysis';
  static const recommendations = '/recommendations';
  static const compatibility = '/compatibility';
  static const history = '/history';
  static const settings = '/settings';
}
