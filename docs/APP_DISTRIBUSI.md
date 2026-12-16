# Distribusi dan pembaruan aplikasi (SideStore)

Server NVR ini juga menjadi **server pembaruan** aplikasi mobile. Apple ID gratis hanya memberi masa berlaku 7 hari untuk aplikasi
yang dipasang di luar App Store. **SideStore** menandatangani ulang dan memperpanjang aplikasi langsung di iPhone, dan mengambil
versi baru dari sumber (source) yang dilayani server ini.

```
Mac: scripts/publish-app.sh ios  ->  IPA tidak bertanda tangan  ->  server NVR (/app/...)
iPhone: SideStore  ->  membaca https://<server>/app/altstore.json  ->  pasang / perbarui NVR
                   ->  menandatangani dengan Apple ID Anda dan memperpanjang tiap beberapa hari
```

Server tidak pernah menyimpan Apple ID atau password Anda. Penandatanganan terjadi di iPhone.

## Endpoint di server
| Alamat | Isi |
|---|---|
| `/app/` | Halaman pasang: tombol "Tambahkan ke SideStore", tautan IPA dan APK |
| `/app/altstore.json` | Sumber SideStore/AltStore (versi terbaru + 4 riwayat) |
| `/app/files/NVR-x.y.z.ipa` / `.apk` | Berkas rilis (mendukung Range) |
| `/v1/app/latest?platform=ios\|android` | Info rilis terbaru; dipakai aplikasi untuk menampilkan banner "Versi baru tersedia" |

Semuanya **publik** (tanpa login), karena SideStore tidak bisa mengirim kredensial. IPA/APK hanya berisi aplikasi klien; alamat server
dan token tidak tertanam di dalamnya. Folder rilis di server: `~/cctv/nvr/dist/` (di-mount ke container `api`).

## A. Pemasangan pertama (sekali saja)

> **LocalDevVPN sudah dicabut dari App Store (Desember 2026).** Panduan resmi SideStore masih menyebutnya, tetapi aplikasinya tidak
> bisa diunduh lagi. Pengganti yang dipakai komunitas adalah **WireGuard** (aplikasi resmi, gratis di App Store) dengan konfigurasi
> loopback, dan SideStore sendiri yang menjawab tunnel itu lewat fitur **EMProxy (WireGuard) Server**. Jalur ini **sudah berhasil
> dipakai di iPhone 16 (iOS 26.2) dengan SideStore Stable** pada Desember 2026, mengikuti langkah di bawah.
> Kalau LocalDevVPN masih terpasang di iPhone Anda, tetap bisa dipakai seperti biasa.

Panduan resmi (bagian iloader dan pairing masih berlaku): https://docs.sidestore.io/docs/installation/prerequisites

1. **iPhone**: pasang **WireGuard** dari App Store. Unduh konfigurasi loopback resmi SideStore
   (https://raw.githubusercontent.com/SideStore/SideStore/develop/SideStore.conf) dan simpan ke aplikasi **Berkas**.
   Di WireGuard ketuk **+**, **Buat dari berkas atau arsip**, pilih `SideStore.conf`, dan izinkan konfigurasi VPN.
2. **Mac**: pasang **iloader** (lihat panduan di atas), colok iPhone dengan kabel, masuk dengan Apple ID, pilih iPhone, lalu **Install SideStore (Stable)**.
3. **iPhone**: Pengaturan, Umum, VPN & Manajemen Perangkat, **Percayai** akun Anda. Pengaturan, Privasi & Keamanan, aktifkan **Developer Mode** (iPhone restart).
4. Nyalakan tunnel **SideStore** di WireGuard. Buka SideStore, **Settings**, aktifkan **EMProxy (WireGuard) Server**.
   Di **Connection Config**: Use Local VPN **ON**, Device IP `10.7.0.1`, lalu Confirm. Tutup paksa SideStore dan buka lagi.
   Cek **Settings, Health Check**: Wi-Fi, VPN Tunnel, Device Reachability (Ping), dan Pairing file harus hijau
   ("SideStore Ready"). Bila Ping merah: nyalakan izin **Jaringan Lokal** untuk SideStore di Pengaturan iOS, restart iPhone, coba lagi.
5. **Masuk Apple ID di dalam SideStore** (iloader tidak melakukannya). Bila gagal dengan `ADI native error (-45063)`, On-Device Anisette
   sedang bermasalah. Di SideStore, Settings:
   - User Customizations, **On-Device Anisette**: matikan, tutup paksa SideStore, buka lagi.
   - **Anisette Servers**: pilih `https://mac-ani.jkcoxson.com` (atau `https://new.ani.sidestore.io`), matikan **Enable Auto Rotation**.
   - User Customizations, **Anisette Client Configuration**: Remote Server Sync, **Fetch**, **Save as Overrides**. Ubah Client Info menjadi
     `<MacBookPro13,3> <Mac OS X;26.6;25F84> <com.apple.AuthKit/1 (com.apple.akd/1.0)>` (harus `Mac OS X;`, bukan `macOS;`), **Save Overrides**.
   - User Customizations, **Reset adi.pb** dengan **Keep header customizations** tetap dicentang. Tutup paksa SideStore, lalu masuk lagi.
   - Bila ditanya *Resign SideStore*, pilih **Keep App Extensions (Use Main Profile)**.
   Sumber langkah ini: https://github.com/SideStore/SideStore/issues/1790
6. Di tab **My Apps**, ketuk penghitung "7 DAYS" di samping SideStore untuk menyelesaikan penyiapan.

Syarat: iPhone iOS 15+, koneksi **Wi-Fi** saat memasang/memperpanjang (WireGuard tidak jalan di Mode Pesawat). Batas Apple ID gratis:
**3 aplikasi aktif** (SideStore ikut dihitung) dan 10 App ID per minggu. Hanya satu VPN yang bisa aktif; matikan VPN/pemblokir DNS lain saat memperpanjang.

Bila SideStore menolak (mis. "device not reachable" atau gagal menemukan tunnel), kemungkinan penyebabnya build SideStore yang tidak
cocok dengan jalur WireGuard. Lihat https://github.com/SideStore/SideStore/issues/1486 dan coba build Stable/Nightly lain, atau gunakan cadangan di bagian E.

## B. Memasang NVR dari server ini
0. Hapus NVR versi lama (hasil Xcode/Flutter) bila ada, dan pastikan masih ada slot: Apple ID gratis hanya **3 aplikasi developer**
   (SideStore ikut dihitung). Bila penuh, iloader/SideStore menolak dengan "maximum number of installed apps".
1. Di iPhone, buka `https://cctv.fng.my.id/app/` di Safari dan ketuk **Tambahkan ke SideStore**
   (atau di SideStore: Sources, tanda +, tempel `https://cctv.fng.my.id/app/altstore.json`).
2. Di tab **Sources**, pilih **NVR**, lalu **Install**. Tunnel WireGuard **SideStore** harus menyala dan iPhone memakai Wi-Fi.
3. Buka NVR, isi alamat server, username, dan password.

## C. Perpanjangan otomatis
SideStore memperpanjang aplikasi di latar belakang. iOS yang menentukan kapan tugas latar belakang boleh jalan, jadi jadwal
persisnya tidak bisa dijamin. Agar perpanjangan **terjadi lebih sering dari 5 hari**, tambahkan otomasi di aplikasi **Pintasan** (Shortcuts):

1. Pintasan, tab **Otomasi**, **+**, **Waktu dalam Sehari**. Jam 03:00, ulangi **Mingguan**, pilih hari **Senin dan Kamis**
   (selang 3 dan 4 hari, selalu di bawah 5 hari). Pilih **Jalankan Segera**.
2. Aksi, berurutan: **Atur VPN** (tunnel WireGuard `SideStore`, nyala), **Segarkan Semua App** (SideStore), **Tunggu 60 detik**, **Atur VPN** (mati).
3. Simpan. Nama aksi bisa sedikit berbeda antarversi SideStore/iOS; langkah ini juga belum diuji di perangkat ini.

Cadangan manual kapan saja: nyalakan tunnel WireGuard, buka SideStore, **My Apps**, ketuk penghitung hari di samping NVR.
Kalau aplikasi sudah kedaluwarsa dan tidak mau dibuka, pasang ulang dengan cara yang sama; data login tersimpan di Keychain dan umumnya tetap ada.

> Bila ingin tanpa urusan perpanjangan sama sekali: akun Apple Developer berbayar ($99/tahun) membuat aplikasi berlaku 1 tahun.

## D. Merilis versi baru (di Mac)
Syarat: Flutter dan Xcode terpasang, dan **platform iOS** terpasang di Xcode (Xcode, Settings, Components).
```sh
cd "/Volumes/Temp Project/NVR"
scripts/publish-app.sh ios --bump --notes "Perbaikan live view"
```
Skrip akan: menaikkan versi di `mobile/pubspec.yaml` (`--bump`), membuild `flutter build ios --release --no-codesign`, mengemas
`Payload/Runner.app` menjadi `NVR-<versi>.ipa` (tanpa tanda tangan, SideStore yang menandatangani), mengunggah ke server lewat SSH
(`NVR_SSH`, `NVR_DIST`), memperbarui `releases.json`, dan menyimpan 5 rilis terakhir. Android: `scripts/publish-app.sh android --bump`.

Setelah itu:
- Pengguna SideStore melihat pembaruan di tab **Sources/My Apps** (buka SideStore, tarik untuk menyegarkan sumber).
- Aplikasi yang sudah terbuka menampilkan banner **"Versi x.y.z tersedia"** (dari `/v1/app/latest`); tombol **Perbarui** membuka SideStore.
- SideStore mendeteksi pembaruan dari nomor versi (`CFBundleShortVersionString`), jadi **versi harus naik** tiap rilis. Skrip menolak versi yang sama dan memeriksa kecocokan dengan hasil build.

Variabel skrip: `NVR_SSH` (default `root@10.253.101.97`), `NVR_DIST` (default `/root/cctv/nvr/dist`), `NVR_PUBLIC_URL` (default `https://cctv.fng.my.id`).
Atur `PUBLIC_URL=https://cctv.fng.my.id` di `.env` server agar tautan di `altstore.json` selalu memakai domain publik.

## E. Cadangan bila jalur VPN SideStore tidak berhasil
- **Pasang langsung dari Mac dengan Xcode** (Apple ID gratis): colok iPhone lalu `cd mobile && flutter run --release -d <id-iphone>`.
  Berlaku 7 hari, jadi harus dipasang ulang dari Mac sebelum habis. Tidak butuh VPN, SideStore, maupun server.
- **AltStore Classic + AltServer di Mac**: AltServer memperpanjang aplikasi lewat Wi-Fi selama Mac menyala dan satu jaringan dengan iPhone.
  Sumber `https://cctv.fng.my.id/app/altstore.json` kompatibel dengan AltStore (Sources, tanda +). Tidak butuh VPN loopback.
- **Akun Apple Developer berbayar**: berlaku 1 tahun, tanpa perpanjangan.

## Pemecahan masalah
| Gejala | Penyebab / solusi |
|---|---|
| SideStore gagal memasang atau memperpanjang | Tunnel WireGuard belum menyala, EMProxy (WireGuard) Server belum diaktifkan di SideStore, atau bukan Wi-Fi. |
| SideStore tidak menemukan perangkat/tunnel | Build SideStore tidak cocok dengan jalur WireGuard (issue SideStore #1486); coba build lain atau pakai cadangan di bagian E. |
| `ADI native error (-45063)` saat masuk | On-Device Anisette bermasalah; ikuti langkah A.5 (server anisette Mac + Client Info `Mac OS X;`). |
| `SideStore.OperationError error 28` saat memasang | Biasanya belum masuk Apple ID di SideStore; ketuk banner untuk detail, lalu masuk (langkah A.5). |
| "maximum number of installed apps" | Batas 3 aplikasi Apple ID gratis; hapus aplikasi developer lain. |
| iloader: "No space left on device" / "device is locked" | Kosongkan disk Mac; buka kunci iPhone dan tetap di layar utama selama iloader bekerja. |
| Pairing file kedaluwarsa (setelah update iOS/reset) | Buat ulang dengan iloader di Mac. |
| Sumber tidak bisa ditambahkan | Buka `https://cctv.fng.my.id/app/altstore.json` di Safari; harus menampilkan JSON. Cek Cloudflare Tunnel dan `PUBLIC_URL`. |
| Build iOS: `iOS xx.x is not installed` | Pasang platform iOS di Xcode, Settings, Components. |
