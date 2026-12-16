import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nvr_mobile/core/api_client.dart';
import 'package:nvr_mobile/core/app_update.dart';

AppRelease rel(String v, String b) => AppRelease(platform: 'ios', version: v, build: b, notes: '', downloadUrl: 'https://x/a.ipa', pageUrl: 'https://x/app/');

class _A implements HttpClientAdapter {
  _A(this.h);
  final ResponseBody Function(RequestOptions) h;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async => h(o);
  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int st, Object b) => ResponseBody.fromString(jsonEncode(b), st, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

void main() {
  test('compareVersions membandingkan numerik per segmen', () {
    expect(compareVersions('1.2.10', '1.2.9'), greaterThan(0));
    expect(compareVersions('1.0.0', '1.0'), 0);
    expect(compareVersions('2.0.0', '10.0.0'), lessThan(0));
  });

  test('isNewerThan: versi dulu, lalu nomor build', () {
    expect(rel('1.0.1', '2').isNewerThan('1.0.0', '9'), isTrue);
    expect(rel('1.0.0', '3').isNewerThan('1.0.0', '2'), isTrue);
    expect(rel('1.0.0', '2').isNewerThan('1.0.0', '2'), isFalse);
    expect(rel('1.0.0', '1').isNewerThan('1.0.1', '1'), isFalse);
  });

  test('latestRelease: 404 -> null, sukses -> objek (tanpa token)', () async {
    var code = 404;
    String? authHeader = 'belum';
    final dio = Dio()
      ..httpClientAdapter = _A((o) {
        authHeader = o.headers['Authorization'] as String?;
        expect(o.queryParameters['platform'], 'ios');
        return code == 404
            ? _json(404, {'error': 'belum ada rilis', 'code': 'not_found'})
            : _json(200, {'platform': 'ios', 'version': '1.2.0', 'build': '5', 'notes': 'baru', 'download_url': 'https://x/NVR-1.2.0.ipa', 'page_url': 'https://x/app/', 'source_url': 'https://x/app/altstore.json'});
      });
    final storage = MemoryTokenStorage();
    storage.data['base_url'] = 'https://nvr.test';
    storage.data['access_token'] = 'A';
    storage.data['refresh_token'] = 'R';
    final api = ApiClient(storage: storage, dio: dio);
    await api.init();
    expect(await api.latestRelease('ios'), isNull);
    code = 200;
    final r = (await api.latestRelease('ios'))!;
    expect(r.version, '1.2.0');
    expect(r.sourceUrl, 'https://x/app/altstore.json');
    expect(authHeader, isNull); // endpoint publik, tidak mengirim Bearer
  });
}
