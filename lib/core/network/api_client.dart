import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show GoTrueClient;

import '../config/env.dart';
import 'api_exception.dart';

/// HTTP client for the FurniSmart FastAPI backend.
///
/// * Adds `Authorization: Bearer <Supabase access token>` to every call
///   (RSW3 Section 4.4.1).
/// * On a 401 it refreshes the Supabase session once and retries.
/// * Converts every failure into an [ApiException] with a user-facing message.
class ApiClient {
  ApiClient(this._auth)
      : _dio = Dio(BaseOptions(
          baseUrl: Env.apiBaseUrl,
          connectTimeout: const Duration(seconds: 20),
          sendTimeout: const Duration(seconds: 60),
          // Render's free tier sleeps after 15 min idle; a cold start takes
          // ~30-60 s before the first response. Warm requests take < 10 s (NFR1).
          receiveTimeout: const Duration(seconds: 90),
          responseType: ResponseType.json,
        )) {
    _dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final token = _auth.currentSession?.accessToken;
        if (token != null) options.headers['Authorization'] = 'Bearer $token';
        handler.next(options);
      },
      onError: (error, handler) async {
        final alreadyRetried = error.requestOptions.extra['retried'] == true;
        if (error.response?.statusCode == 401 && !alreadyRetried && error.requestOptions.data is! FormData) {
          try {
            final refreshed = await _auth.refreshSession();
            final token = refreshed.session?.accessToken;
            if (token != null) {
              final retry = error.requestOptions
                ..headers['Authorization'] = 'Bearer $token'
                ..extra['retried'] = true;
              return handler.resolve(await _dio.fetch(retry));
            }
          } catch (_) {
            // Fall through: report the original 401.
          }
        }
        handler.next(error);
      },
    ));
  }

  final GoTrueClient _auth;
  final Dio _dio;

  /// Wakes a sleeping free-tier server. True when it answered.
  Future<bool> wakeUp() async {
    try {
      await _dio.get<void>('/health', options: Options(receiveTimeout: const Duration(seconds: 90)));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> getJson(String path, {Map<String, dynamic>? query}) =>
      _send(() => _dio.get<Map<String, dynamic>>(path, queryParameters: query));

  Future<Map<String, dynamic>> postJson(String path, Map<String, dynamic> body) =>
      _send(() => _dio.post<Map<String, dynamic>>(path, data: body));

  Future<void> postEmpty(String path, Map<String, dynamic> body) async {
    await _send(() => _dio.post<void>(path, data: body));
  }

  Future<Map<String, dynamic>> patchJson(String path, Map<String, dynamic> body) =>
      _send(() => _dio.patch<Map<String, dynamic>>(path, data: body));

  Future<Map<String, dynamic>> putJson(String path, Map<String, dynamic> body) =>
      _send(() => _dio.put<Map<String, dynamic>>(path, data: body));

  /// PUT that answers 204 No Content.
  Future<void> putEmpty(String path, Map<String, dynamic> body) async {
    await _send(() => _dio.put<void>(path, data: body));
  }

  /// POST JSON, receive raw bytes (e.g. a generated JPEG). Error bodies are
  /// still JSON, so they are decoded before being mapped to ApiException.
  Future<Uint8List> postForBytes(String path, Map<String, dynamic> body) async =>
      (await postForBytesWithHeader(path, body, null)).$1;

  /// Like [postForBytes], also returning one response header (null if absent).
  Future<(Uint8List, String?)> postForBytesWithHeader(String path, Map<String, dynamic> body, String? header,
      {Duration? timeout}) async {
    try {
      final r = await _dio.post<List<int>>(path,
          data: body, options: Options(responseType: ResponseType.bytes, receiveTimeout: timeout));
      return (Uint8List.fromList(r.data ?? const []), header == null ? null : r.headers.value(header));
    } on DioException catch (e) {
      final raw = e.response?.data;
      if (raw is List<int>) {
        try {
          final decoded = jsonDecode(utf8.decode(raw));
          throw ApiException.fromResponse(e.response?.statusCode ?? 500, decoded);
        } on FormatException {
          // Not JSON: fall through to the generic mapping.
        }
      }
      throw _map(e);
    }
  }

  Future<void> delete(String path) async {
    await _send(() => _dio.delete<void>(path));
  }

  Future<Map<String, dynamic>> deleteJson(String path) =>
      _send(() => _dio.delete<Map<String, dynamic>>(path));

  /// Multipart upload. A fresh token is fetched first because a FormData body
  /// cannot be re-sent by the 401 retry above.
  Future<Map<String, dynamic>> postImage(
    String path, {
    required Uint8List bytes,
    required String filename,
    Map<String, String> fields = const {},
    bool put = false,
  }) async {
    await _ensureFreshToken();
    final data = FormData.fromMap({
      ...fields,
      'image': MultipartFile.fromBytes(bytes, filename: filename),
    });
    return _send(() => put
        ? _dio.put<Map<String, dynamic>>(path, data: data)
        : _dio.post<Map<String, dynamic>>(path, data: data));
  }

  Future<void> _ensureFreshToken() async {
    final session = _auth.currentSession;
    final expiresAt = session?.expiresAt;
    if (session == null || expiresAt == null) return;
    final secondsLeft = expiresAt - DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (secondsLeft < 120) {
      try {
        await _auth.refreshSession();
      } catch (_) {}
    }
  }

  Future<T> _send<T>(Future<Response<dynamic>> Function() call) async {
    try {
      final response = await call();
      return (response.data ?? <String, dynamic>{}) as T;
    } on DioException catch (e) {
      throw _map(e);
    }
  }

  ApiException _map(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return ApiException.timedOut;
      case DioExceptionType.connectionError:
        return ApiException.serviceUnavailable;
      case DioExceptionType.badResponse:
        return ApiException.fromResponse(e.response?.statusCode ?? 500, e.response?.data);
      default:
        return ApiException.serviceUnavailable;
    }
  }
}
