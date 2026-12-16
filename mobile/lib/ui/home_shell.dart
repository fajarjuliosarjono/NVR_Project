import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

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
          Expanded(child: body),
        ]),
      );
    }
    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: i,
        onDestinationSelected: (v) => setState(() => _index = v),
        destinations: [for (final d in dests) NavigationDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selected), label: d.label)],
      ),
    );
  }
}
