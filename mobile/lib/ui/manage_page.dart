import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import 'widgets.dart';

/// Kelola kamera dan pengguna (khusus admin).
class ManagePage extends StatelessWidget {
  const ManagePage({super.key});

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Kelola'),
            bottom: const TabBar(tabs: [Tab(icon: Icon(Icons.videocam_outlined), text: 'Kamera'), Tab(icon: Icon(Icons.group_outlined), text: 'Pengguna')]),
          ),
          body: const TabBarView(children: [_CamerasTab(), _UsersTab()]),
        ),
      );
}

// ---------------------------------------------------------------- kamera

class _CamerasTab extends StatefulWidget {
  const _CamerasTab();
  @override
  State<_CamerasTab> createState() => _CamerasTabState();
}

class _CamerasTabState extends State<_CamerasTab> with AutomaticKeepAliveClientMixin {
  late final ApiClient _api = context.read<AppState>().api;
  late Future<List<Camera>> _f = _api.cameras();

  @override
  bool get wantKeepAlive => true;

  Future<void> _reload() async {
    final f = _api.cameras();
    setState(() => _f = f);
    await f.catchError((_) => <Camera>[]);
  }

  Future<void> _toggle(Camera c) async {
    try {
      await _api.setCameraRecording(c.id, !c.running);
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _delete(Camera c) async {
    if (!await confirm(context, 'Hapus kamera?', 'Kamera "${c.name}" dihapus. Rekaman lama tetap tersimpan.', action: 'Hapus', danger: true)) return;
    try {
      await _api.deleteCamera(c.id);
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _add() async {
    final name = TextEditingController();
    final url = TextEditingController();
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Tambah kamera'),
        content: Form(
          key: form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(controller: name, decoration: const InputDecoration(labelText: 'Nama'), validator: (v) => (v ?? '').trim().isEmpty ? 'Isi nama' : null),
            const SizedBox(height: 12),
            TextFormField(
              controller: url,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'URL RTSP', hintText: 'rtsp://user:pass@ip:554/stream'),
              validator: (v) => (v ?? '').trim().startsWith('rtsp') ? null : 'Harus diawali rtsp:// atau rtsps://',
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(onPressed: () => form.currentState!.validate() ? Navigator.pop(c, true) : null, child: const Text('Tambah')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api.addCamera(name.text.trim(), url.text.trim());
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Kamera')),
      body: FutureBuilder<List<Camera>>(
        future: _f,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snap.hasError) return ErrorState(error: snap.error!, onRetry: _reload);
          final cams = snap.data!;
          if (cams.isEmpty) return const EmptyState(icon: Icons.videocam_off_outlined, text: 'Belum ada kamera.');
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
              itemCount: cams.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final c = cams[i];
                return Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
                    title: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(c.rtspUrl, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Theme.of(context).colorScheme.outline, fontSize: 12)),
                        const SizedBox(height: 6),
                        c.running ? const Badge2('merekam', Tone.ok) : const Badge2('berhenti', Tone.bad),
                      ]),
                    ),
                    trailing: PopupMenuButton<String>(
                      onSelected: (v) => v == 'toggle' ? _toggle(c) : _delete(c),
                      itemBuilder: (_) => [
                        PopupMenuItem(value: 'toggle', child: ListTile(leading: Icon(c.running ? Icons.stop_circle_outlined : Icons.play_circle_outline), title: Text(c.running ? 'Hentikan rekaman' : 'Mulai rekam'), dense: true)),
                        const PopupMenuItem(value: 'del', child: ListTile(leading: Icon(Icons.delete_outline), title: Text('Hapus'), dense: true)),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

// -------------------------------------------------------------- pengguna

class _UsersTab extends StatefulWidget {
  const _UsersTab();
  @override
  State<_UsersTab> createState() => _UsersTabState();
}

class _UsersTabState extends State<_UsersTab> with AutomaticKeepAliveClientMixin {
  late final ApiClient _api = context.read<AppState>().api;
  late Future<List<AppUser>> _f = _api.users();

  @override
  bool get wantKeepAlive => true;

  Future<void> _reload() async {
    final f = _api.users();
    setState(() => _f = f);
    await f.catchError((_) => <AppUser>[]);
  }

  Future<String?> _askPassword(String title) async {
    final pw = TextEditingController();
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Form(key: form, child: TextFormField(controller: pw, obscureText: true, decoration: const InputDecoration(labelText: 'Password baru (min. 8 karakter)'), validator: (v) => (v ?? '').length < 8 ? 'Minimal 8 karakter' : null)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(onPressed: () => form.currentState!.validate() ? Navigator.pop(c, true) : null, child: const Text('Simpan')),
        ],
      ),
    );
    return ok == true ? pw.text : null;
  }

  Future<void> _add() async {
    final name = TextEditingController();
    final pw = TextEditingController();
    String role = 'viewer';
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: const Text('Tambah pengguna'),
          content: Form(
            key: form,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(controller: name, autocorrect: false, decoration: const InputDecoration(labelText: 'Username'), validator: (v) => RegExp(r'^[a-zA-Z0-9._-]{3,32}$').hasMatch((v ?? '').trim()) ? null : '3-32 karakter: huruf, angka, . _ -'),
              const SizedBox(height: 12),
              TextFormField(controller: pw, obscureText: true, decoration: const InputDecoration(labelText: 'Password (min. 8 karakter)'), validator: (v) => (v ?? '').length < 8 ? 'Minimal 8 karakter' : null),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: role,
                decoration: const InputDecoration(labelText: 'Role'),
                items: const [DropdownMenuItem(value: 'viewer', child: Text('Read only')), DropdownMenuItem(value: 'admin', child: Text('Full akses'))],
                onChanged: (v) => setS(() => role = v ?? 'viewer'),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
            FilledButton(onPressed: () => form.currentState!.validate() ? Navigator.pop(c, true) : null, child: const Text('Tambah')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await _api.addUser(name.text.trim(), pw.text, role);
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _setRole(AppUser u, String role) async {
    try {
      await _api.updateUser(u.username, role: role);
    } catch (e) {
      if (mounted) showError(context, e);
    }
    await _reload();
  }

  Future<void> _reset(AppUser u) async {
    final pw = await _askPassword('Reset password ${u.username}');
    if (pw == null) return;
    try {
      await _api.updateUser(u.username, password: pw);
      if (mounted) showInfo(context, 'Password direset. ${u.username} harus login ulang di semua perangkat.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _delete(AppUser u) async {
    if (!await confirm(context, 'Hapus pengguna?', 'Akun "${u.username}" akan dihapus dan semua perangkatnya keluar.', action: 'Hapus', danger: true)) return;
    try {
      await _api.deleteUser(u.username);
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final me = context.read<AppState>().user?.username;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.person_add_alt_1), label: const Text('Pengguna')),
      body: FutureBuilder<List<AppUser>>(
        future: _f,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snap.hasError) return ErrorState(error: snap.error!, onRetry: _reload);
          final users = snap.data!;
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
              itemCount: users.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final u = users[i];
                final self = u.username == me;
                return Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
                    leading: CircleAvatar(child: Text(u.username[0].toUpperCase())),
                    title: Text(self ? '${u.username} (Anda)' : u.username, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Padding(padding: const EdgeInsets.only(top: 4), child: Align(alignment: Alignment.centerLeft, child: Badge2(u.isAdmin ? 'full akses' : 'read only', u.isAdmin ? Tone.primary : Tone.info))),
                    trailing: PopupMenuButton<String>(
                      onSelected: (v) {
                        switch (v) {
                          case 'role':
                            _setRole(u, u.isAdmin ? 'viewer' : 'admin');
                          case 'reset':
                            _reset(u);
                          case 'del':
                            _delete(u);
                        }
                      },
                      itemBuilder: (_) => [
                        if (!self) PopupMenuItem(value: 'role', child: ListTile(leading: const Icon(Icons.swap_horiz), title: Text(u.isAdmin ? 'Jadikan read only' : 'Jadikan full akses'), dense: true)),
                        const PopupMenuItem(value: 'reset', child: ListTile(leading: Icon(Icons.lock_reset), title: Text('Reset password'), dense: true)),
                        if (!self) const PopupMenuItem(value: 'del', child: ListTile(leading: Icon(Icons.delete_outline), title: Text('Hapus'), dense: true)),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
