import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/format.dart';
import '../state/app_state.dart';
import 'widgets.dart';

/// Monitoring Google Drive, antrean upload, dan penyimpanan lokal (admin). Diperbarui tiap 10 detik.
class MonitorPage extends StatefulWidget {
  const MonitorPage({super.key});
  @override
  State<MonitorPage> createState() => _MonitorPageState();
}

class _Alert {
  const _Alert(this.tone, this.text);
  final Tone tone;
  final String text;
}

class _MonitorPageState extends State<MonitorPage> {
  late final ApiClient _api = context.read<AppState>().api;
  Map<String, dynamic>? _d;
  Map<int, String> _names = {};
  Object? _error;
  Timer? _timer;
  DateTime? _at;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final (status, cams) = await (_api.status(), _api.cameras()).wait;
      if (!mounted) return;
      setState(() {
        _d = status;
        _names = {for (final c in cams) c.id: c.name};
        _error = null;
        _at = DateTime.now();
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _sync() async {
    try {
      await _api.syncDrive();
      if (mounted) showInfo(context, 'Sinkronisasi Drive dimulai');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  num _n(Map m, String k) => (m[k] as num?) ?? 0;

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return Scaffold(
      appBar: AppBar(title: const Text('Monitoring'), actions: [
        IconButton(tooltip: 'Sinkron Drive', icon: const Icon(Icons.sync), onPressed: _sync),
        IconButton(tooltip: 'Segarkan', icon: const Icon(Icons.refresh), onPressed: _load),
      ]),
      body: d == null
          ? (_error != null ? ErrorState(error: _error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(onRefresh: _load, child: _content(d)),
    );
  }

  Widget _content(Map<String, dynamic> d) {
    final now = (d['now'] as num).toInt();
    final cfg = (d['config'] as Map).cast<String, dynamic>();
    final dr = (d['drive'] as Map).cast<String, dynamic>();
    final q = (d['queue'] as Map).cast<String, dynamic>();
    final lo = (d['local'] as Map).cast<String, dynamic>();
    final cams = (d['cameras'] as List).map((e) => (e as Map).cast<String, dynamic>()).toList();
    final acc = (dr['account'] as Map?)?.cast<String, dynamic>();
    final enabled = cfg['enabled'] == true;
    final alerts = <_Alert>[];
    final scheme = Theme.of(context).colorScheme;

    // ----- Drive -----
    Widget quota;
    final driveBytes = _n(dr, 'bytes');
    final retDays = _n(cfg, 'drive_retention_days');
    if (!enabled) {
      quota = const Text('Upload ke Google Drive belum diaktifkan di server.');
      alerts.add(const _Alert(Tone.warn, 'Upload Google Drive tidak aktif. Rekaman hanya tersimpan lokal.'));
    } else if (acc != null && _n(acc, 'total') > 0) {
      final total = _n(acc, 'total'), used = _n(acc, 'used');
      final nvr = driveBytes < used ? driveBytes : used;
      final pct = used / total * 100;
      quota = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Terpakai ${formatBytes(used)} dari ${formatBytes(total)} (${pct.toStringAsFixed(1)}%), sisa ${formatBytes(acc['free'] ?? total - used)}'),
        const SizedBox(height: 8),
        SegmentBar(parts: [(nvr / total, scheme.primary), ((used - nvr) / total, scheme.outline.withValues(alpha: 0.5))]),
        const SizedBox(height: 6),
        Wrap(spacing: 14, children: [LegendDot(scheme.primary, 'Rekaman NVR ${formatBytes(driveBytes)}'), LegendDot(scheme.outline, 'Lainnya ${formatBytes(used - nvr)}')]),
      ]);
      if (pct >= 95) {
        alerts.add(_Alert(Tone.bad, 'Kuota Google Drive hampir penuh (${pct.toStringAsFixed(0)}%).'));
      } else if (pct >= 85) {
        alerts.add(_Alert(Tone.warn, 'Kuota Google Drive terpakai ${pct.toStringAsFixed(0)}%.'));
      }
    } else if ((dr['account_error'] as String?)?.isNotEmpty == true) {
      quota = Text('Kuota akun tidak bisa dibaca: ${dr['account_error']}');
    } else {
      quota = const Text('Memuat kuota akun... (muncul dalam beberapa detik)');
    }

    final perDay = _n(dr, 'growth_bytes_per_day');
    final free = acc != null ? ((acc['free'] as num?) ?? (_n(acc, 'total') - _n(acc, 'used'))) : 0;
    var forecast = '-';
    if (retDays > 0) {
      forecast = 'stabil ~${formatBytes(perDay * retDays)}';
    } else if (perDay > 0 && free > 0) {
      final days = free / perDay;
      forecast = days > 365 ? '> 1 tahun' : '${days.round()} hari lagi';
      if (days < 14) alerts.add(_Alert(Tone.warn, 'Dengan laju sekarang, Google Drive penuh sekitar ${days.round()} hari lagi (retensi Drive belum diatur).'));
    }

    // ----- Antrean -----
    final qFiles = _n(q, 'files').toInt();
    final speed = _n(q, 'speed_bytes_per_sec').toDouble();
    final eta = _n(q, 'eta_seconds').toDouble();
    final lastErr = q['last_error'] as String? ?? '';
    final lastErrAt = _n(q, 'last_error_at').toInt();
    final oldest = _n(q, 'oldest_start').toInt();
    if (enabled) {
      if (lastErr.isNotEmpty && now - lastErrAt < 900 && qFiles > 0) alerts.add(const _Alert(Tone.bad, 'Upload ke Google Drive gagal baru-baru ini. Lihat detail error di bawah.'));
      if (qFiles > 0 && now - oldest > 6 * 3600) alerts.add(_Alert(Tone.warn, 'Ada rekaman menunggu upload lebih dari ${formatDuration(now - oldest)}.'));
      if (eta < 0) alerts.add(const _Alert(Tone.warn, 'Kecepatan upload lebih kecil dari laju rekaman, antrean tidak akan habis.'));
    }
    final current = q['current'] as String? ?? '';

    // ----- Lokal -----
    final dTotal = _n(lo, 'disk_total'), dFree = _n(lo, 'disk_free');
    final lBytes = _n(lo, 'bytes');
    Widget disk;
    if ((lo['disk_error'] as String?)?.isNotEmpty == true) {
      disk = Text('Disk tidak terbaca: ${lo['disk_error']}');
      alerts.add(_Alert(Tone.bad, 'Folder data tidak bisa diakses: ${lo['disk_error']}'));
    } else if (dTotal > 0) {
      final usedD = dTotal - dFree;
      final freePct = dFree / dTotal * 100;
      disk = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Terpakai ${formatBytes(usedD)} dari ${formatBytes(dTotal)} (${(usedD / dTotal * 100).toStringAsFixed(1)}%), sisa ${formatBytes(dFree)}'),
        const SizedBox(height: 8),
        SegmentBar(parts: [((lBytes < usedD ? lBytes : usedD) / dTotal, scheme.primary), ((usedD - lBytes).clamp(0, double.infinity) / dTotal, scheme.outline.withValues(alpha: 0.5))]),
        const SizedBox(height: 6),
        Wrap(spacing: 14, children: [LegendDot(scheme.primary, 'Rekaman ${formatBytes(lBytes)}'), LegendDot(scheme.outline, 'Lainnya')]),
      ]);
      if (freePct < 5) {
        alerts.add(_Alert(Tone.bad, 'Disk lokal hampir penuh, sisa ${freePct.toStringAsFixed(1)}%.'));
      } else if (freePct < 15) {
        alerts.add(_Alert(Tone.warn, 'Sisa disk lokal ${freePct.toStringAsFixed(1)}%.'));
      }
      if (_n(q, 'bytes') > dFree) alerts.add(const _Alert(Tone.bad, 'Antrean upload lebih besar dari sisa disk lokal.'));
    } else {
      disk = const Text('Memuat...');
    }

    final level = alerts.any((a) => a.tone == Tone.bad) ? Tone.bad : (alerts.isNotEmpty ? Tone.warn : Tone.ok);
    final bufH = _n(cfg, 'buffer_hours').toInt();
    final maxGb = _n(cfg, 'max_local_gb');

    return ListView(padding: const EdgeInsets.all(12), children: [
      Row(children: [
        Badge2(level == Tone.ok ? 'Semua normal' : (level == Tone.warn ? 'Perlu perhatian' : 'Bermasalah'), level),
        const Spacer(),
        if (_at != null) Text('Diperbarui ${two(_at!.hour)}:${two(_at!.minute)}:${two(_at!.second)}', style: TextStyle(color: scheme.outline, fontSize: 12)),
      ]),
      const SizedBox(height: 10),
      for (final a in alerts) _AlertBox(a),
      _Section(
        title: 'Google Drive',
        icon: Icons.cloud_outlined,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          quota,
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            StatBox(label: 'File di Drive', value: _n(dr, 'files').toInt().toString(), sub: formatBytes(driveBytes)),
            StatBox(label: 'Rentang rekaman', value: _n(dr, 'files') > 0 ? '${formatDate(DateTime.fromMillisecondsSinceEpoch(_n(dr, 'oldest').toInt() * 1000))} - ${formatDate(DateTime.fromMillisecondsSinceEpoch(_n(dr, 'newest').toInt() * 1000))}' : '-'),
            StatBox(label: 'Pertumbuhan', value: '${formatBytes(perDay)}/hari', sub: '24 jam: ${formatBytes(_n(dr, 'growth_bytes_24h'))}'),
            StatBox(label: 'Perkiraan penuh', value: forecast, sub: retDays > 0 ? 'retensi ${retDays.toInt()} hari' : 'retensi Drive: tidak dihapus'),
          ]),
        ]),
      ),
      const SizedBox(height: 12),
      _Section(
        title: 'Antrean upload',
        icon: Icons.upload_outlined,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            StatBox(label: 'Antre', value: '$qFiles file', sub: formatBytes(_n(q, 'bytes'))),
            StatBox(label: 'Tertua menunggu', value: qFiles > 0 ? formatDuration(now - oldest) : '-'),
            StatBox(label: 'Kecepatan upload', value: speed > 0 ? formatMbps(speed) : '-', sub: speed > 0 ? '${(speed / 1048576).toStringAsFixed(2)} MB/detik' : 'belum ada data'),
            StatBox(label: 'Perkiraan selesai', value: qFiles > 0 ? (eta != 0 ? formatDuration(eta) : '-') : 'kosong'),
            StatBox(label: 'Berhasil / gagal', value: '${_n(q, 'ok').toInt()} / ${_n(q, 'fail').toInt()}', sub: 'sejak recorder start'),
            StatBox(label: 'Upload terakhir', value: formatAgo(_n(q, 'last_ok').toInt(), now)),
          ]),
          const SizedBox(height: 10),
          Text(current.isNotEmpty ? 'Sedang mengunggah $current (${formatBytes(_n(q, 'current_size'))}), sudah ${formatDuration(_n(q, 'current_seconds'))}' : (qFiles > 0 ? 'Menunggu siklus berikutnya (tiap 30 detik).' : 'Tidak ada yang menunggu.'), style: TextStyle(color: scheme.outline)),
          if (lastErr.isNotEmpty) ...[
            const SizedBox(height: 8),
            _AlertBox(_Alert(now - lastErrAt < 900 ? Tone.bad : Tone.warn, 'Error upload terakhir (${formatAgo(lastErrAt, now)}): $lastErr')),
          ],
        ]),
      ),
      const SizedBox(height: 12),
      _Section(
        title: 'Penyimpanan lokal',
        icon: Icons.storage_outlined,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          disk,
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            StatBox(label: 'Rekaman lokal', value: '${_n(lo, 'files').toInt()} file', sub: formatBytes(lBytes)),
            StatBox(label: 'Buffer', value: bufH >= 48 ? '${(bufH / 24).round()} hari' : '$bufH jam', sub: 'salinan lokal setelah terunggah'),
            StatBox(label: 'Batas buffer', value: maxGb > 0 ? '${maxGb.toStringAsFixed(maxGb % 1 == 0 ? 0 : 1)} GB' : 'tanpa batas'),
          ]),
        ]),
      ),
      const SizedBox(height: 12),
      _Section(
        title: 'Per kamera',
        icon: Icons.videocam_outlined,
        child: cams.isEmpty
            ? const Text('Belum ada rekaman.')
            : Column(children: [
                for (final c in cams)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(_names[(c['camera_id'] as num).toInt()] ?? 'Kamera #${c['camera_id']} (lama)', style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text('Drive: ${_n(c, 'drive_files').toInt()} file, ${formatBytes(_n(c, 'drive_bytes'))}', style: TextStyle(color: scheme.outline, fontSize: 13)),
                          Text('Lokal: ${_n(c, 'local_files').toInt()} file, ${formatBytes(_n(c, 'local_bytes'))}', style: TextStyle(color: scheme.outline, fontSize: 13)),
                        ]),
                      ),
                      _n(c, 'pending_files') > 0 ? Badge2('${_n(c, 'pending_files').toInt()} antre, ${formatBytes(_n(c, 'pending_bytes'))}', Tone.warn) : const Badge2('antrean kosong', Tone.ok),
                    ]),
                  ),
              ]),
      ),
      const SizedBox(height: 24),
    ]);
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.icon, required this.child});
  final String title;
  final IconData icon;
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary), const SizedBox(width: 8), Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))]),
            const SizedBox(height: 12),
            child,
          ]),
        ),
      );
}

class _AlertBox extends StatelessWidget {
  const _AlertBox(this.a);
  final _Alert a;
  @override
  Widget build(BuildContext context) {
    final c = toneColor(context, a.tone);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
      child: Text(a.text, style: TextStyle(color: c, fontSize: 13.5)),
    );
  }
}
