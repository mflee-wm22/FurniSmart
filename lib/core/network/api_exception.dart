/// Error codes returned by the backend (backend/app/core/errors.py) plus
/// client-side codes. Screens show [ApiException.message] to the user.
enum ApiErrorCode {
  unauthorized,
  invalidImage,
  imageTooLarge,
  productNotDetected,
  notARoom,
  invalidDimensions,
  validationError,
  notFound,
  modelUnavailable,
  storageError,
  databaseError,
  internalError,
  network,
  timeout,
}

class ApiException implements Exception {
  const ApiException(this.code, this.message, {this.statusCode});

  final ApiErrorCode code;
  final String message;
  final int? statusCode;

  static const _byServerCode = {
    'UNAUTHORIZED': ApiErrorCode.unauthorized,
    'INVALID_IMAGE': ApiErrorCode.invalidImage,
    'IMAGE_TOO_LARGE': ApiErrorCode.imageTooLarge,
    'PRODUCT_NOT_DETECTED': ApiErrorCode.productNotDetected,
    'NOT_A_ROOM': ApiErrorCode.notARoom,
    'INVALID_DIMENSIONS': ApiErrorCode.invalidDimensions,
    'VALIDATION_ERROR': ApiErrorCode.validationError,
    'NOT_FOUND': ApiErrorCode.notFound,
    'MODEL_UNAVAILABLE': ApiErrorCode.modelUnavailable,
    'STORAGE_ERROR': ApiErrorCode.storageError,
    'DATABASE_ERROR': ApiErrorCode.databaseError,
    'INTERNAL_ERROR': ApiErrorCode.internalError,
  };

  /// Messages from RSW3 UD1 A3 (network) and a generic fallback.
  static const serviceUnavailable =
      ApiException(ApiErrorCode.network, 'AI analysis service unavailable. Please check your network and try again.');
  static const timedOut =
      ApiException(ApiErrorCode.timeout, 'AI analysis service unavailable. Please check your network and try again.');

  factory ApiException.fromResponse(int statusCode, Object? body) {
    if (body is Map && body['error'] is Map) {
      final err = body['error'] as Map;
      return ApiException(
        _byServerCode[err['code']] ?? ApiErrorCode.internalError,
        err['message'] as String? ?? 'Something went wrong. Please try again.',
        statusCode: statusCode,
      );
    }
    // The server answered but is not working (e.g. 502/503 while Render restarts): not the user's connection.
    if (statusCode >= 500) return ApiException(ApiErrorCode.modelUnavailable, serviceUnavailable.message, statusCode: statusCode);
    return ApiException(ApiErrorCode.internalError, 'Something went wrong. Please try again.', statusCode: statusCode);
  }

  @override
  String toString() => 'ApiException($code, $statusCode): $message';
}
