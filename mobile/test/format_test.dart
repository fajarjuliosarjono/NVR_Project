import 'package:flutter_test/flutter_test.dart';
import 'package:nvr_mobile/core/format.dart';

void main() {
  test('formatBytes', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(2048), '2 KB');
    expect(formatBytes(5 * 1048576), '5.0 MB');
    expect(formatBytes(50 * 1048576), '50 MB');
    expect(formatBytes(3 * 1073741824), '3.00 GB');
    expect(formatBytes(120 * 1073741824), '120.0 GB');
  });

  test('formatDuration', () {
    expect(formatDuration(30), '30 detik');
    expect(formatDuration(600), '10 menit');
    expect(formatDuration(7200), '2.0 jam');
    expect(formatDuration(3 * 86400), '3.0 hari');
    expect(formatDuration(-1), 'tidak akan habis');
  });

  test('formatDateTime dan label hari', () {
    final t = DateTime(2026, 12, 5, 9, 3, 7);
    expect(formatDateTime(t), '05/12/2026 09:03:07');
    expect(formatDayLabel(t, DateTime(2026, 12, 5, 20)), 'Hari ini');
    expect(formatDayLabel(t, DateTime(2026, 12, 6, 1)), 'Kemarin');
    expect(formatDayLabel(t, DateTime(2026, 12, 9)), '05/12/2026');
  });

  test('formatMbps dan formatAgo', () {
    expect(formatMbps(300000), '2.4 Mbps');
    expect(formatAgo(0, 100), '-');
    expect(formatAgo(40, 100), '60 detik lalu');
  });
}
