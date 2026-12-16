// Uji integrasi terhadap server NVR sungguhan. Dilewati bila NVR_URL tidak diset.
//   NVR_URL=http://localhost:3999 NVR_USER=admin NVR_PASS=rahasia123 flutter test test/integration_test.dart
@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nvr_mobile/core/api_client.dart';

void main() {
  final url = Platform.environment['NVR_URL'];
  final user = Platform.environment['NVR_USER'] ?? 'admin';
  final pass = Platform.environment['NVR_PASS'] ?? '';
  final skip = url == null ? 'NVR_URL tidak diset' : null;

  group('server nyata', skip: skip, () {
    late ApiClient api;
    late MemoryTokenStorage storage;
    var expired = 0;

    setUpAll(() async {
      storage = MemoryTokenStorage();
      api = ApiClient(storage: storage, onSessionExpired: () => expired++);
      await api.setBaseUrl(url!);
    });

    test('login + me', () async {
      final u = await api.login(user, pass, 'Flutter test');
      expect(u.isAdmin, isTrue);
      expect((await api.me()).username, user);
    });

    test('token akses rusak -> refresh otomatis di server nyata (refresh token berputar)', () async {
      final oldRefresh = storage.data['refresh_token'];
      storage.data['access_token'] = 'x.y.z';
      await api.init(); // muat token rusak
      final cams = await api.cameras(); // 401 -> refresh -> ulang
      expect(cams, isA<List>());
      expect(storage.data['refresh_token'], isNot(oldRefresh));
      expect(expired, 0);
    });

    test('kamera + live HLS bisa diputar (playlist & segmen)', () async {
      final cam = await api.addCamera('Kamera Uji', 'rtsp://127.0.0.1:8554/test');
      await Future<void>.delayed(const Duration(seconds: 3));
      final s = await api.cameraLive(cam.id);
      final dio = Dio();
      final r = await dio.get<String>(s.url, options: Options(validateStatus: (_) => true));
      expect(r.statusCode, 200, reason: r.data);
      expect(r.data, contains('#EXTM3U'));
      final base = s.url.substring(0, s.url.lastIndexOf('/') + 1);
      final variant = r.data!.split('\n').firstWhere((l) => l.isNotEmpty && !l.startsWith('#'));
      final v = await dio.get<String>(base + variant);
      final seg = v.data!.split('\n').lastWhere((l) => l.isNotEmpty && !l.startsWith('#'));
      final bytes = await dio.get<Uint8List>(base + seg, options: Options(responseType: ResponseType.bytes));
      expect(bytes.statusCode, 200);
      expect(bytes.data!.length, greaterThan(1000));
      await api.deleteCamera(cam.id);
    });

    test('rekaman: paginasi + stream bisa di-seek (Range)', () async {
      final p1 = await api.recordings(limit: 2, offset: 0);
      expect(p1.items.length, 2);
      expect(p1.total, greaterThanOrEqualTo(3));
      final p2 = await api.recordings(limit: 2, offset: 2);
      expect(p2.items.first.id, isNot(p1.items.first.id));

      final s = await api.recordingStream(p1.items.first.id);
      final r = await Dio().get<Uint8List>(s.url,
          options: Options(responseType: ResponseType.bytes, headers: {'Range': 'bytes=0-99'}, validateStatus: (_) => true));
      expect(r.statusCode, 206);
      expect(r.data!.length, 100);
      final d = await Dio().get<Uint8List>(s.downloadUrl!,
          options: Options(responseType: ResponseType.bytes, headers: {'Range': 'bytes=0-9'}, validateStatus: (_) => true));
      expect(d.headers.value('content-disposition'), contains('attachment'));
    });

    test('monitoring + kelola pengguna (admin)', () async {
      final st = await api.status();
      expect(st['queue'], isA<Map>());
      expect(st['local'], isA<Map>());

      await api.addUser('uji_flutter', 'rahasia-uji-1', 'viewer');
      expect((await api.users()).any((u) => u.username == 'uji_flutter' && !u.isAdmin), isTrue);
      await api.updateUser('uji_flutter', role: 'admin');
      expect((await api.users()).firstWhere((u) => u.username == 'uji_flutter').isAdmin, isTrue);

      // Viewer tidak boleh mengubah apa pun.
      final viewer = ApiClient(storage: MemoryTokenStorage());
      await viewer.setBaseUrl(url!);
      await api.updateUser('uji_flutter', role: 'viewer');
      await viewer.login('uji_flutter', 'rahasia-uji-1', 'viewer test');
      await expectLater(viewer.addCamera('x', 'rtsp://a/b'), throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)));
      await expectLater(viewer.status(), throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)));
      expect((await viewer.cameras()), isA<List>());

      await api.deleteUser('uji_flutter');
      await expectLater(viewer.cameras(), throwsA(isA<ApiException>())); // akun terhapus -> sesi batal
    });

    test('ganti password lalu login ulang, lalu logout mencabut sesi', () async {
      final tmp = ApiClient(storage: MemoryTokenStorage());
      await tmp.setBaseUrl(url!);
      await api.addUser('uji_pw', 'password-lama-1', 'viewer');
      await tmp.login('uji_pw', 'password-lama-1', 'HP A');
      await tmp.changePassword('password-lama-1', 'password-baru-2', 'HP A');
      expect((await tmp.me()).username, 'uji_pw'); // token baru dari changePassword berlaku
      expect((await tmp.sessions()).length, 1); // sesi lain dicabut

      final again = ApiClient(storage: MemoryTokenStorage());
      await again.setBaseUrl(url);
      await expectLater(again.login('uji_pw', 'password-lama-1', 'x'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'invalid_credentials')));
      await again.login('uji_pw', 'password-baru-2', 'x');

      await tmp.logout();
      expect(tmp.hasSession, isFalse);
      await api.deleteUser('uji_pw');
    });

    test('logout membersihkan sesi', () async {
      await api.logout();
      expect(api.hasSession, isFalse);
      expect(storage.data.containsKey('refresh_token'), isFalse);
    });
  });
}
