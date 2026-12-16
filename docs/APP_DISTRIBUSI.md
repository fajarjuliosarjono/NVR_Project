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
Ikuti panduan resmi: https://docs.sidestore.io/docs/installation/prerequisites . Ringkasnya:

1. **iPhone**: pasang **LocalDevVPN** dari App Store dan sambungkan (VPN lokal ke perangkat sendiri, tidak mengirim data ke internet).
2. **Mac**: pasang **iloader** (lihat panduan di atas), colok iPhone dengan kabel, masuk dengan Apple ID, pilih iPhone, lalu **Install SideStore (Stable)**.
3. **iPhone**: Pengaturan, Umum, VPN & Manajemen Perangkat, **Percayai** akun Anda. Pengaturan, Privasi & Keamanan, aktifkan **Developer Mode** (iPhone restart).
4. Buka LocalDevVPN, Connect. Buka SideStore, masuk dengan Apple ID yang sama, tab **My Apps**, ketuk penghitung "7 DAYS" di samping SideStore untuk menyelesaikan penyiapan.

Syarat: iPhone iOS 15+, koneksi Wi-Fi saat memasang/memperpanjang. Batas Apple ID gratis: **3 aplikasi aktif** (SideStore ikut dihitung) dan 10 App ID per minggu.

## B. Memasang NVR dari server ini
1. Di iPhone, buka `https://cctv.fng.my.id/app/` di Safari dan ketuk **Tambahkan ke SideStore**
   (atau di SideStore: Sources, tanda +, tempel `https://cctv.fng.my.id/app/altstore.json`).
2. Di tab **Sources**, pilih **NVR**, lalu **Install**. LocalDevVPN harus tersambung.
3. Buka NVR, isi alamat server, username, dan password.

## C. Perpanjangan otomatis
SideStore memperpanjang aplikasi di latar belakang. iOS yang menentukan kapan tugas latar belakang boleh jalan, jadi jadwal
persisnya tidak bisa dijamin. Agar perpanjangan **terjadi lebih sering dari 5 hari**, tambahkan otomasi di aplikasi **Pintasan** (Shortcuts):

1. Pintasan, tab **Otomasi**, **+**, **Waktu dalam Sehari**. Jam 03:00, ulangi **Mingguan**, pilih hari **Senin dan Kamis**
   (selang 3 dan 4 hari, selalu di bawah 5 hari). Pilih **Jalankan Segera**.
2. Aksi, berurutan: **Atur VPN** (LocalDevVPN, nyala), **Segarkan Semua App** (SideStore), **Tunggu 60 detik**, **Atur VPN** (mati).
3. Simpan. Nama aksi bisa sedikit berbeda antarversi SideStore/iOS.

Cadangan manual kapan saja: nyalakan LocalDevVPN, buka SideStore, **My Apps**, ketuk penghitung hari di samping NVR.
Kalau aplikasi sudah kedaluwarsa dan tidak mau dibuka, pasang ulang dengan cara yang sama; data login tersimpan di Keychain dan umumnya tetap ada.

> Bila ingin tanpa urusan perpanjangan sama sekali: akun Apple Developer berbayar ($99/tahun) membuat aplikasi berlaku 1 tahun.

## D. Merilis versi baru (di Mac)
Syarat: Flutter dan Xcode terpasang, dan **komponen platform iOS** terpasang di Xcode (Xcode, Settings, Components).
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

## Pemecahan masalah
| Gejala | Penyebab / solusi |
|---|---|
| SideStore gagal memasang atau memperpanjang | LocalDevVPN belum tersambung, atau bukan Wi-Fi. Sambungkan lalu ulangi. |
| `ADI error` atau gagal login saat refresh | Server anisette sementara bermasalah; ganti "Anisette URL" di pengaturan SideStore atau coba lagi nanti. |
| Pairing file kedaluwarsa (setelah update iOS/reset) | Buat ulang dengan iloader di Mac. |
| Sumber tidak bisa ditambahkan | Buka `https://cctv.fng.my.id/app/altstore.json` di Safari; harus menampilkan JSON. Cek Cloudflare Tunnel dan `PUBLIC_URL`. |
| Build iOS: `iOS xx.x is not installed` | Pasang komponen iOS di Xcode, Settings, Components. |
