import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api_client.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import 'player_page.dart';
import 'widgets.dart';

/// Daftar rekaman: sumber (server / Google Drive), kamera, rentang waktu, pencarian, dan paginasi bertahap.
class RecordingsPage extends StatefulWidget {
  const RecordingsPage({super.key});
  @override
  State<RecordingsPage> createState() => _RecordingsPageState();
}

class _RecordingsPageState extends State<RecordingsPage> {
  static const _pageSize = 100;

  late final ApiClient _api = context.read<AppState>().api;
  final _scroll = ScrollController();
  final _search = TextEditingController();

  String _location = 'local'; // 'local' | 'drive'
  int? _cameraId;
  int _hours = 24; // 0 = semua waktu
  DateTimeRange? _custom;
  String _query = '';

  List<Camera> _cameras = [];
  final List<Recording> _items = [];
  int _total = 0;
  bool _loading = false;
  Object? _error;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) _loadMore();
    });
    _api.cameras().then((c) {
      if (mounted) setState(() => _cameras = c);
    }).catchError((_) {});
    _reload();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  (int?, int?) _range() {
    if (_custom != null) {
      final from = DateTime(_custom!.start.year, _custom!.start.month, _custom!.start.day);
      final to = DateTime(_custom!.end.year, _custom!.end.month, _custom!.end.day, 23, 59, 59);
      return (from.millisecondsSinceEpoch ~/ 1000, to.millisecondsSinceEpoch ~/ 1000);
    }
    if (_hours == 0) return (null, null);
    return (DateTime.now().subtract(Duration(hours: _hours)).millisecondsSinceEpoch ~/ 1000, null);
  }

  Future<void> _reload() async {
    _gen++;
    setState(() {
      _items.clear();
      _total = 0;
      _error = null;
    });
    await _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || (_items.isNotEmpty && _items.length >= _total)) return;
    final gen = _gen;
    setState(() => _loading = true);
    try {
      final (from, to) = _range();
      final page = await _api.recordings(location: _location, cameraId: _cameraId, from: from, to: to, limit: _pageSize, offset: _items.length);
      if (!mounted || gen != _gen) return;
      setState(() {
        _total = page.total;
        _items.addAll(page.items);
        _error = null;
      });
    } catch (e) {
      if (mounted && gen == _gen) setState(() => _error = e);
    } finally {
      if (mounted && gen == _gen) setState(() => _loading = false);
    }
  }

  List<Recording> get _filtered {
    final words = _query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return _items;
    return _items.where((r) {
      final text = '${formatDateTime(r.time)} ${r.cameraLabel} ${r.locationLabel} ${formatBytes(r.size)}'.toLowerCase();
      return words.every(text.contains);
    }).toList();
  }

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      initialDateRange: _custom,
      locale: const Locale('id'),
    );
    if (r != null) {
      setState(() => _custom = r);
      _reload();
    }
  }

  Future<void> _download(Recording r) async {
    try {
      final s = await _api.recordingStream(r.id);
      final ok = await launchUrl(Uri.parse(s.downloadUrl ?? s.url), mode: LaunchMode.externalApplication);
      if (!ok && mounted) showInfo(context, 'Tidak dapat membuka tautan unduhan');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _sync() async {
    try {
      await _api.syncDrive();
      if (mounted) showInfo(context, 'Sinkronisasi dengan Google Drive dimulai. Muat ulang dalam 1-2 menit.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _setLocation(String v) {
    if (v == _location) return;
    setState(() {
      _location = v;
      _custom = null;
      _hours = v == 'drive' ? 0 : 24; // Drive: semua waktu; server: 24 jam terakhir
    });
    _reload();
  }

  void _setHours(int h) {
    setState(() {
      _hours = h;
      _custom = null;
    });
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final admin = context.select<AppState, bool>((s) => s.isAdmin);
    final list = _filtered;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Rekaman'), actions: [
        if (admin && _location == 'drive') IconButton(tooltip: 'Sinkron Drive', icon: const Icon(Icons.sync), onPressed: _sync),
        IconButton(tooltip: 'Muat ulang', icon: const Icon(Icons.refresh), onPressed: _reload),
      ]),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: CustomScrollView(controller: _scroll, slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'local', label: Text('Server'), icon: Icon(Icons.storage_outlined)),
                    ButtonSegment(value: 'drive', label: Text('Google Drive'), icon: Icon(Icons.cloud_outlined)),
                  ],
                  selected: {_location},
                  onSelectionChanged: (s) => _setLocation(s.first),
                ),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: DropdownButtonFormField<int?>(
                      initialValue: _cameraId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Kamera', contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
                      items: [
                        const DropdownMenuItem<int?>(value: null, child: Text('Semua kamera')),
                        for (final c in _cameras) DropdownMenuItem<int?>(value: c.id, child: Text(c.name)),
                      ],
                      onChanged: (v) {
                        setState(() => _cameraId = v);
                        _reload();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(tooltip: 'Pilih tanggal', icon: const Icon(Icons.date_range), onPressed: _pickRange),
                ]),
                const SizedBox(height: 8),
                SizedBox(
                  height: 40,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    for (final (label, h) in const [('1 jam', 1), ('6 jam', 6), ('24 jam', 24), ('7 hari', 168), ('Semua waktu', 0)])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(label: Text(label), selected: _custom == null && _hours == h, onSelected: (_) => _setHours(h)),
                      ),
                    if (_custom != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: InputChip(
                          label: Text('${formatDate(_custom!.start)} - ${formatDate(_custom!.end)}'),
                          selected: true,
                          onDeleted: () {
                            setState(() => _custom = null);
                            _reload();
                          },
                        ),
                      ),
                  ]),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _search,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: 'Cari jam, tanggal, kamera... (mis. 17:)',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _query.isEmpty ? null : IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() {
                      _search.clear();
                      _query = '';
                    })),
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    _error != null
                        ? ''
                        : _query.isEmpty
                            ? '${_items.length} dari $_total segmen'
                            : '${list.length} cocok (dari ${_items.length} yang dimuat, total $_total)',
                    style: TextStyle(color: scheme.outline, fontSize: 13),
                  ),
                ),
              ]),
            ),
          ),
          if (_error != null && _items.isEmpty)
            SliverFillRemaining(hasScrollBody: false, child: ErrorState(error: _error!, onRetry: _reload))
          else if (_items.isEmpty && !_loading)
            const SliverFillRemaining(hasScrollBody: false, child: EmptyState(icon: Icons.video_file_outlined, text: 'Tidak ada rekaman pada filter ini.'))
          else
            SliverList.separated(
              itemCount: list.length,
              separatorBuilder: (_, _) => const SizedBox(height: 2),
              itemBuilder: (_, i) => _RecordingTile(
                rec: list[i],
                onPlay: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlayerPage(recording: list[i], api: _api))),
                onDownload: () => _download(list[i]),
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: _loading
                    ? const CircularProgressIndicator()
                    : (_items.length < _total
                        ? OutlinedButton(onPressed: _loadMore, child: const Text('Muat lebih banyak'))
                        : (_error != null ? TextButton(onPressed: _loadMore, child: Text('${_error is ApiException ? (_error as ApiException).message : _error}. Coba lagi')) : const SizedBox.shrink())),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _RecordingTile extends StatelessWidget {
  const _RecordingTile({required this.rec, required this.onPlay, required this.onDownload});
  final Recording rec;
  final VoidCallback onPlay;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final tone = rec.local ? (rec.uploaded ? Tone.ok : Tone.warn) : Tone.info;
    return ListTile(
      onTap: onPlay,
      leading: CircleAvatar(
        backgroundColor: toneColor(context, tone).withValues(alpha: 0.15),
        child: Icon(rec.local ? Icons.play_arrow_rounded : Icons.cloud_outlined, color: toneColor(context, tone)),
      ),
      title: Text('${formatDayLabel(rec.time, DateTime.now())} ${two(rec.time.hour)}:${two(rec.time.minute)}:${two(rec.time.second)}', style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('${rec.cameraLabel} · ${formatBytes(rec.size)}'),
          Badge2(rec.locationLabel, tone),
        ]),
      ),
      trailing: PopupMenuButton<String>(
        onSelected: (v) => v == 'play' ? onPlay() : onDownload(),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'play', child: ListTile(leading: Icon(Icons.play_arrow), title: Text('Putar'), dense: true)),
          PopupMenuItem(value: 'dl', child: ListTile(leading: Icon(Icons.download), title: Text('Unduh'), dense: true)),
        ],
      ),
    );
  }
}
