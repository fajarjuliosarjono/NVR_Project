import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nvr_mobile/core/api_client.dart';
import 'package:nvr_mobile/main.dart';
import 'package:nvr_mobile/state/app_state.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.onFetch);
  final ResponseBody Function(RequestOptions) onFetch;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async => onFetch(o);
  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

Future<AppState> _state(ResponseBody Function(RequestOptions) onFetch) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final api = ApiClient(storage: MemoryTokenStorage(), dio: Dio()..httpClientAdapter = _Adapter(onFetch));
  return AppState(api: api, prefs: prefs);
}

class _BrokenStorage extends MemoryTokenStorage {
  @override
  Future<void> write(String key, String value) => throw PlatformException(code: 'keychain', message: 'gagal menulis keychain (-34018)');
}

Widget _app(AppState s) => ChangeNotifierProvider.value(value: s, child: const NvrApp());

void main() {
  testWidgets('tanpa sesi tampil halaman login dan validasi form', (tester) async {
    final s = await _state((_) => _json(500, {}));
    await s.boot();
    await tester.pumpWidget(_app(s));
    await tester.pumpAndSettle();

    expect(find.text('Masuk'), findsOneWidget);
    expect(find.text('Alamat server'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Masuk'));
    await tester.pump();
    expect(find.text('Isi alamat server'), findsOneWidget);
    expect(find.text('Isi username'), findsOneWidget);
    expect(find.text('Isi password'), findsOneWidget);
  });

  testWidgets('login salah menampilkan pesan error dari server', (tester) async {
    final s = await _state((_) => _json(401, {'error': 'username atau password salah', 'code': 'invalid_credentials'}));
    await s.boot();
    await tester.pumpWidget(_app(s));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'nvr.test');
    await tester.enterText(fields.at(1), 'admin');
    await tester.enterText(fields.at(2), 'salah');
    await tester.tap(find.widgetWithText(FilledButton, 'Masuk'));
    await tester.pumpAndSettle();

    expect(find.text('username atau password salah'), findsOneWidget);
    expect(s.loggedIn, isFalse);
  });

  testWidgets('peringatan muncul untuk alamat http', (tester) async {
    final s = await _state((_) => _json(500, {}));
    await s.boot();
    await tester.pumpWidget(_app(s));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'http://192.168.1.5:3000');
    await tester.pump();
    expect(find.textContaining('HTTP tidak terenkripsi'), findsOneWidget);
  });

  testWidgets('login berhasil membuka beranda dengan menu sesuai role', (tester) async {
    for (final role in ['admin', 'viewer']) {
      final s = await _state((o) {
        if (o.path == '/v1/auth/login') {
          return _json(200, {
            'access_token': 'A',
            'refresh_token': 'R',
            'user': {'username': 'budi', 'role': role},
          });
        }
        if (o.path == '/v1/cameras') return _json(200, {'items': []});
        return _json(404, {'error': 'x', 'code': 'not_found'});
      });
      await s.boot();
      await tester.pumpWidget(_app(s));
      await tester.pumpAndSettle();

      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'nvr.test');
      await tester.enterText(fields.at(1), 'budi');
      await tester.enterText(fields.at(2), 'rahasia123');
      await tester.tap(find.widgetWithText(FilledButton, 'Masuk'));
      await tester.pumpAndSettle();

      expect(s.loggedIn, isTrue, reason: role);
      expect(find.text('Live'), findsWidgets);
      expect(find.text('Rekaman'), findsOneWidget);
      expect(find.text('Akun'), findsOneWidget);
      // Monitor dan Kelola hanya untuk admin.
      expect(find.text('Monitor'), role == 'admin' ? findsOneWidget : findsNothing);
      expect(find.text('Kelola'), role == 'admin' ? findsOneWidget : findsNothing);
      expect(find.text('Belum ada kamera.\nAdmin dapat menambahkannya di menu Kelola.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('kegagalan penyimpanan token tampil sebagai pesan, bukan diam', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = ApiClient(storage: _BrokenStorage(), dio: Dio()..httpClientAdapter = _Adapter((_) => _json(500, {})));
    final s = AppState(api: api, prefs: prefs);
    await s.boot();
    await tester.pumpWidget(_app(s));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'nvr.test');
    await tester.enterText(fields.at(1), 'admin');
    await tester.enterText(fields.at(2), 'pw');
    await tester.tap(find.widgetWithText(FilledButton, 'Masuk'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Gagal masuk'), findsOneWidget);
    expect(find.textContaining('-34018'), findsOneWidget);
    expect(s.loggedIn, isFalse);
  });
}
