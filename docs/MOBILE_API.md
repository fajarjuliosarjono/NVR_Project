# API Mobile NVR (Android & iOS)

Spesifikasi lengkap: [`api/openapi.yaml`](../api/openapi.yaml). Server juga menyajikannya di `GET /v1/openapi.yaml`.
Bisa dibuka di https://editor.swagger.io atau dipakai untuk membuat klien otomatis
(`openapi-generator` untuk Kotlin/Retrofit dan Swift).

Base URL: `https://<domain-anda>` (HTTPS wajib; iOS App Transport Security menolak HTTP biasa).
Opsional: set `PUBLIC_URL=https://cctv.contoh.id` di `.env` agar URL stream yang dikembalikan server selalu memakai domain publik.

## Ringkasan endpoint

| Fitur | Endpoint | Role |
|---|---|---|
| Cek server | `GET /v1/health` | publik |
| Rilis aplikasi terbaru | `GET /v1/app/latest?platform=ios\|android` | publik |
| Login | `POST /v1/auth/login` | publik |
| Perbarui token | `POST /v1/auth/refresh` | publik |
| Logout | `POST /v1/auth/logout` | publik |
| Profil | `GET /v1/me` | semua |
| Ganti password | `POST /v1/me/password` | semua |
| Perangkat login | `GET /v1/me/sessions`, `DELETE /v1/me/sessions/{id}` | semua |
| Daftar kamera | `GET /v1/cameras` | semua |
| Tambah / hapus / start / stop kamera | `POST /v1/cameras`, `DELETE /v1/cameras/{id}`, `POST /v1/cameras/{id}/start\|stop` | admin |
| Live view | `GET /v1/cameras/{id}/live` | semua |
| Daftar rekaman (filter, paginasi) | `GET /v1/recordings` | semua |
| Putar / unduh rekaman | `GET /v1/recordings/{id}/stream` | semua |
| Sinkron indeks Drive | `POST /v1/recordings/sync` | admin |
| Monitoring Drive, antrean, disk | `GET /v1/status` | admin |
| Kelola pengguna | `GET/POST /v1/users`, `PUT/DELETE /v1/users/{name}` | admin |

## Alur autentikasi

```
login  ->  access_token (15 menit) + refresh_token (30 hari)
request ->  Authorization: Bearer <access_token>
401 unauthorized  ->  POST /v1/auth/refresh {refresh_token}  ->  pasangan token BARU  ->  ulangi request
refresh gagal (401 invalid_refresh_token)  ->  tampilkan layar login
```

Penting:
- **Refresh token berputar.** Setelah `refresh`, token lama langsung mati. Simpan token baru sebelum melanjutkan,
  dan jangan jalankan dua refresh bersamaan (serialisasikan dengan mutex/Actor).
- Simpan token di tempat aman: **Keychain** (iOS), **EncryptedSharedPreferences / Keystore** (Android). Jangan di log.
- Ganti password (`POST /v1/me/password`) membuat semua perangkat lain logout dan mengembalikan token baru untuk perangkat ini.
- Rate limit login: 10 percobaan gagal per IP per 15 menit (`429 rate_limited`).

## Contoh

### Login (curl)
```sh
curl -s https://cctv.contoh.id/v1/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"username":"admin","password":"rahasia123","device_name":"Pixel 8"}'
```

### Daftar rekaman Drive, halaman pertama
```sh
curl -s -H "Authorization: Bearer $ACCESS" \
  "https://cctv.contoh.id/v1/recordings?location=drive&camera_id=3&from=1765000000&limit=50&offset=0"
```
Respons: `{"total": 4066, "limit": 50, "offset": 0, "items": [{"id":1,"camera_id":3,"camera_name":"HIKVISION","start":1765000000,"size":8400000,"local":false,"uploaded":true,"location":"drive"}]}`.
Muat halaman berikutnya dengan `offset += limit` sampai `offset >= total`.

### Android (Kotlin): refresh otomatis + ExoPlayer

```kotlin
// OkHttp Authenticator: dipanggil otomatis saat server membalas 401.
class TokenAuthenticator(private val store: TokenStore, private val api: AuthApi) : Authenticator {
    @Synchronized
    override fun authenticate(route: Route?, response: Response): Request? {
        if (response.request.header("X-Retried") != null) return null          // jangan loop
        val current = store.accessToken
        // Jika thread lain sudah memperbarui token, pakai yang baru.
        if (response.request.header("Authorization") != "Bearer $current") {
            return response.request.newBuilder().header("Authorization", "Bearer $current").build()
        }
        val res = api.refresh(RefreshBody(store.refreshToken)).execute()
        if (!res.isSuccessful) { store.clear(); return null }                  // -> layar login
        val t = res.body()!!
        store.save(t.accessToken, t.refreshToken)                              // simpan token BARU
        return response.request.newBuilder()
            .header("Authorization", "Bearer ${t.accessToken}").header("X-Retried", "1").build()
    }
}

// Live view: ambil URL bertoken, berikan ke ExoPlayer.
val live = api.cameraLive(cameraId)                       // GET /v1/cameras/{id}/live
val player = ExoPlayer.Builder(context).build()
player.setMediaItem(MediaItem.fromUri(live.url))          // HLS terdeteksi dari .m3u8
player.prepare(); player.playWhenReady = true
// Kamera dibuka saat ada penonton, jadi start pertama bisa 5-15 detik. Pasang LoadErrorHandlingPolicy
// dengan retry, atau tampilkan spinner.

// Rekaman (MP4, bisa di-seek):
val rec = api.recordingStream(recordingId)                // GET /v1/recordings/{id}/stream
player.setMediaItem(MediaItem.fromUri(rec.url))
```

### iOS (Swift): refresh + AVPlayer

```swift
actor TokenManager {
    private var task: Task<Tokens, Error>?
    func validAccessToken() async throws -> String { try await (task ?? refreshTask()).value.access }
    // Satu refresh pada satu waktu; request lain menunggu hasil yang sama.
    private func refreshTask() -> Task<Tokens, Error> {
        let t = Task { defer { self.task = nil }
            let new = try await API.refresh(Keychain.refreshToken)   // POST /v1/auth/refresh
            Keychain.save(new)                                       // simpan token BARU
            return new }
        task = t; return t
    }
}

// Live view
let live = try await api.cameraLive(id: cameraId)             // GET /v1/cameras/{id}/live
let player = AVPlayer(url: URL(string: live.url)!)
player.play()

// Rekaman (MP4, Range didukung -> seek)
let rec = try await api.recordingStream(id: recordingId)
let item = AVPlayerItem(url: URL(string: rec.url)!)
```

## URL stream bertoken

`/v1/cameras/{id}/live` dan `/v1/recordings/{id}/stream` mengembalikan URL berbentuk `https://host/s/<token>/...`.
Token ini hanya berlaku untuk satu kamera (live, 6 jam) atau satu rekaman (2 jam), dan hanya untuk GET.
Token stream tidak bisa dipakai sebagai `Authorization: Bearer`. Token otomatis batal jika password pengguna diganti
atau akunnya dihapus. Minta URL baru bila `expires_at` sudah dekat, dan jangan menyimpan URL itu di log atau analytics.

## Catatan perilaku

- **Rekaman di Google Drive** diunduh server lebih dulu saat diputar (puluhan MB, bisa 10-60 detik di jaringan lambat).
  Atur timeout pemutar cukup panjang dan tampilkan indikator "mengunduh".
- **Live** memakai HLS (latensi 2-5 detik). Kamera H.265 hanya bisa diputar bila perangkat mendukung HEVC; ubah codec kamera ke H.264 untuk kompatibilitas terbaik.
- **Waktu** selalu Unix detik (UTC). Konversi ke zona waktu perangkat di aplikasi.
- **Push notification** belum tersedia di server (belum ada deteksi gerakan/event).
- Endpoint web lama (`/api/*`, `/auth/*`, `/users`) tetap berjalan untuk UI web dan juga menerima header `Authorization: Bearer`,
  tetapi aplikasi mobile sebaiknya hanya memakai `/v1/*` yang kontraknya stabil.
