/// Info rilis aplikasi terbaru dari server (`GET /v1/app/latest`).
class AppRelease {
  const AppRelease({
    required this.platform,
    required this.version,
    required this.build,
    required this.notes,
    required this.downloadUrl,
    required this.pageUrl,
    this.sourceUrl,
  });

  final String platform;
  final String version;
  final String build;
  final String notes;
  final String downloadUrl;
  final String pageUrl;
  final String? sourceUrl;

  factory AppRelease.fromJson(Map<String, dynamic> j) => AppRelease(
        platform: j['platform'] as String,
        version: j['version'] as String,
        build: (j['build'] ?? '').toString(),
        notes: (j['notes'] ?? '') as String,
        downloadUrl: j['download_url'] as String,
        pageUrl: j['page_url'] as String,
        sourceUrl: j['source_url'] as String?,
      );

  /// True bila rilis ini lebih baru dari versi yang terpasang (bandingkan x.y.z, lalu nomor build).
  bool isNewerThan(String currentVersion, String currentBuild) {
    final c = compareVersions(version, currentVersion);
    if (c != 0) return c > 0;
    return (int.tryParse(build) ?? 0) > (int.tryParse(currentBuild) ?? 0);
  }
}

/// Membandingkan "1.2.10" dengan "1.2.9" secara numerik per segmen. Negatif/0/positif seperti compareTo.
int compareVersions(String a, String b) {
  List<int> parts(String v) => v.split('.').map((s) => int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < (x.length > y.length ? x.length : y.length); i++) {
    final p = i < x.length ? x[i] : 0, q = i < y.length ? y[i] : 0;
    if (p != q) return p.compareTo(q);
  }
  return 0;
}
