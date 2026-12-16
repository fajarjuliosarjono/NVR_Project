import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import 'widgets.dart';

/// Dashboard: live semua kamera dalam grid. Tiap kotak memutar HLS dari server.
class LivePage extends StatefulWidget {
  const LivePage({super.key});
  @override
  State<LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<LivePage> {
  late Future<List<Camera>> _cams;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() => _cams = context.read<AppState>().api.cameras();

  @override
  Widget build(BuildContext context) {
    final api = context.read<AppState>().api;
    return Scaffold(
      appBar: AppBar(title: const Text('Live'), actions: [
        IconButton(tooltip: 'Muat ulang', icon: const Icon(Icons.refresh), onPressed: () => setState(_load)),
      ]),
      body: FutureBuilder<List<Camera>>(
        future: _cams,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snap.hasError) return ErrorState(error: snap.error!, onRetry: () => setState(_load));
          final cams = snap.data!;
          if (cams.isEmpty) return const EmptyState(icon: Icons.videocam_off_outlined, text: 'Belum ada kamera.\nAdmin dapat menambahkannya di menu Kelola.');
          final cols = MediaQuery.sizeOf(context).width >= 900 ? 3 : (MediaQuery.sizeOf(context).width >= 600 ? 2 : 1);
          return GridView.builder(
            padding: const EdgeInsets.all(12),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 16 / 9),
            itemCount: cams.length,
            itemBuilder: (_, i) => LiveTile(key: ValueKey(cams[i].id), camera: cams[i], api: api),
          );
        },
      ),
    );
  }
}

enum LiveStatus { loading, live, offline }

/// Satu pemutar live. Mencoba ulang otomatis (backoff) bila gagal dan berhenti saat aplikasi di latar belakang.
class LiveTile extends StatefulWidget {
  const LiveTile({super.key, required this.camera, required this.api, this.fullscreen = false});
  final Camera camera;
  final ApiClient api;
  final bool fullscreen;
  @override
  State<LiveTile> createState() => _LiveTileState();
}

class _LiveTileState extends State<LiveTile> with WidgetsBindingObserver {
  VideoPlayerController? _vc;
  ChewieController? _chewie;
  LiveStatus _status = LiveStatus.loading;
  Timer? _retry;
  int _attempt = 0;
  bool _disposed = false;
  int _generation = 0; // membatalkan inisialisasi lama bila sudah ada yang baru

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _stop();
    } else if (state == AppLifecycleState.resumed && _vc == null && !_disposed) {
      _attempt = 0;
      _start();
    }
  }

  Future<void> _start() async {
    final gen = ++_generation;
    _retry?.cancel();
    if (mounted && _status != LiveStatus.loading) setState(() => _status = LiveStatus.loading);
    VideoPlayerController? c;
    try {
      final s = await widget.api.cameraLive(widget.camera.id);
      if (_disposed || gen != _generation) return;
      c = VideoPlayerController.networkUrl(Uri.parse(s.url), videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
      await c.initialize();
      if (_disposed || gen != _generation) {
        await c.dispose();
        return;
      }
      await c.setVolume(widget.fullscreen ? 1 : 0);
      await c.play();
      c.addListener(_onTick);
      _attempt = 0;
      final old = _vc;
      _chewie?.dispose();
      _chewie = widget.fullscreen
          ? ChewieController(videoPlayerController: c, autoPlay: true, isLive: true, showControlsOnInitialize: false, allowFullScreen: false, allowMuting: true)
          : null;
      _vc = c;
      if (mounted) setState(() => _status = LiveStatus.live);
      await old?.dispose();
    } catch (_) {
      await c?.dispose();
      if (_disposed || gen != _generation) return;
      _scheduleRetry();
    }
  }

  void _onTick() {
    final v = _vc?.value;
    if (v != null && v.hasError && !_disposed) {
      _stop();
      _scheduleRetry();
    }
  }

  void _scheduleRetry() {
    if (mounted) setState(() => _status = LiveStatus.offline);
    _attempt++;
    final secs = (2 + _attempt * 2).clamp(3, 20);
    _retry?.cancel();
    _retry = Timer(Duration(seconds: secs), () {
      if (!_disposed) _start();
    });
  }

  void _stop() {
    _generation++;
    _retry?.cancel();
    _chewie?.dispose();
    _chewie = null;
    final c = _vc;
    _vc = null;
    c?.removeListener(_onTick);
    c?.dispose();
    if (mounted && !_disposed) setState(() => _status = LiveStatus.loading);
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _retry?.cancel();
    _chewie?.dispose();
    _vc?.removeListener(_onTick);
    _vc?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vc = _vc;
    final ready = vc != null && vc.value.isInitialized && _status == LiveStatus.live;
    final player = ready
        ? (_chewie != null
            ? Chewie(controller: _chewie!)
            : FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, child: SizedBox(width: vc.value.size.width, height: vc.value.size.height, child: VideoPlayer(vc))))
        : const ColoredBox(color: Colors.black, child: SizedBox.expand());

    final badge = switch (_status) {
      LiveStatus.live => const Badge2('LIVE', Tone.ok),
      LiveStatus.loading => const Badge2('memuat', Tone.warn),
      LiveStatus.offline => const Badge2('offline, mencoba lagi', Tone.bad),
    };

    final tile = ClipRRect(
      borderRadius: BorderRadius.circular(widget.fullscreen ? 0 : 16),
      child: Stack(fit: StackFit.expand, children: [
        player,
        if (_status != LiveStatus.live) Center(child: _status == LiveStatus.loading ? const CircularProgressIndicator(color: Colors.white70) : const Icon(Icons.videocam_off, color: Colors.white54, size: 40)),
        Positioned(
          left: 10,
          top: 10,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(999)),
            child: Text(widget.camera.name, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        ),
        Positioned(right: 10, top: 10, child: badge),
      ]),
    );

    if (widget.fullscreen) return tile;
    return GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LiveFullscreenPage(camera: widget.camera, api: widget.api))),
      child: tile,
    );
  }
}

/// Layar penuh dengan suara dan kontrol; boleh diputar landscape.
class LiveFullscreenPage extends StatefulWidget {
  const LiveFullscreenPage({super.key, required this.camera, required this.api});
  final Camera camera;
  final ApiClient api;
  @override
  State<LiveFullscreenPage> createState() => _LiveFullscreenPageState();
}

class _LiveFullscreenPageState extends State<LiveFullscreenPage> {
  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown, DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(children: [
            Center(child: AspectRatio(aspectRatio: 16 / 9, child: LiveTile(camera: widget.camera, api: widget.api, fullscreen: true))),
            Positioned(left: 4, bottom: 4, child: IconButton(color: Colors.white, icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context))),
          ]),
        ),
      );
}
