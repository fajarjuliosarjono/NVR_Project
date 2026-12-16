import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import 'widgets.dart';

/// Akun: profil, tema, ganti password, daftar perangkat yang login, dan logout.
class AccountPage extends StatefulWidget {
  const AccountPage({super.key});
  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  late final ApiClient _api = context.read<AppState>().api;
  late Future<List<SessionInfo>> _sessions = _api.sessions();

  void _reloadSessions() => setState(() => _sessions = _api.sessions());

  Future<void> _changePassword() async {
    final cur = TextEditingController();
    final pw = TextEditingController();
    final again = TextEditingController();
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Ganti password'),
        content: Form(
          key: form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(controller: cur, obscureText: true, decoration: const InputDecoration(labelText: 'Password lama'), validator: (v) => (v ?? '').isEmpty ? 'Isi password lama' : null),
            const SizedBox(height: 12),
            TextFormField(controller: pw, obscureText: true, decoration: const InputDecoration(labelText: 'Password baru (min. 8 karakter)'), validator: (v) => (v ?? '').length < 8 ? 'Minimal 8 karakter' : null),
            const SizedBox(height: 12),
            TextFormField(controller: again, obscureText: true, decoration: const InputDecoration(labelText: 'Ulangi password baru'), validator: (v) => v != pw.text ? 'Tidak sama' : null),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(onPressed: () => form.currentState!.validate() ? Navigator.pop(c, true) : null, child: const Text('Simpan')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api.changePassword(cur.text, pw.text, AppState.deviceName);
      if (mounted) {
        showInfo(context, 'Password diganti. Perangkat lain harus login ulang.');
        _reloadSessions();
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _revoke(SessionInfo x) async {
    try {
      await _api.revokeSession(x.id);
      _reloadSessions();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _checkUpdate() async {
    final s = context.read<AppState>();
    await s.checkUpdate(force: true);
    if (!mounted) return;
    showInfo(context, s.update != null ? 'Versi ${s.update!.version} tersedia' : 'Aplikasi sudah versi terbaru');
  }

  Future<void> _logout() async {
    if (await confirm(context, 'Keluar?', 'Anda harus login lagi untuk membuka aplikasi.', action: 'Keluar')) {
      if (mounted) await context.read<AppState>().logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final user = s.user!;
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    return Scaffold(
      appBar: AppBar(title: const Text('Akun')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Card(
          child: ListTile(
            contentPadding: const EdgeInsets.all(16),
            leading: CircleAvatar(radius: 26, backgroundColor: scheme.primaryContainer, child: Text(user.username[0].toUpperCase(), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer))),
            title: Text(user.username, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
            subtitle: Padding(padding: const EdgeInsets.only(top: 6), child: Align(alignment: Alignment.centerLeft, child: Badge2(user.isAdmin ? 'Full akses' : 'Read only', user.isAdmin ? Tone.primary : Tone.info))),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Tema', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto), label: Text('Otomatis')),
                  ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode), label: Text('Terang')),
                  ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode), label: Text('Gelap')),
                ],
                selected: {s.themeMode},
                onSelectionChanged: (v) => s.setThemeMode(v.first),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(children: [
            ListTile(leading: const Icon(Icons.dns_outlined), title: const Text('Server'), subtitle: Text(_api.baseUrl ?? '-')),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Versi aplikasi'),
              subtitle: Text(s.appVersion.isEmpty ? '-' : s.appVersion),
              trailing: TextButton(onPressed: _checkUpdate, child: const Text('Cek pembaruan')),
            ),
            const Divider(height: 1),
            ListTile(leading: const Icon(Icons.lock_reset), title: const Text('Ganti password'), trailing: const Icon(Icons.chevron_right), onTap: _changePassword),
          ]),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 4), child: Text('Perangkat yang login', style: TextStyle(fontWeight: FontWeight.w700))),
              FutureBuilder<List<SessionInfo>>(
                future: _sessions,
                builder: (_, snap) {
                  if (snap.connectionState != ConnectionState.done) return const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator());
                  if (snap.hasError) return Padding(padding: const EdgeInsets.all(16), child: Text('${snap.error}'));
                  final items = snap.data!;
                  if (items.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('Tidak ada sesi.'));
                  return Column(children: [
                    for (final x in items)
                      ListTile(
                        leading: const Icon(Icons.smartphone),
                        title: Text(x.device.isEmpty ? 'Perangkat tanpa nama' : x.device),
                        subtitle: Text('Aktif ${formatAgo(x.lastUsed, now)}'),
                        trailing: IconButton(
                          tooltip: 'Keluarkan perangkat ini',
                          icon: const Icon(Icons.logout),
                          onPressed: () => _revoke(x),
                        ),
                      ),
                  ]);
                },
              ),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.tonalIcon(
          onPressed: _logout,
          style: FilledButton.styleFrom(foregroundColor: scheme.error, padding: const EdgeInsets.symmetric(vertical: 14)),
          icon: const Icon(Icons.logout),
          label: const Text('Keluar'),
        ),
        const SizedBox(height: 24),
      ]),
    );
  }
}
