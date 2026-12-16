# NVR Mobile (Flutter)

Aplikasi Android dan iOS untuk server NVR ini. Memakai API `/v1` (lihat [`../docs/MOBILE_API.md`](../docs/MOBILE_API.md)).

## Fitur
- **Login** dengan alamat server, username, dan password. Token disimpan di Keychain (iOS) / Keystore (Android) lewat `flutter_secure_storage`. Token akses diperbarui otomatis; kalau sesi dicabut server, aplikasi kembali ke layar login.
- **Live**: grid semua kamera (HLS), mencoba ulang otomatis saat putus, berhenti saat aplikasi di latar belakang. Ketuk kamera untuk layar penuh (landscape, dengan suara).
- **Rekaman**: pilih sumber (Server / Google Drive), kamera, rentang waktu (cepat atau pilih tanggal), pencarian teks, muat bertahap (100 per halaman), putar (bisa seek), dan unduh.
- **Monitoring** (admin): kuota Google Drive, antrean upload, kecepatan dan perkiraan selesai, disk lokal, ringkasan per kamera, peringatan. Diperbarui tiap 10 detik.
- **Kelola** (admin): tambah/hapus/mulai/hentikan kamera; tambah pengguna, ubah role, reset password, hapus.
- **Akun**: ganti password, daftar perangkat yang login (bisa dikeluarkan), tema Otomatis/Terang/Gelap, logout.

Menu **Monitor** dan **Kelola** hanya muncul untuk role `admin`. Server tetap menegakkan hak akses (403) walaupun menu disembunyikan.

## Menjalankan
Butuh Flutter 3.44+ (`flutter doctor`).

```sh
cd mobile
flutter pub get
flutter run                     # perangkat/emulator yang terhubung
```
Saat pertama dibuka, isi **Alamat server** (mis. `cctv.contoh.id`; `https://` ditambahkan otomatis). Alamat `http://` diizinkan untuk jaringan lokal, tetapi aplikasi memberi peringatan karena tidak terenkripsi.

### Pembaruan aplikasi (SideStore) dan publikasi ke server
Aplikasi mengecek `GET /v1/app/latest` setelah login dan menampilkan banner bila ada versi lebih baru (cek manual: Akun, Cek pembaruan).
Untuk iPhone dengan Apple ID gratis, rilis dipublikasikan ke server NVR dan dipasang/diperpanjang lewat SideStore:
```sh
scripts/publish-app.sh ios --bump --notes "catatan rilis"   # dari folder utama repo
```
Panduan lengkap (pemasangan SideStore, perpanjangan otomatis, rilis): [`../docs/APP_DISTRIBUSI.md`](../docs/APP_DISTRIBUSI.md).
Ikon aplikasi dibuat oleh `tool/make_icon.py` dan diterapkan dengan `tool/apply_icon.sh`.

### Build rilis
```sh
flutter build apk --release          # Android (APK)
flutter build appbundle --release    # Android (Play Store)
flutter build ios --release          # iOS (butuh Mac + Xcode + akun Apple Developer)
```
- **Android**: buat keystore dan atur `signingConfigs` di `android/app/build.gradle.kts` (saat ini rilis masih ditandatangani dengan kunci debug). Jangan commit keystore.
- **iOS**: buka `ios/Runner.xcworkspace` di Xcode, atur Team dan Bundle Identifier (`id.my.fng.nvrMobile` saat ini).
- Ganti nama paket/bundle id sebelum rilis publik jika perlu.

## Pengujian
```sh
flutter analyze
flutter test                                   # unit + widget (tanpa server)

# Integrasi terhadap server nyata (membuat dan menghapus kamera/pengguna uji!):
NVR_URL=http://localhost:3000 NVR_USER=admin NVR_PASS=... flutter test test/integration_test.dart
```
Uji integrasi membuat kamera dan pengguna sementara, lalu menghapusnya. Jangan diarahkan ke server produksi tanpa sadar; pakai server uji.

## Struktur
```
lib/
  core/    api_client.dart (Dio + refresh token otomatis), models.dart, format.dart
  state/   app_state.dart (sesi, tema)
  ui/      login, home_shell (navigasi), live, recordings, player, monitor, manage, account
```

## Catatan teknis
- **Refresh token berputar**: hanya satu refresh berjalan pada satu waktu; request lain yang kena 401 menunggu hasilnya. Jaringan putus saat refresh **tidak** mengeluarkan pengguna.
- **URL stream** (`/s/<token>/...`) selalu dibentuk ulang dengan alamat server yang dipakai aplikasi, jadi `PUBLIC_URL` server yang salah tidak merusak pemutaran.
- Rekaman yang hanya ada di Google Drive diunduh server dulu saat diputar (bisa puluhan detik); pemutar menunggu sampai 3 menit.
- Kamera H.265 hanya tampil di perangkat yang mendukung HEVC; H.264 paling kompatibel.
- Android: `usesCleartextTraffic` aktif agar bisa terhubung via `http://` di LAN. Nonaktifkan di `AndroidManifest.xml` jika hanya memakai HTTPS. iOS: hanya jaringan lokal yang boleh HTTP (`NSAllowsLocalNetworking`).
- Push notification belum ada (server belum punya deteksi gerakan/event).
