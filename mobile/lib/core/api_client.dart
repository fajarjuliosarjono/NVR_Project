import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'app_update.dart';
import 'models.dart';

/// Error dari API. [status] null berarti masalah jaringan.
class ApiException implements Exception {
  ApiException(this.status, this.code, this.message);
  final int? status;
  final String code;
  final String message;

  bool get isNetwork => status == null;
  bool get isAuth => status == 401;

  @override
  String toString() => message;
}

/// Penyimpanan kunci-nilai untuk token (aman di perangkat).
abstract class TokenStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureTokenStorage implements TokenStorage {
  // macOS: keychain "data protection" butuh entitlement dan penandatanganan khusus, sehingga build
  // lokal/debug gagal menyimpan (error -34018). Keychain biasa (login keychain) berfungsi tanpa itu.
  SecureTokenStorage([FlutterSecureStorage? s])
      : _s = s ?? const FlutterSecureStorage(mOptions: MacOsOptions(usesDataProtectionKeychain: false));
  final FlutterSecureStorage _s;

  @override
  Future<String?> read(String key) => _s.read(key: key);
  @override
  Future<void> write(String key, String value) => _s.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _s.delete(key: key);
}

class MemoryTokenStorage implements TokenStorage {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

enum _Refresh { ok, invalid, network }

/// Klien API NVR. Menyisipkan Bearer token, memperbarui token otomatis saat 401
/// (refresh token berputar, jadi hanya satu refresh berjalan pada satu waktu),
/// dan memanggil [onSessionExpired] bila refresh ditolak server.
class ApiClient {
  ApiClient({required this.storage, Dio? dio, this.onSessionExpired}) : _dio = dio ?? Dio() {
    _dio.options
      ..connectTimeout = const Duration(seconds: 15)
      ..sendTimeout = const Duration(seconds: 30)
      ..receiveTimeout = const Duration(seconds: 60)
      ..contentType = Headers.jsonContentType;
  }

  static const _kBase = 'base_url';
  static const _kAccess = 'access_token';
  static const _kRefresh = 'refresh_token';

  final TokenStorage storage;
  final Dio _dio;
  void Function()? onSessionExpired;

  String? _baseUrl;
  String? _access;
  String? _refresh;
  Completer<_Refresh>? _refreshing;

  String? get baseUrl => _baseUrl;
  bool get hasSession => _refresh != null;

  /// Memuat server dan token yang tersimpan.
  Future<void> init() async {
    _baseUrl = await storage.read(_kBase);
    _access = await storage.read(_kAccess);
    _refresh = await storage.read(_kRefresh);
    if (_baseUrl != null) _dio.options.baseUrl = _baseUrl!;
  }

  /// Merapikan input pengguna: tambahkan https:// bila skema kosong, buang garis miring akhir.
  static String normalizeUrl(String input) {
    var u = input.trim();
    if (u.isEmpty) throw ApiException(null, 'bad_url', 'Alamat server kosong');
    if (!u.startsWith('http://') && !u.startsWith('https://')) u = 'https://$u';
    u = u.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(u);
    if (uri == null || uri.host.isEmpty) throw ApiException(null, 'bad_url', 'Alamat server tidak valid');
    return u;
  }

  Future<void> setBaseUrl(String url) async {
    _baseUrl = normalizeUrl(url);
    _dio.options.baseUrl = _baseUrl!;
    await storage.write(_kBase, _baseUrl!);
  }

  Future<void> _saveTokens(String access, String refresh) async {
    _access = access;
    _refresh = refresh;
    await storage.write(_kAccess, access);
    await storage.write(_kRefresh, refresh);
  }

  Future<void> clearSession() async {
    _access = null;
    _refresh = null;
    await storage.delete(_kAccess);
    await storage.delete(_kRefresh);
  }

  // ---------- inti permintaan ----------

  ApiException _toApi(DioException e) {
    final res = e.response;
    if (res == null) {
      final msg = switch (e.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.receiveTimeout ||
        DioExceptionType.sendTimeout =>
          'Server tidak merespons (timeout)',
        _ => 'Tidak dapat terhubung ke server',
      };
      return ApiException(null, 'network', msg);
    }
    final d = res.data;
    if (d is Map) {
      return ApiException(res.statusCode, (d['code'] as String?) ?? 'error', (d['error'] as String?) ?? 'Permintaan gagal (${res.statusCode})');
    }
    return ApiException(res.statusCode, 'error', 'Permintaan gagal (${res.statusCode})');
  }

  Future<_Refresh> _refreshTokens() {
    final running = _refreshing;
    if (running != null) return running.future;
    final c = Completer<_Refresh>();
    _refreshing = c;
    () async {
      try {
        final r = await _dio.post<Map<String, dynamic>>('/v1/auth/refresh', data: {'refresh_token': _refresh});
        await _saveTokens(r.data!['access_token'] as String, r.data!['refresh_token'] as String);
        c.complete(_Refresh.ok);
      } on DioException catch (e) {
        final s = e.response?.statusCode;
        if (s == 401 || s == 400) {
          await clearSession();
          onSessionExpired?.call();
          c.complete(_Refresh.invalid);
        } else {
          c.complete(_Refresh.network); // jangan logout hanya karena jaringan bermasalah
        }
      } catch (_) {
        c.complete(_Refresh.network);
      } finally {
        _refreshing = null;
      }
    }();
    return c.future;
  }

  Future<dynamic> _request(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    bool auth = true,
  }) async {
    if (_baseUrl == null) throw ApiException(null, 'no_server', 'Alamat server belum diatur');
    Future<Response<dynamic>> once(String? token) => _dio.request<dynamic>(
          path,
          data: body,
          queryParameters: query,
          options: Options(method: method, headers: auth && token != null ? {'Authorization': 'Bearer $token'} : null),
        );

    final used = _access;
    try {
      return (await once(used)).data;
    } on DioException catch (e) {
      final needsRefresh = auth &&
          e.response?.statusCode == 401 &&
          (e.response?.data is Map ? (e.response!.data as Map)['code'] == 'unauthorized' : false) &&
          _refresh != null;
      if (!needsRefresh) throw _toApi(e);

      // Bila request lain sudah memperbarui token, cukup ulangi dengan token baru.
      if (_access == used) {
        switch (await _refreshTokens()) {
          case _Refresh.ok:
            break;
          case _Refresh.invalid:
            throw ApiException(401, 'session_expired', 'Sesi berakhir, silakan login ulang');
          case _Refresh.network:
            throw ApiException(null, 'network', 'Tidak dapat terhubung ke server');
        }
      }
      try {
        return (await once(_access)).data;
      } on DioException catch (e2) {
        throw _toApi(e2);
      }
    }
  }

  Map<String, dynamic> _map(dynamic d) => (d as Map).cast<String, dynamic>();

  // ---------- autentikasi ----------

  Future<UserInfo> login(String username, String password, String deviceName) async {
    final d = _map(await _request('POST', '/v1/auth/login',
        body: {'username': username, 'password': password, 'device_name': deviceName}, auth: false));
    final t = AuthTokens.fromJson(d);
    await _saveTokens(t.access, t.refresh);
    return t.user;
  }

  Future<void> logout() async {
    final rt = _refresh;
    try {
      if (rt != null) await _request('POST', '/v1/auth/logout', body: {'refresh_token': rt}, auth: false);
    } on ApiException {
      // tetap keluar secara lokal walau server tidak terjangkau
    }
    await clearSession();
  }

  Future<UserInfo> me() async => UserInfo.fromJson(_map(await _request('GET', '/v1/me')));

  /// Mengganti password. Server mencabut semua sesi lain dan mengembalikan token baru untuk perangkat ini.
  Future<void> changePassword(String current, String password, String deviceName) async {
    final d = _map(await _request('POST', '/v1/me/password',
        body: {'current': current, 'password': password, 'device_name': deviceName}));
    final t = AuthTokens.fromJson(d);
    await _saveTokens(t.access, t.refresh);
  }

  Future<List<SessionInfo>> sessions() async {
    final d = _map(await _request('GET', '/v1/me/sessions'));
    return (d['items'] as List).map((e) => SessionInfo.fromJson((e as Map).cast<String, dynamic>())).toList();
  }

  Future<void> revokeSession(String id) => _request('DELETE', '/v1/me/sessions/$id');

  // ---------- kamera ----------

  Future<List<Camera>> cameras() async {
    final d = _map(await _request('GET', '/v1/cameras'));
    return (d['items'] as List).map((e) => Camera.fromJson((e as Map).cast<String, dynamic>())).toList();
  }

  Future<Camera> addCamera(String name, String rtspUrl) async => Camera.fromJson(
      _map(await _request('POST', '/v1/cameras', body: {'name': name, 'rtsp_url': rtspUrl, 'enabled': true})));

  Future<void> deleteCamera(int id) => _request('DELETE', '/v1/cameras/$id');
  Future<void> setCameraRecording(int id, bool on) => _request('POST', '/v1/cameras/$id/${on ? 'start' : 'stop'}');

  /// Server bisa mengembalikan host berbeda (mis. PUBLIC_URL salah). Selalu pakai host yang dipakai aplikasi.
  String _rebase(String url) {
    final i = url.indexOf('/s/');
    return i < 0 ? url : '$_baseUrl${url.substring(i)}';
  }

  Future<StreamUrl> cameraLive(int id) async {
    final d = _map(await _request('GET', '/v1/cameras/$id/live'));
    return StreamUrl(url: _rebase(d['url'] as String), expiresAt: (d['expires_at'] as num).toInt());
  }

  // ---------- rekaman ----------

  Future<RecordingPage> recordings({
    String? location,
    int? cameraId,
    int? from,
    int? to,
    int limit = 100,
    int offset = 0,
  }) async {
    final d = _map(await _request('GET', '/v1/recordings', query: {
      'limit': limit,
      'offset': offset,
      'location': ?location,
      'camera_id': ?cameraId,
      'from': ?from,
      'to': ?to,
    }));
    return RecordingPage.fromJson(d);
  }

  Future<StreamUrl> recordingStream(int id) async {
    final d = _map(await _request('GET', '/v1/recordings/$id/stream'));
    return StreamUrl(
      url: _rebase(d['url'] as String),
      downloadUrl: _rebase(d['download_url'] as String),
      expiresAt: (d['expires_at'] as num).toInt(),
    );
  }

  Future<void> syncDrive() => _request('POST', '/v1/recordings/sync');

  // ---------- pembaruan aplikasi ----------

  /// Rilis terbaru di server untuk [platform] ('ios' | 'android'); null bila belum ada.
  Future<AppRelease?> latestRelease(String platform) async {
    try {
      return AppRelease.fromJson(_map(await _request('GET', '/v1/app/latest', query: {'platform': platform}, auth: false)));
    } on ApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  // ---------- monitoring & pengguna ----------

  Future<Map<String, dynamic>> status() async => _map(await _request('GET', '/v1/status'));

  Future<List<AppUser>> users() async {
    final d = _map(await _request('GET', '/v1/users'));
    return (d['items'] as List).map((e) => AppUser.fromJson((e as Map).cast<String, dynamic>())).toList();
  }

  Future<void> addUser(String username, String password, String role) =>
      _request('POST', '/v1/users', body: {'username': username, 'password': password, 'role': role});

  Future<void> updateUser(String username, {String? role, String? password}) => _request(
      'PUT', '/v1/users/${Uri.encodeComponent(username)}',
      body: {'role': ?role, 'password': ?password});

  Future<void> deleteUser(String username) => _request('DELETE', '/v1/users/${Uri.encodeComponent(username)}');
}
