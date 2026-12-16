// Model data untuk API NVR `/v1`. Waktu dari server berupa Unix detik (UTC).

int _int(Object? v) => (v as num?)?.toInt() ?? 0;

class UserInfo {
  const UserInfo({required this.username, required this.role});
  final String username;
  final String role;
  bool get isAdmin => role == 'admin';

  factory UserInfo.fromJson(Map<String, dynamic> j) =>
      UserInfo(username: j['username'] as String, role: j['role'] as String);
}

class AuthTokens {
  const AuthTokens({required this.access, required this.refresh, required this.user});
  final String access;
  final String refresh;
  final UserInfo user;

  factory AuthTokens.fromJson(Map<String, dynamic> j) => AuthTokens(
        access: j['access_token'] as String,
        refresh: j['refresh_token'] as String,
        user: UserInfo.fromJson(j['user'] as Map<String, dynamic>),
      );
}

class Camera {
  const Camera({
    required this.id,
    required this.name,
    required this.rtspUrl,
    required this.enabled,
    required this.running,
  });
  final int id;
  final String name;
  final String rtspUrl;
  final bool enabled;
  final bool running;

  factory Camera.fromJson(Map<String, dynamic> j) => Camera(
        id: _int(j['id']),
        name: j['name'] as String? ?? '',
        rtspUrl: j['rtsp_url'] as String? ?? '',
        enabled: j['enabled'] as bool? ?? false,
        running: j['running'] as bool? ?? false,
      );
}

class Recording {
  const Recording({
    required this.id,
    required this.cameraId,
    required this.cameraName,
    required this.start,
    required this.size,
    required this.local,
    required this.uploaded,
  });
  final int id;
  final int cameraId;
  final String? cameraName;
  final int start; // Unix detik
  final int size; // byte
  final bool local;
  final bool uploaded;

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(start * 1000);
  String get cameraLabel => cameraName ?? 'Kamera #$cameraId (lama)';

  /// Teks lokasi untuk ditampilkan.
  String get locationLabel => local ? (uploaded ? 'Server + Drive' : 'Server (antre upload)') : 'Google Drive';

  factory Recording.fromJson(Map<String, dynamic> j) => Recording(
        id: _int(j['id']),
        cameraId: _int(j['camera_id']),
        cameraName: j['camera_name'] as String?,
        start: _int(j['start']),
        size: _int(j['size']),
        local: j['local'] as bool? ?? false,
        uploaded: j['uploaded'] as bool? ?? false,
      );
}

class RecordingPage {
  const RecordingPage({required this.total, required this.offset, required this.items});
  final int total;
  final int offset;
  final List<Recording> items;

  factory RecordingPage.fromJson(Map<String, dynamic> j) => RecordingPage(
        total: _int(j['total']),
        offset: _int(j['offset']),
        items: (j['items'] as List).map((e) => Recording.fromJson(e as Map<String, dynamic>)).toList(),
      );
}

class StreamUrl {
  const StreamUrl({required this.url, this.downloadUrl, required this.expiresAt});
  final String url;
  final String? downloadUrl;
  final int expiresAt; // Unix detik
}

class AppUser {
  const AppUser({required this.username, required this.role});
  final String username;
  final String role;
  bool get isAdmin => role == 'admin';

  factory AppUser.fromJson(Map<String, dynamic> j) =>
      AppUser(username: j['username'] as String, role: j['role'] as String);
}

class SessionInfo {
  const SessionInfo({required this.id, required this.device, required this.lastUsed, required this.created});
  final String id;
  final String device;
  final int lastUsed;
  final int created;

  factory SessionInfo.fromJson(Map<String, dynamic> j) => SessionInfo(
        id: j['id'] as String,
        device: j['device'] as String? ?? '',
        lastUsed: _int(j['last_used']),
        created: _int(j['created']),
      );
}
