import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_update.dart';

import '../state/app_state.dart';
import 'account_page.dart';
import 'live_page.dart';
import 'manage_page.dart';
import 'monitor_page.dart';
import 'recordings_page.dart';

class _Dest {
  const _Dest(this.label, this.icon, this.selected, this.builder);
  final String label;
  final IconData icon;
  final IconData selected;
  final Widget Function() builder;
}

/// Kerangka utama: navigasi bawah (HP) atau rail samping (layar lebar).
/// Hanya halaman aktif yang dibangun, jadi pemutar live berhenti saat pindah tab.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  List<_Dest> _destinations(bool admin) => [
        _Dest('Live', Icons.live_tv_outlined, Icons.live_tv, () => const LivePage()),
        _Dest('Rekaman', Icons.video_library_outlined, Icons.video_library, () => const RecordingsPage()),
        if (admin) _Dest('Monitor', Icons.monitor_heart_outlined, Icons.monitor_heart, () => const MonitorPage()),
        if (admin) _Dest('Kelola', Icons.tune_outlined, Icons.tune, () => const ManagePage()),
        _Dest('Akun', Icons.person_outline, Icons.person, () => const AccountPage()),
      ];

  @override
  Widget build(BuildContext context) {
    final admin = context.select<AppState, bool>((s) => s.isAdmin);
    final dests = _destinations(admin);
    final i = _index.clamp(0, dests.length - 1);
    final wide = MediaQuery.sizeOf(context).width >= 720;

    final body = KeyedSubtree(key: ValueKey(dests[i].label), child: dests[i].builder());
    final update = context.select<AppState, AppRelease?>((s) => s.update);
    final banner = update == null ? const SizedBox.shrink() : _UpdateBanner(release: update);

    if (wide) {
      return Scaffold(
        body: Row(children: [
          NavigationRail(
            selectedIndex: i,
            onDestinationSelected: (v) => setState(() => _index = v),
            labelType: NavigationRailLabelType.all,
            destinations: [for (final d in dests) NavigationRailDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selected), label: Text(d.label))],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: Column(children: [Expanded(child: body), banner])),
        ]),
      );
    }
    return Scaffold(
      body: body,
      bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        banner,
        NavigationBar(
          selectedIndex: i,
          onDestinationSelected: (v) => setState(() => _index = v),
          destinations: [for (final d in dests) NavigationDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selected), label: d.label)],
        ),
      ]),
    );
  }
}

/// Pita pemberitahuan versi baru. iOS: buka SideStore (sumber update ada di server ini); Android: unduh APK.
class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({required this.release});
  final AppRelease release;

  Future<void> _update(BuildContext context) async {
    final isIos = release.platform == 'ios';
    final targets = isIos
        ? [
            if (release.sourceUrl != null) Uri.parse('sidestore://source?url=${Uri.encodeComponent(release.sourceUrl!)}'),
            Uri.parse(release.pageUrl),
          ]
        : [Uri.parse(release.downloadUrl)];
    for (final u in targets) {
      try {
        if (await launchUrl(u, mode: LaunchMode.externalApplication)) return;
      } catch (_) {
        // coba tujuan berikutnya
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Material(
      color: s.primaryContainer,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(children: [
            Icon(Icons.system_update, color: s.onPrimaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text('Versi ${release.version} tersedia', style: TextStyle(fontWeight: FontWeight.w700, color: s.onPrimaryContainer)),
                Text(release.platform == 'ios' ? 'Buka SideStore untuk memperbarui' : 'Unduh dan pasang pembaruan', style: TextStyle(fontSize: 12, color: s.onPrimaryContainer.withValues(alpha: 0.8))),
              ]),
            ),
            TextButton(onPressed: () => context.read<AppState>().dismissUpdate(), child: const Text('Nanti')),
            FilledButton(onPressed: () => _update(context), child: const Text('Perbarui')),
          ]),
        ),
      ),
    );
  }
}
