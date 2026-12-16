// Pemformat tampilan (tanpa dependensi intl).

const _gb = 1073741824;
const _mb = 1048576;

String two(int n) => n.toString().padLeft(2, '0');

String formatBytes(num b) {
  if (b >= _gb) return '${(b / _gb).toStringAsFixed(b >= 10 * _gb ? 1 : 2)} GB';
  if (b >= _mb) return '${(b / _mb).toStringAsFixed(b >= 10 * _mb ? 0 : 1)} MB';
  if (b >= 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
  return '${b.toInt()} B';
}

String formatDateTime(DateTime t) =>
    '${two(t.day)}/${two(t.month)}/${t.year} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';

String formatDate(DateTime t) => '${two(t.day)}/${two(t.month)}/${t.year}';

String formatClock(DateTime t) => '${two(t.hour)}:${two(t.minute)}';

/// Durasi manusiawi dari detik. Nilai negatif berarti "tidak akan habis" (dipakai estimasi antrean).
String formatDuration(num sec) {
  if (sec < 0) return 'tidak akan habis';
  if (sec < 90) return '${sec.round()} detik';
  if (sec < 5400) return '${(sec / 60).round()} menit';
  if (sec < 172800) return '${(sec / 3600).toStringAsFixed(1)} jam';
  return '${(sec / 86400).toStringAsFixed(1)} hari';
}

String formatAgo(int unix, int nowUnix) => unix <= 0 ? '-' : '${formatDuration(nowUnix - unix)} lalu';

String formatMbps(double bytesPerSec) => '${(bytesPerSec * 8 / 1e6).toStringAsFixed(1)} Mbps';

/// Teks jam relatif sederhana untuk daftar rekaman, mis. "Hari ini 10:35".
String formatDayLabel(DateTime t, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Hari ini';
  if (diff == 1) return 'Kemarin';
  return formatDate(t);
}
