import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../core/models.dart';

/// Status aplikasi: sesi login, tema, dan klien API.
class AppState extends ChangeNotifier {
  AppState({required this.api, required this.prefs}) {
    api.onSessionExpired = () {
      user = null;
      notice = 'Sesi berakhir, silakan login ulang.';
      notifyListeners();
    };
    final t = prefs.getString('theme');
    themeMode = ThemeMode.values.firstWhere((m) => m.name == t, orElse: () => ThemeMode.system);
  }

  final ApiClient api;
  final SharedPreferences prefs;

  UserInfo? user;
  ThemeMode themeMode = ThemeMode.system;
  bool booting = true;
  String? bootError; // jaringan bermasalah saat memulihkan sesi
  String? notice; // pesan untuk layar login

  bool get loggedIn => user != null;
  bool get isAdmin => user?.isAdmin ?? false;

  static String get deviceName {
    try {
      return 'Flutter ${Platform.operatingSystem}';
    } catch (_) {
      return 'Flutter';
    }
  }

  Future<void> boot() async {
    booting = true;
    bootError = null;
    notifyListeners();
    try {
      await api.init();
    } catch (_) {
      // Penyimpanan aman tidak terbaca: anggap belum login, pengguna bisa login ulang.
    }
    if (api.hasSession) {
      try {
        user = await api.me();
      } on ApiException catch (e) {
        if (e.isNetwork) {
          bootError = e.message; // sesi dipertahankan; pengguna bisa mencoba lagi
        } else {
          await api.clearSession();
        }
      }
    }
    booting = false;
    notifyListeners();
  }

  Future<void> login(String serverUrl, String username, String password) async {
    await api.setBaseUrl(serverUrl);
    user = await api.login(username, password, deviceName);
    notice = null;
    notifyListeners();
  }

  Future<void> logout() async {
    await api.logout();
    user = null;
    notice = null;
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode m) async {
    themeMode = m;
    await prefs.setString('theme', m.name);
    notifyListeners();
  }
}
