import fs from 'node:fs';
import path from 'node:path';
import express from 'express';

// Distribusi aplikasi mobile dari server ini:
//  - /app/                 halaman pasang (SideStore/AltStore, IPA, APK)
//  - /app/altstore.json    sumber (source) untuk SideStore/AltStore, berisi versi terbaru dan riwayat
//  - /app/files/<nama>     berkas IPA/APK (mendukung Range)
//  - /v1/app/latest        info rilis terbaru untuk pengecekan update dari dalam aplikasi
// Daftar rilis ada di DIST_DIR/releases.json (ditulis oleh scripts/publish-app.sh):
//   { "ios": [ {version, build, date, file, size, sha256, notes, minOS}, ... terbaru dulu ], "android": [ ... ] }

export const IOS_BUNDLE_ID = 'id.my.fng.nvrMobile';
const FILE_RE = /^[A-Za-z0-9._-]+\.(ipa|apk)$/;
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

export function createDist({ DIST_DIR, PUBLIC_URL }) {
  const readReleases = () => {
    let raw = {};
    try {
      raw = JSON.parse(fs.readFileSync(path.join(DIST_DIR, 'releases.json'), 'utf8'));
    } catch {
      return { ios: [], android: [] };
    }
    const clean = (list) =>
      (Array.isArray(list) ? list : [])
        .filter((r) => r && typeof r.version === 'string' && FILE_RE.test(String(r.file ?? '')))
        .map((r) => {
          try {
            const st = fs.statSync(path.join(DIST_DIR, r.file));
            return st.isFile() ? { ...r, size: st.size } : null; // ukuran dari berkas sebenarnya
          } catch {
            return null; // berkas hilang: abaikan rilis ini
          }
        })
        .filter(Boolean);
    return { ios: clean(raw.ios), android: clean(raw.android) };
  };

  const base = (req) => (PUBLIC_URL || `${req.protocol}://${req.get('host')}`).replace(/\/$/, '');
  const fileUrl = (req, r) => `${base(req)}/app/files/${encodeURIComponent(r.file)}`;

  // Info rilis terbaru untuk satu platform (atau null).
  function latest(req, platform) {
    const r = readReleases()[platform]?.[0];
    if (!r) return null;
    return {
      platform,
      version: r.version,
      build: String(r.build ?? ''),
      date: r.date ?? null,
      notes: r.notes ?? '',
      size: r.size,
      sha256: r.sha256 ?? null,
      download_url: fileUrl(req, r),
      page_url: `${base(req)}/app/`,
      source_url: platform === 'ios' ? `${base(req)}/app/altstore.json` : null,
    };
  }

  const router = express.Router();

  router.get('/altstore.json', (req, res) => {
    const rel = readReleases().ios;
    const b = base(req);
    const app = {
      name: 'NVR',
      bundleIdentifier: IOS_BUNDLE_ID,
      developerName: 'NVR',
      subtitle: 'Live, rekaman, dan monitoring kamera',
      localizedDescription: 'Aplikasi NVR pribadi: lihat live semua kamera, putar rekaman dari server atau Google Drive, pantau penyimpanan dan antrean upload.',
      iconURL: `${b}/app-icon.png`,
      tintColor: '4F46E5',
      screenshotURLs: [],
      versions: rel.map((r) => ({
        version: r.version,
        date: r.date ?? new Date().toISOString().slice(0, 10),
        localizedDescription: r.notes || undefined,
        downloadURL: fileUrl(req, r),
        size: r.size,
        minOSVersion: r.minOS || '13.0',
      })),
    };
    if (rel[0]) {
      // Kolom lama untuk klien yang belum mendukung "versions".
      app.version = rel[0].version;
      app.versionDate = rel[0].date;
      app.versionDescription = rel[0].notes || undefined;
      app.downloadURL = fileUrl(req, rel[0]);
      app.size = rel[0].size;
    }
    res.set('Cache-Control', 'no-cache').json({
      name: 'NVR',
      identifier: 'id.my.fng.nvr.source',
      sourceURL: `${b}/app/altstore.json`,
      apps: rel.length ? [app] : [],
      news: [],
    });
  });

  router.get('/files/:name', (req, res) => {
    const name = req.params.name;
    if (!FILE_RE.test(name)) return res.status(404).end();
    const type = name.endsWith('.apk') ? 'application/vnd.android.package-archive' : 'application/octet-stream';
    res.set('Content-Type', type).set('Content-Disposition', `attachment; filename="${name}"`);
    res.sendFile(path.resolve(DIST_DIR, name), { dotfiles: 'deny', acceptRanges: true, headers: { 'Content-Type': type } }, (err) => {
      if (err && !res.headersSent) res.status(404).end();
    });
  });

  const mb = (n) => (n / 1048576).toFixed(1) + ' MB';

  router.get('/', (req, res) => {
    const { ios, android } = readReleases();
    const b = base(req);
    const src = `${b}/app/altstore.json`;
    const i = ios[0];
    const a = android[0];
    res.set('Cache-Control', 'no-cache').type('html').send(`<!doctype html>
<html lang="id"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Pasang NVR</title>
<style>
body{font-family:system-ui,-apple-system,sans-serif;margin:0;background:#f3f5fb;color:#1c2233}
main{max-width:560px;margin:0 auto;padding:20px}
h1{margin:8px 0 16px;font-size:26px}
.card{background:#fff;border:1px solid #e2e6f0;border-radius:16px;padding:16px;margin-bottom:14px;box-shadow:0 1px 3px #0000000d}
.card h2{margin:0 0 6px;font-size:18px}
.muted{color:#6b7385;font-size:14px}
a.btn{display:block;text-align:center;background:linear-gradient(90deg,#4f46e5,#7c3aed);color:#fff;text-decoration:none;font-weight:600;padding:13px;border-radius:12px;margin-top:10px}
a.btn.alt{background:#eef0ff;color:#4f46e5}
code{display:block;word-break:break-all;background:#f3f5fb;border-radius:8px;padding:8px;margin-top:8px;font-size:13px}
ol{padding-left:20px;margin:8px 0}li{margin:4px 0}
@media (prefers-color-scheme:dark){body{background:#0f1220;color:#e7e9f3}.card{background:#171b2e;border-color:#2a3050}.muted{color:#949bb3}code{background:#1d2238}a.btn.alt{background:#262b4d;color:#a5b4fc}}
</style></head><body><main>
<h1>NVR</h1>
<div class="card"><h2>iPhone / iPad (SideStore)</h2>
${i
  ? `<div class="muted">Versi ${esc(i.version)} (${esc(i.build)}) &middot; ${esc(mb(i.size))}${i.date ? ' &middot; ' + esc(i.date) : ''}</div>
<ol><li>Pasang <b>SideStore</b> dan siapkan VPN loopback (WireGuard dengan konfigurasi SideStore; sekali saja, lihat panduan di bawah).</li>
<li>Ketuk tombol di bawah untuk menambahkan sumber ini ke SideStore.</li>
<li>Nyalakan tunnel WireGuard, buka tab <b>Sources</b>, pilih <b>NVR</b>, lalu <b>Install</b>.</li></ol>
<a class="btn" href="sidestore://source?url=${encodeURIComponent(src)}">Tambahkan ke SideStore</a>
<a class="btn alt" href="altstore://source?url=${encodeURIComponent(src)}">Tambahkan ke AltStore</a>
<div class="muted" style="margin-top:10px">Atau salin alamat sumber ini dan tempel di SideStore, Sources, tanda +:</div>
<code>${esc(src)}</code>
<a class="btn alt" href="${esc(fileUrl(req, i))}">Unduh IPA langsung</a>
<div class="muted" style="margin-top:8px">IPA ini tidak bertanda tangan; SideStore menandatanganinya dengan Apple ID Anda dan memperpanjangnya otomatis di latar belakang.</div>`
  : '<div class="muted">Belum ada rilis iOS di server ini.</div>'}
</div>
<div class="card"><h2>Android</h2>
${a
  ? `<div class="muted">Versi ${esc(a.version)} (${esc(a.build)}) &middot; ${esc(mb(a.size))}${a.date ? ' &middot; ' + esc(a.date) : ''}</div>
<a class="btn" href="${esc(fileUrl(req, a))}">Unduh APK</a>
<div class="muted" style="margin-top:8px">Izinkan "Instal dari sumber tidak dikenal" untuk browser Anda saat diminta.</div>`
  : '<div class="muted">Belum ada rilis Android di server ini.</div>'}
</div>
<div class="muted">Panduan lengkap pemasangan SideStore ada di dokumentasi proyek (docs/APP_DISTRIBUSI.md).</div>
</main></body></html>`);
  });

  return { router, latest, readReleases };
}
