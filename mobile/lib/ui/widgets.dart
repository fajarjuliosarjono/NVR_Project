import 'package:flutter/material.dart';

import '../core/api_client.dart';

/// Menampilkan pesan error (dari ApiException atau lainnya) sebagai SnackBar.
void showError(BuildContext context, Object e) {
  final msg = e is ApiException ? e.message : 'Terjadi kesalahan: $e';
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
}

void showInfo(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
}

enum Tone { ok, warn, bad, info, primary }

Color toneColor(BuildContext c, Tone t) {
  final s = Theme.of(c).colorScheme;
  return switch (t) {
    Tone.ok => const Color(0xFF16A34A),
    Tone.warn => const Color(0xFFD97706),
    Tone.bad => s.error,
    Tone.info => const Color(0xFF0284C7),
    Tone.primary => s.primary,
  };
}

/// Lencana status berwarna (titik + teks).
class Badge2 extends StatelessWidget {
  const Badge2(this.text, this.tone, {super.key});
  final String text;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final c = toneColor(context, tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Flexible(child: Text(text, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
      ]),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.text, this.action});
  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 52, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.outline)),
            if (action != null) ...[const SizedBox(height: 12), action!],
          ]),
        ),
      );
}

/// Pesan error dengan tombol coba lagi.
class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => EmptyState(
        icon: Icons.error_outline,
        text: error is ApiException ? (error as ApiException).message : '$error',
        action: FilledButton.tonalIcon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('Coba lagi')),
      );
}

/// Kotak statistik kecil (label, nilai, keterangan).
class StatBox extends StatelessWidget {
  const StatBox({super.key, required this.label, required this.value, this.sub});
  final String label;
  final String value;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 140),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: s.surfaceContainerHighest.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(label.toUpperCase(), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: .4, color: s.outline)),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        if (sub != null && sub!.isNotEmpty) Text(sub!, style: TextStyle(fontSize: 12, color: s.outline)),
      ]),
    );
  }
}

/// Bar proporsi bertumpuk (mis. kuota Drive: NVR + lainnya).
class SegmentBar extends StatelessWidget {
  const SegmentBar({super.key, required this.parts});
  final List<(double, Color)> parts; // fraksi 0..1

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: 14,
        color: s.surfaceContainerHighest,
        child: LayoutBuilder(builder: (context, c) {
          return Row(children: [
            for (final p in parts) SizedBox(width: c.maxWidth * p.$1.clamp(0, 1), child: ColoredBox(color: p.$2, child: const SizedBox.expand())),
          ]);
        }),
      ),
    );
  }
}

class LegendDot extends StatelessWidget {
  const LegendDot(this.color, this.text, {super.key});
  final Color color;
  final String text;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(text, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.outline)),
      ]);
}

/// Dialog konfirmasi sederhana. Mengembalikan true jika disetujui.
Future<bool> confirm(BuildContext context, String title, String message, {String action = 'Ya', bool danger = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error) : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return r ?? false;
}
