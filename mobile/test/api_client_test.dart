import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nvr_mobile/core/api_client.dart';

class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions) handler;
  final List<RequestOptions> log = [];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    log.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody jsonBody(int status, Object body) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

Map<String, dynamic> tokenJson(String a, String r) => {
      'token_type': 'Bearer',
      'access_token': a,
      'refresh_token': r,
      'user': {'username': 'admin', 'role': 'admin'},
    };

const unauthorized = {'error': 'belum login', 'code': 'unauthorized'};

Future<(ApiClient, FakeAdapter, MemoryTokenStorage)> makeClient(
  Future<ResponseBody> Function(RequestOptions) handler, {
  String access = 'A1',
  String refresh = 'R1',
  void Function()? onExpired,
}) async {
  final storage = MemoryTokenStorage()
    ..data['base_url'] = 'https://nvr.test'
    ..data['access_token'] = access
    ..data['refresh_token'] = refresh;
  final adapter = FakeAdapter(handler);
  final dio = Dio()..httpClientAdapter = adapter;
  final api = ApiClient(storage: storage, dio: dio, onSessionExpired: onExpired);
  await api.init();
  return (api, adapter, storage);
}

void main() {
  group('normalizeUrl', () {
    test('menambahkan https dan membuang garis miring akhir', () {
      expect(ApiClient.normalizeUrl('cctv.contoh.id/'), 'https://cctv.contoh.id');
      expect(ApiClient.normalizeUrl(' http://10.0.0.5:3000// '), 'http://10.0.0.5:3000');
    });
    test('menolak kosong', () {
      expect(() => ApiClient.normalizeUrl('  '), throwsA(isA<ApiException>()));
    });
  });

  test('login menyimpan token dan alamat server', () async {
    final storage = MemoryTokenStorage();
    final adapter = FakeAdapter((o) async {
      expect(o.path, '/v1/auth/login');
      expect(o.headers['Authorization'], isNull); // login tidak memakai Bearer
      expect(o.data['device_name'], 'HP Uji');
      return jsonBody(200, tokenJson('A1', 'R1'));
    });
    final api = ApiClient(storage: storage, dio: Dio()..httpClientAdapter = adapter);
    await api.setBaseUrl('nvr.test');
    final u = await api.login('admin', 'pw', 'HP Uji');
    expect(u.isAdmin, isTrue);
    expect(storage.data['access_token'], 'A1');
    expect(storage.data['refresh_token'], 'R1');
    expect(storage.data['base_url'], 'https://nvr.test');
    expect(api.hasSession, isTrue);
  });

  test('login salah menghasilkan pesan dari server', () async {
    final storage = MemoryTokenStorage();
    final adapter = FakeAdapter((_) async => jsonBody(401, {'error': 'username atau password salah', 'code': 'invalid_credentials'}));
    final api = ApiClient(storage: storage, dio: Dio()..httpClientAdapter = adapter);
    await api.setBaseUrl('https://nvr.test');
    expect(
      () => api.login('x', 'y', 'd'),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'invalid_credentials').having((e) => e.message, 'message', 'username atau password salah')),
    );
    expect(api.hasSession, isFalse);
  });

  test('401 -> refresh otomatis lalu request diulang dengan token baru', () async {
    final (api, adapter, storage) = await makeClient((o) async {
      if (o.path == '/v1/auth/refresh') {
        expect(o.data['refresh_token'], 'R1');
        return jsonBody(200, tokenJson('A2', 'R2'));
      }
      return o.headers['Authorization'] == 'Bearer A2' ? jsonBody(200, {'items': []}) : jsonBody(401, unauthorized);
    });
    final cams = await api.cameras();
    expect(cams, isEmpty);
    expect(storage.data['access_token'], 'A2');
    expect(storage.data['refresh_token'], 'R2'); // refresh token berputar, yang baru harus tersimpan
    expect(adapter.log.map((o) => o.path), ['/v1/cameras', '/v1/auth/refresh', '/v1/cameras']);
  });

  test('banyak request 401 bersamaan hanya memicu SATU refresh', () async {
    final gate = Completer<void>();
    var refreshes = 0;
    final (api, _, storage) = await makeClient((o) async {
      if (o.path == '/v1/auth/refresh') {
        refreshes++;
        await gate.future; // tahan sebentar agar request lain ikut menunggu
        return jsonBody(200, tokenJson('A2', 'R2'));
      }
      return o.headers['Authorization'] == 'Bearer A2' ? jsonBody(200, {'items': []}) : jsonBody(401, unauthorized);
    });
    final all = Future.wait([api.cameras(), api.cameras(), api.users(), api.sessions()]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    gate.complete();
    await all;
    expect(refreshes, 1);
    expect(storage.data['refresh_token'], 'R2');
  });

  test('refresh ditolak -> sesi dibersihkan dan onSessionExpired dipanggil', () async {
    var expired = 0;
    final (api, _, storage) = await makeClient((o) async {
      if (o.path == '/v1/auth/refresh') return jsonBody(401, {'error': 'refresh token tidak valid', 'code': 'invalid_refresh_token'});
      return jsonBody(401, unauthorized);
    }, onExpired: () => expired++);
    await expectLater(api.cameras(), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'session_expired')));
    expect(expired, 1);
    expect(storage.data.containsKey('refresh_token'), isFalse);
    expect(api.hasSession, isFalse);
  });

  test('jaringan putus saat refresh TIDAK mengeluarkan pengguna', () async {
    var expired = 0;
    final (api, _, storage) = await makeClient((o) async {
      if (o.path == '/v1/auth/refresh') throw DioException.connectionError(requestOptions: o, reason: 'offline');
      return jsonBody(401, unauthorized);
    }, onExpired: () => expired++);
    await expectLater(api.cameras(), throwsA(isA<ApiException>().having((e) => e.isNetwork, 'network', true)));
    expect(expired, 0);
    expect(storage.data['refresh_token'], 'R1'); // tetap tersimpan, bisa dicoba lagi nanti
  });

  test('403 tidak memicu refresh', () async {
    final (api, adapter, _) = await makeClient((o) async => jsonBody(403, {'error': 'hanya admin', 'code': 'forbidden'}));
    await expectLater(api.status(), throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)));
    expect(adapter.log.length, 1);
  });

  test('ganti password menyimpan token baru', () async {
    final (api, _, storage) = await makeClient((o) async {
      expect(o.path, '/v1/me/password');
      return jsonBody(200, tokenJson('A9', 'R9'));
    });
    await api.changePassword('lama', 'baru12345', 'HP');
    expect(storage.data['access_token'], 'A9');
    expect(storage.data['refresh_token'], 'R9');
  });

  test('URL stream dibuat ulang memakai host yang dipakai aplikasi', () async {
    final (api, _, _) = await makeClient((o) async => jsonBody(200, {
          'type': 'hls',
          'url': 'http://localhost:3000/s/TOKEN/live/cam3/index.m3u8',
          'path': '/s/TOKEN/live/cam3/index.m3u8',
          'expires_at': 1900000000,
        }));
    final s = await api.cameraLive(3);
    expect(s.url, 'https://nvr.test/s/TOKEN/live/cam3/index.m3u8');
  });

  test('daftar rekaman: parameter query dan penguraian', () async {
    final (api, adapter, _) = await makeClient((o) async => jsonBody(200, {
          'total': 250,
          'limit': 100,
          'offset': 100,
          'items': [
            {'id': 7, 'camera_id': 3, 'camera_name': 'HIKVISION', 'start': 1765000000, 'size': 8400000, 'local': false, 'uploaded': true, 'location': 'drive'},
          ],
        }));
    final p = await api.recordings(location: 'drive', cameraId: 3, from: 10, offset: 100);
    expect(p.total, 250);
    expect(p.items.single.cameraLabel, 'HIKVISION');
    expect(p.items.single.locationLabel, 'Google Drive');
    final q = adapter.log.single.queryParameters;
    expect(q, {'limit': 100, 'offset': 100, 'location': 'drive', 'camera_id': 3, 'from': 10});
  });

  test('tanpa alamat server -> error jelas', () async {
    final api = ApiClient(storage: MemoryTokenStorage(), dio: Dio());
    await api.init();
    expect(() => api.cameras(), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'no_server')));
  });
}
