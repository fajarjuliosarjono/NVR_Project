import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../core/api_client.dart';
import '../core/format.dart';
import '../core/models.dart';
import 'widgets.dart';

/// Pemutar rekaman (MP4 dari server; mendukung seek). Rekaman yang hanya ada di Drive diunduh server dulu.
class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.recording, required this.api});
  final Recording recording;
  final ApiClient api;
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  VideoPlayerController? _vc;
  ChewieController? _chewie;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    VideoPlayerController? c;
    try {
      final s = await widget.api.recordingStream(widget.recording.id);
      c = VideoPlayerController.networkUrl(Uri.parse(s.url));
      // Rekaman dari Drive harus diunduh server dulu, jadi beri waktu lebih panjang.
      await c.initialize().timeout(const Duration(minutes: 3));
      if (!mounted) {
        await c.dispose();
        return;
      }
      _vc = c;
      _chewie = ChewieController(videoPlayerController: c, autoPlay: true, looping: false, allowFullScreen: true, allowPlaybackSpeedChanging: true);
      setState(() => _loading = false);
    } catch (e) {
      await c?.dispose();
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _chewie?.dispose();
    _vc?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.recording;
    return Scaffold(
      appBar: AppBar(title: Text(r.cameraLabel)),
      body: Column(children: [
        AspectRatio(
          aspectRatio: _vc?.value.isInitialized == true ? _vc!.value.aspectRatio : 16 / 9,
          child: ColoredBox(
            color: Colors.black,
            child: _loading
                ? Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const CircularProgressIndicator(color: Colors.white70),
                      const SizedBox(height: 12),
                      Text(r.local ? 'Memuat...' : 'Mengunduh dari Google Drive, tunggu sebentar...', style: const TextStyle(color: Colors.white70)),
                    ]),
                  )
                : _error != null
                    ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.error_outline, color: Colors.white70, size: 40),
                        const SizedBox(height: 8),
                        const Text('Rekaman tidak dapat diputar', style: TextStyle(color: Colors.white70)),
                        TextButton(onPressed: _init, child: const Text('Coba lagi')),
                      ]))
                    : Chewie(controller: _chewie!),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(formatDateTime(r.time), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(formatBytes(r.size)),
              Badge2(r.locationLabel, r.local ? (r.uploaded ? Tone.ok : Tone.warn) : Tone.info),
            ]),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error is ApiException ? (_error as ApiException).message : 'Gagal memuat. Pastikan server dapat dijangkau.', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ]),
        ),
      ]),
    );
  }
}
