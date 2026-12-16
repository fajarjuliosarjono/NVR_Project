# NVR

NVR sederhana: `recorder` (Go + ffmpeg) merekam RTSP ke segmen MP4, `api` (Node.js) menangani login, proxy API, dan web UI.

```
browser -> api (Node :3000, auth) -> recorder (Go :8081, ffmpeg, SQLite) -> data/
                                   -> mediamtx (HLS :8888, live view)
```

## Jalankan lokal
Butuh Go, Node 20+, ffmpeg (dan rclone jika memakai upload).
```sh
cd recorder && go run .            # http://127.0.0.1:8081
cd api && npm install
ADMIN_PASSWORD=rahasia JWT_SECRET=$(openssl rand -hex 32) npm start   # http://localhost:3000
```

## Deploy (Docker)
Di Ubuntu 20.04, pasang semua dependensi dulu: `sudo bash scripts/install-ubuntu20.sh` (Docker, Compose, rclone, git, firewall, matikan sleep).

```sh
cp .env.example .env   # isi ADMIN_PASSWORD dan JWT_SECRET
docker compose up -d --build
```
UI di `127.0.0.1:3000`. Pasang reverse proxy HTTPS di depannya dan set `COOKIE_SECURE=true`. Jangan expose port recorder.

## Konfigurasi recorder
`DATA_DIR`, `RECORDER_ADDR`, `MEDIAMTX_API`, `SEGMENT_SECONDS`, `RETENTION_DAYS`, `MAX_STORAGE_GB`, `LOCAL_BUFFER_HOURS`, `RCLONE_REMOTE`, `RCLONE_BIN`, `FFMPEG_BIN`.

## Pengguna dan menu
Menu UI: **Dashboard** (live semua kamera), **Rekaman** (flashdisk atau Google Drive, dengan rentang waktu), **Kamera**, **Pengguna**, **Ganti Password**.

Role:
| Role | Akses |
|---|---|
| `admin` (full akses) | Semua menu: tambah/hapus/start/stop kamera, kelola pengguna |
| `viewer` (read only) | Dashboard, Rekaman (putar/unduh), Ganti Password |

Pengguna disimpan di `users.json` (volume Docker `api-state`), password di-hash dengan scrypt. Saat pertama kali jalan dan belum ada pengguna, admin awal dibuat dari `ADMIN_USER` dan `ADMIN_PASSWORD` di `.env`. Setelah itu, nilai di `.env` tidak dipakai lagi; ganti password lewat menu **Ganti Password**. Mengganti atau mereset password otomatis mengeluarkan sesi lama pengguna itu.

Lupa password admin satu-satunya: hapus `users.json` agar admin awal dibuat ulang dari `.env` (semua pengguna lain ikut terhapus):
```sh
docker compose exec api rm /app/state/users.json && docker compose restart api
```

## API untuk aplikasi mobile
API versi 1 di `/v1/*` untuk aplikasi Android/iOS: login dengan token Bearer + refresh token, kamera, live (HLS), rekaman (filter dan paginasi), putar/unduh rekaman, monitoring, dan manajemen pengguna. URL live dan rekaman bertoken di path (`/s/<token>/...`) sehingga bisa langsung diberikan ke AVPlayer / ExoPlayer.
Panduan dan contoh Kotlin/Swift: [`docs/MOBILE_API.md`](docs/MOBILE_API.md). Spesifikasi OpenAPI: [`api/openapi.yaml`](api/openapi.yaml), juga di `GET /v1/openapi.yaml`.
Opsional: set `PUBLIC_URL=https://domain-anda` di `.env` agar URL stream selalu memakai domain publik.

## Aplikasi mobile (Flutter)
Folder [`mobile/`](mobile/) berisi aplikasi Android dan iOS (Flutter): live semua kamera, rekaman (server atau Google Drive, filter, pencarian, putar/unduh), monitoring, kelola kamera dan pengguna, serta manajemen akun. Memakai API `/v1`. Cara menjalankan dan build rilis ada di [`mobile/README.md`](mobile/README.md).

**Distribusi dan pembaruan:** server ini melayani halaman pasang `/app/` dan sumber **SideStore** (`/app/altstore.json`), sehingga iPhone dengan Apple ID gratis bisa memasang, memperbarui, dan memperpanjang aplikasi otomatis tanpa App Store. Rilis dipublikasikan dengan `scripts/publish-app.sh ios --bump`. Panduan lengkap: [`docs/APP_DISTRIBUSI.md`](docs/APP_DISTRIBUSI.md).

## Monitoring
Menu **Monitoring** (admin) menampilkan: kuota akun Google Drive dan porsi rekaman NVR, jumlah file dan rentang tanggal di Drive, laju pertumbuhan dan perkiraan kapan Drive penuh, antrean upload (jumlah, file tertua, kecepatan, perkiraan selesai, error terakhir), pemakaian disk lokal, dan ringkasan per kamera. Halaman diperbarui otomatis tiap 10 detik dan memberi peringatan (kuota hampir penuh, upload gagal, antrean menumpuk, disk hampir penuh). Datanya dari endpoint recorder `GET /status`. Statistik upload (berhasil/gagal, kecepatan) dihitung sejak recorder start; kuota akun dibaca dari `rclone about` dan di-cache 10 menit.

## Penyimpanan: buffer lokal + Google Drive (rclone)

### Cara kerja
1. ffmpeg merekam ke disk lokal (`data/recordings/<id_kamera>/YYYYMMDD_HHMMSS.mp4`).
2. Setiap 30 detik, segmen yang sudah selesai ditulis diunggah dengan `rclone copyto` ke `RCLONE_REMOTE/<id_kamera>/<nama_file>`. Jika gagal (internet putus, kuota, dll.), segmen tetap di lokal dan dicoba lagi pada siklus berikutnya.
3. Salinan lokal dihapus jika sudah terunggah **dan** salah satu kondisi ini terpenuhi: umurnya melebihi `LOCAL_BUFFER_HOURS`, atau total buffer lokal melebihi `MAX_STORAGE_GB`. Segmen yang belum terunggah tidak pernah dihapus oleh batas ukuran.
4. Dengan Drive aktif, rekaman di Drive hanya dihapus otomatis jika `DRIVE_RETENTION_DAYS` > 0 (default 0 = disimpan selamanya, jadi pantau kapasitas Drive). `RETENTION_DAYS` hanya berlaku saat `RCLONE_REMOTE` kosong.
5. Daftar file di Drive dibaca ulang ke database saat recorder start dan tiap 6 jam, serta lewat tombol **Sinkron Drive** (admin) di menu Rekaman. Jadi semua rekaman di Drive tetap tampil walaupun database dibuat ulang.
6. Saat rekaman yang hanya ada di Drive diputar, file diunduh ke `data/cache/` lalu diputar dari sana. Cache dibersihkan setelah 1 jam.

Jika `RCLONE_REMOTE` kosong, tidak ada upload dan semua rekaman tetap di disk lokal.

### Variabel terkait
| Variabel | Default | Arti |
|---|---|---|
| `RCLONE_REMOTE` | kosong | Tujuan upload, format `namaremote:folder`, mis. `gdrive:nvr`. Kosong = upload mati. |
| `LOCAL_BUFFER_HOURS` | 24 | Lama salinan lokal dipertahankan setelah terunggah. |
| `MAX_STORAGE_GB` | 0 | Batas ukuran buffer lokal. 0 = tanpa batas. |
| `RETENTION_DAYS` | 7 | Masa simpan rekaman lokal saat Drive tidak dipakai. |
| `DRIVE_RETENTION_DAYS` | 0 | Masa simpan di Drive. 0 = tidak dihapus otomatis. |
| `RCLONE_BIN` | rclone | Lokasi biner rclone. |
| `RCLONE_CONFIG` | (default rclone) | Lokasi `rclone.conf`. Di Docker sudah diset ke `/config/rclone.conf`. |

### Setup langkah demi langkah

**1. Pasang rclone** (di mesin yang punya browser, mis. Ubuntu Desktop server Anda):
```sh
sudo apt install -y rclone     # atau: curl https://rclone.org/install.sh | sudo bash
rclone version
```

**2. Buat remote Google Drive**
```sh
rclone config
```
Jawab pertanyaannya kira-kira seperti ini:
- `n` (New remote), name: `gdrive`
- Storage: ketik `drive` (Google Drive)
- `client_id` dan `client_secret`: kosongkan untuk mencoba cepat. Untuk pemakaian jangka panjang, buat OAuth client sendiri di Google Cloud Console (lihat https://rclone.org/drive/#making-your-own-client-id), karena client bawaan rclone dipakai bersama dan sering kena pembatasan.
- `scope`: pilih `1` (full access) atau `3` (`drive.file`, hanya file yang dibuat rclone, lebih aman).
- `root_folder_id`, `service_account_file`: kosongkan.
- `Edit advanced config`: `n`
- `Use web browser to automatically authenticate`: `y`. Browser terbuka, login ke akun Google, lalu izinkan.
- `Configure as Shared Drive`: `n` (ketik `y` jika memakai Shared Drive Workspace)
- Simpan dengan `y`, lalu `q`.

Server tanpa browser (headless): pilih `n` pada pertanyaan auto-authenticate, lalu jalankan `rclone authorize "drive"` di komputer lain yang punya browser dan tempel token hasilnya.

Jika aplikasi OAuth Anda berstatus **Testing** di Google Cloud Console, token kedaluwarsa dalam 7 hari dan upload akan berhenti. Ubah status ke **In production** agar token tidak kedaluwarsa.

**3. (Disarankan) Enkripsi dengan remote `crypt`**
Rekaman kamera bersifat sensitif. Buat remote kedua di atas Drive:
```sh
rclone config
```
- `n`, name: `gdrive-crypt`
- Storage: `crypt`
- `remote`: `gdrive:nvr`
- Filename encryption: `standard`, directory name encryption: `true`
- Password: pilih `g` (generate), lalu buat juga salt dengan `g`

**Simpan kedua password (password dan salt) di password manager.** Tanpa keduanya, rekaman di Drive tidak bisa dibuka lagi. Dengan crypt, set `RCLONE_REMOTE=gdrive-crypt:`.

**4. Tes koneksi**
```sh
rclone lsd gdrive:                                  # menampilkan folder di Drive
echo tes > /tmp/tes.txt
rclone copyto /tmp/tes.txt gdrive-crypt:tes.txt     # unggah
rclone ls gdrive-crypt:                             # harus tampil tes.txt
rclone deletefile gdrive-crypt:tes.txt              # hapus
```

**5. Pasang konfigurasi di server**
- Docker: salin file konfigurasi ke folder proyek.
  ```sh
  mkdir -p rclone && cp ~/.config/rclone/rclone.conf rclone/rclone.conf
  chmod 600 rclone/rclone.conf
  ```
  Folder `rclone/` sudah ada di `.gitignore`. **Jangan pernah commit `rclone.conf`**, isinya token akses ke Drive Anda. File ini harus bisa ditulis oleh container karena rclone memperbarui token di dalamnya.
- Tanpa Docker: biarkan di `~/.config/rclone/rclone.conf` milik user yang menjalankan recorder, atau tunjuk dengan `RCLONE_CONFIG`.

**6. Aktifkan di `.env`**
```
RCLONE_REMOTE=gdrive-crypt:
LOCAL_BUFFER_HOURS=24
RETENTION_DAYS=14
MAX_STORAGE_GB=50
```
Lalu `docker compose up -d --build`.

**7. Pastikan berjalan**
```sh
docker compose logs -f recorder       # cari baris "upload ... gagal" jika ada masalah
rclone ls gdrive-crypt: | head        # file muncul setelah segmen pertama selesai (default 5 menit + sampai 30 detik)
```
Di UI, kolom lokasi rekaman berubah dari `lokal` menjadi `lokal + drive`, dan menjadi `drive` setelah salinan lokal dihapus.

### Batasan dan catatan
- Google Drive membatasi unggahan sekitar 750 GB per hari per akun, dan kuota gratis hanya 15 GB. Hitung kebutuhan: kamera 4 Mbps menghasilkan sekitar 43 GB per hari.
- Rclone memindahkan file yang dihapus ke Trash Drive, yang tetap memakan kuota sampai dikosongkan. Compose sudah mengatur `RCLONE_DRIVE_USE_TRASH=false` agar penghapusan oleh retensi langsung permanen.
- Disk lokal harus cukup untuk menampung rekaman selama upload tertunda. Jika `MAX_STORAGE_GB` terlampaui dan belum ada segmen yang terunggah, recorder hanya mencatat peringatan di log dan tidak menghapus apa pun.
- Memutar rekaman lama butuh waktu unduh dulu (ukuran segmen 5 menit biasanya puluhan MB).

### Masalah umum
| Gejala | Penyebab dan solusi |
|---|---|
| `upload N gagal: ... didn't find section in config file` | `rclone.conf` tidak terbaca. Periksa mount `./rclone:/config` dan nama remote di `RCLONE_REMOTE`. |
| `invalid_grant` / `token expired` | Token Drive kedaluwarsa atau dicabut. Jalankan `rclone config reconnect gdrive:` lalu salin ulang `rclone.conf`. Lihat catatan status Testing di atas. |
| `rateLimitExceeded` / `userRateLimitExceeded` | Kena batas API. Buat OAuth client sendiri, atau perbesar `SEGMENT_SECONDS`. |
| `storageQuotaExceeded` | Kuota Drive penuh. Kurangi `RETENTION_DAYS` atau tambah kapasitas. |
| Rekaman tidak muncul di Drive | Cek log recorder, pastikan `RCLONE_REMOTE` terisi dan `rclone` ada di container (`docker compose exec recorder rclone version`). |

## Live view
Service `mediamtx` menyajikan live view lewat HLS. Recorder mendaftarkan setiap kamera sebagai path `cam<ID>` lewat Control API mediamtx (dicek ulang tiap 30 detik, jadi pulih otomatis setelah mediamtx restart). Kamera hanya dibuka oleh mediamtx saat ada yang menonton, dan ditutup 20 detik setelah penonton terakhir pergi.

Di UI, klik **Live** pada kamera. Stream diputar lewat `/live/cam<ID>/index.m3u8`, yang wajib login. Port mediamtx tidak dipublikasikan ke host.

Catatan:
- Latensi sekitar 2 sampai 5 detik (Low-Latency HLS).
- Live membuka koneksi RTSP kedua ke kamera (selain perekaman). Beberapa kamera murah membatasi jumlah koneksi; jika live gagal, gunakan sub-stream kamera untuk perekaman atau live.
- Browser hanya bisa memutar H.264 dengan andal. Kamera H.265 umumnya hanya tampil di Safari; ubah codec kamera ke H.264 agar bisa diputar di Chrome/Android.
- Matikan dengan menghapus `MEDIAMTX_API` dari service recorder.

## Belum ada
Live view WebRTC (latensi < 1 detik), deteksi gerakan, multi-user.
